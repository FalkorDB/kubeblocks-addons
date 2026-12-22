#!/bin/bash
# Promotes a fenced cluster (REPLICATION_MODE=fenced, see falkordb-start.sh) to
# run with a primary of its own. Run by the falkordb-promote OpsDefinition on
# the pod that holds the primary role (see falkordb-role-probe.sh), so its
# CURRENT_POD_* variables describe the pod promoted.
#
# 1. Every pod that answers reports its replication offset. If another pod
#    received more of the old source's stream than this one, this pod catches
#    up from it first, so no write any pod holds is lost. That pod runs as
#    master, with client writes paused, while this one catches up.
# 2. This pod runs REPLICAOF NO ONE and the others replicate from it. Their
#    replica-priority goes back to 100, so Sentinel can fail over to them.
# 3. With sentinels, the sentinel account gets SLAVEOF and REPLICAOF back and
#    every sentinel monitors this pod.
#
# REPLICATION_MODE stays set: take it away next. Until then a pod that
# restarts is fenced again. Running it again once it succeeded changes nothing.

# shellcheck disable=SC2034
ut_mode="false"
test || __() {
  # when running in non-unit test mode, set the options "set -ex".
  set -ex;
}

# Seconds this pod may take to catch up with a pod that is ahead of it.
PROMOTE_CATCH_UP_TIMEOUT="${PROMOTE_CATCH_UP_TIMEOUT:-300}"
PROMOTE_POLL_SECONDS="${PROMOTE_POLL_SECONDS:-2}"
# Seconds the pod ahead keeps client writes paused once this pod has caught
# up, for the two commands that follow: this pod's REPLICAOF NO ONE and the pod
# ahead's REPLICAOF to it. Each may take the 10 seconds promote_cli allows.
PROMOTE_PAUSE_MARGIN="${PROMOTE_PAUSE_MARGIN:-60}"

load_common_library() {
  # the common library and the register script are written by the OpsDefinition
  # shellcheck disable=SC1091
  source /scripts/common.sh
  # Loads the register script's functions without running it.
  # shellcheck disable=SC1091
  __SOURCED__=promote source /scripts/falkordb-register-to-sentinel.sh
}

# promote_cli <host> <redis-cli args...>: the password travels in REDISCLI_AUTH,
# never on the command line, and none is sent when there is none. It prints
# redis-cli's reply and its own messages, such as "Could not connect", on
# stdout; read it without 2>&1, so a trace line bash writes to stderr when
# tracing is on can't land in the reply.
promote_cli() {
  local host="$1" status=0 tracing=false
  shift
  # xtrace would print the password with the assignment. It is put back as it
  # was, not switched on.
  [[ $- == *x* ]] && tracing=true
  set +x
  # shellcheck disable=SC2086 # REDIS_CLI_TLS_CMD holds several flags
  if is_empty "$REDIS_DEFAULT_PASSWORD"; then
    (unset REDISCLI_AUTH; timeout 10 redis-cli $REDIS_CLI_TLS_CMD -h "$host" -p "${SERVICE_PORT:-6379}" "$@" 2>&1) || status=$?
  else
    REDISCLI_AUTH="$REDIS_DEFAULT_PASSWORD" timeout 10 redis-cli $REDIS_CLI_TLS_CMD -h "$host" -p "${SERVICE_PORT:-6379}" "$@" 2>&1 || status=$?
  fi
  if $tracing; then set -x; fi
  return "$status"
}

# info_field <INFO output> <field>
info_field() {
  printf '%s\n' "$1" | tr -d '\r' | awk -F: -v key="$2" '$1 == key { print $2; exit }'
}

# acl_lacks_replicaof <host> <user>: the account exists and may not run
# SLAVEOF or REPLICAOF, as REPLICATION_MODE leaves it: the sentinel account is
# an allowlist (-@all ...) without them, and the passwordless default user
# denies them (+@all -slaveof -replicaof). One that already may, after an
# earlier run that got that far, isn't this run's to grant or take back.
# Returns 0 when it lacks them, with the ones it lacks in acl_missing; 1 when
# it has them or doesn't exist (a nil reply); and 2, saying why, when the
# account can't be read. Only what acl_missing names is granted, and taken
# back on a failure: a sentinel account outside REPLICATION_MODE already has
# SLAVEOF, and keeps it.
acl_lacks_replicaof() {
  local account commands command status=0
  acl_missing=""
  account=$(promote_cli "$1" ACL GETUSER "$2") || status=$?
  account=$(printf '%s' "$account" | tr -d '\r')
  if [ "$status" -ne 0 ] || is_error_reply "$account"; then
    echo "Error: can't read the $2 account on $1 (exit $status): ${account:-no reply}." >&2
    return 2
  fi
  is_empty "$account" && return 1
  # ACL GETUSER prints each field's name on a line and its value on the next.
  commands=$(printf '%s\n' "$account" | awk 'previous == "commands" { print; exit } { previous = $0 }')
  for command in slaveof replicaof; do
    acl_allows "$commands" "$command" || acl_missing="${acl_missing:+$acl_missing }$command"
  done
  [ -n "$acl_missing" ]
}

# acl_rules <+|-> <commands...>: "+slaveof +replicaof" and the like.
acl_rules() {
  local sign="$1" command rules=""
  shift
  for command in "$@"; do rules="${rules:+$rules }$sign$command"; done
  printf '%s' "$rules"
}

# is_error_reply <output>: whether redis-cli's output is an error reply (an
# upper-case code, after "(error) " when it writes to a terminal) or a message
# of its own, such as "Could not connect", rather than a value.
is_error_reply() {
  local first="${1%%$'\n'*}"
  [[ "${first#(error) }" =~ ^[A-Z][A-Z_-]+( |$) ]] || [[ "$first" == "Could not connect"* || "$first" == "Error:"* ]]
}

# acl_allows <rules> <command>: whether the rules, applied in order as Redis
# does, leave the command allowed. SLAVEOF and REPLICAOF belong to @admin,
# @dangerous and @slow.
acl_allows() {
  local rule allowed=false
  for rule in $1; do
    case "$rule" in
      +@all | +@admin | +@dangerous | +@slow | "+$2") allowed=true ;;
      -@all | -@admin | -@dangerous | -@slow | "-$2") allowed=false ;;
    esac
  done
  $allowed
}

# promote_cli_ok <host> <args...>: runs a command that must answer OK. A pod
# told to replicate from the master it already follows, as on a run after one
# that succeeded, answers OK with a note.
promote_cli_ok() {
  local host="$1" reply
  shift
  reply=$(promote_cli "$host" "$@" | tr -d '\r') || true
  if [ "$reply" != "OK" ] && [ "$reply" != "OK Already connected to specified master" ]; then
    echo "Error: $host answered '$reply' to $1 $2." >&2
    return 1
  fi
}

# Reads every pod's role and offset into pod_role/pod_offset, keyed by FQDN,
# and lists the pods that don't answer in unreachable_pods.
# A pod that answers with an error, such as NOAUTH or LOADING, may well be a
# master: the promotion fails rather than leave it out.
read_pod_states() {
  declare -gA pod_role pod_offset pod_master
  unreachable_pods=""
  local fqdn info role first status
  for fqdn in $(split "$REDIS_POD_FQDN_LIST" ","); do
    status=0
    info=$(promote_cli "$fqdn" INFO replication) || status=$?
    role=$(info_field "$info" role)
    if is_empty "$role"; then
      first=$(printf '%s\n' "$info" | tr -d '\r' | head -n 1)
      # An error reply starts with an upper-case code, after "(error) " when
      # redis-cli writes to a terminal.
      if [[ "${first#(error) }" =~ ^[A-Z][A-Z_-]+( |$) ]]; then
        echo "Error: $fqdn answered '$first', so its role is unknown; it may be a master. Fix it and run the promotion again." >&2
        return 1
      fi
      echo "pod $fqdn doesn't answer, leaving it out."
      unreachable_pods="${unreachable_pods:+$unreachable_pods }$fqdn"
      continue
    fi
    local master_host master_port offset
    offset=$(info_field "$info" master_repl_offset)
    master_host=$(info_field "$info" master_host)
    master_port=$(info_field "$info" master_port)
    # A reply cut short could hide the offset that says this pod is ahead.
    if [ "$status" -ne 0 ] || [[ ! "$offset" =~ ^[0-9]+$ ]] || { [ "$role" != master ] && [ "$role" != slave ]; } ||
      { [ "$role" = slave ] && { [ -z "$master_host" ] || [ -z "$master_port" ]; }; }; then
      echo "Error: $fqdn answered INFO replication only in part (exit $status, role ${role}, offset ${offset:-none}); run the promotion again." >&2
      return 1
    fi
    pod_role[$fqdn]="$role"
    pod_offset[$fqdn]="$offset"
    if [ "$role" = slave ]; then
      pod_master[$fqdn]="$master_host $master_port"
    fi
    echo "pod $fqdn: role $role, offset ${pod_offset[$fqdn]:-unknown}"
  done
}

# The address the others replicate from and the sentinels monitor: the one the
# register script would register for this pod.
resolve_primary_addr() {
  local port="${SERVICE_PORT:-6379}"
  redis_announce_host_value=""
  redis_announce_port_value=""
  parse_redis_primary_announce_addr "$CURRENT_POD_NAME"
  if ! is_empty "$redis_announce_host_value" && ! is_empty "$redis_announce_port_value"; then
    primary_host=$(get_announce_hostname_override_or_default "$redis_announce_host_value" "$CURRENT_POD_NAME")
    primary_port="$redis_announce_port_value"
  elif [ "$FIXED_POD_IP_ENABLED" == "true" ]; then
    primary_host=$(get_announce_hostname_override_or_default "$CURRENT_POD_IP" "$CURRENT_POD_NAME")
    primary_port="$port"
  else
    primary_host=$(get_announce_hostname_override_or_default "$target_fqdn" "$CURRENT_POD_NAME")
    primary_port="$port"
  fi
}

# catch_up <fqdn of the pod ahead> <its offset>: this pod replicates from that
# pod until it holds as much, then stops.
#
# A replica whose own link is down refuses to serve a sync (-NOMASTERLINK),
# and a fenced pod's link, to fenced.invalid, is never up: the pod ahead has to
# run as master for this pod to replicate from it. It is the master only until
# promote_target points it at this pod, and its client writes are paused for
# that time, so it takes no write this pod would then drop. The pause does not
# stop REPLICAOF or the replication stream, and runs out on its own if this
# script dies before it lifts it.
#
# The pause is set for the catch-up and set again, for PROMOTE_PAUSE_MARGIN,
# once this pod has caught up: a later CLIENT PAUSE moves the end, so however
# long the catch-up took, the margin is whole when promote_target starts on
# the two commands it covers. pause_deadline is when the pause in force runs
# out at the earliest, counted from before its command was sent; the promotion
# fails rather than go on past it.
catch_up() {
  local ahead="$1" ahead_offset="$2" deadline info link offset renewed_deadline
  echo "pod $ahead is ahead of $target_fqdn (offset $ahead_offset against ${pod_offset[$target_fqdn]}); catching up from it first."
  # Recorded before the command, so a pause that took effect behind a lost
  # reply is lifted too.
  paused_pods="$paused_pods $ahead"
  pause_deadline=$(( $(date +%s) + PROMOTE_CATCH_UP_TIMEOUT + PROMOTE_PAUSE_MARGIN ))
  promote_cli_ok "$ahead" CLIENT PAUSE "$(( (PROMOTE_CATCH_UP_TIMEOUT + PROMOTE_PAUSE_MARGIN) * 1000 ))" WRITE || return 1
  changed_masters="$changed_masters $ahead"
  promote_cli_ok "$ahead" REPLICAOF NO ONE || return 1
  echo "$ahead runs as master, its client writes paused, until $target_fqdn has caught up."
  changed_masters="$changed_masters $target_fqdn"
  promote_cli_ok "$target_fqdn" REPLICAOF "$ahead" "${SERVICE_PORT:-6379}" || return 1
  deadline=$(( $(date +%s) + PROMOTE_CATCH_UP_TIMEOUT ))
  while :; do
    # Polled for minutes: a trace of every call would only be noise. The
    # reply, redis-cli's errors included, is on stdout.
    info=$(promote_cli "$target_fqdn" INFO replication 2>/dev/null) || info=""
    link=$(info_field "$info" master_link_status)
    offset=$(info_field "$info" master_repl_offset)
    if [ "$link" = "up" ] && [ -n "$offset" ] && [ "$offset" -ge "$ahead_offset" ]; then
      echo "$target_fqdn caught up: offset $offset."
      # Setting the pause again only helps while the first one holds: with a
      # margin shorter than a poll and a reply, it may have run out already,
      # or run out while the command that sets it again is on its way. So the
      # first deadline is checked once that command has answered, and only
      # then gives way to the new one, counted from before it was sent.
      renewed_deadline=$(( $(date +%s) + PROMOTE_PAUSE_MARGIN ))
      promote_cli_ok "$ahead" CLIENT PAUSE "$(( PROMOTE_PAUSE_MARGIN * 1000 ))" WRITE || return 1
      if [ "$(date +%s)" -ge "$pause_deadline" ]; then
        echo "Error: the pause on $ahead may have run out while $target_fqdn caught up, so it may have taken writes $target_fqdn doesn't hold. Run the promotion again; raise PROMOTE_PAUSE_MARGIN if the pods answer this slowly." >&2
        return 1
      fi
      pause_deadline="$renewed_deadline"
      return 0
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      echo "Error: $target_fqdn didn't catch up with $ahead within ${PROMOTE_CATCH_UP_TIMEOUT}s (link ${link:-unknown}, offset ${offset:-unknown} of $ahead_offset); run the promotion again." >&2
      return 1
    fi
    sleep_when_ut_mode_false "$PROMOTE_POLL_SECONDS"
  done
}

# Fails while a Sentinel holds an authenticated connection to any pod that
# answers. A fenced pod's own Sentinels forgot it when it started, so such a
# connection is the old source's: it knows these pods as its replicas, and
# would turn the promoted one back into one. This cluster's own Sentinels are
# left out by address: they monitor these pods again once a promotion has
# succeeded. A Sentinel names its connections sentinel-<id>-cmd and
# sentinel-<id>-pubsub once it has logged in; one that can't log in can't
# change a pod's role either.
check_no_sentinel_clients() {
  local fqdn clients sentinels own="" sentinel addr status
  for sentinel in $(split "${SENTINEL_POD_FQDN_LIST:-}" ","); do
    own="$own $(getent hosts "$sentinel" | awk '{print $1}' | tr '\n' ' ')"
  done
  for fqdn in "${!pod_role[@]}"; do
    status=0
    clients=$(promote_cli "$fqdn" CLIENT LIST) || status=$?
    clients=$(printf '%s' "$clients" | tr -d '\r')
    # A pod that stopped answering, or answered in part, may hide one.
    if [ "$status" -ne 0 ] || is_error_reply "$clients"; then
      echo "Error: $fqdn answered '${clients%%$'\n'*}' (exit $status) to CLIENT LIST, so the Sentinels connected to it are unknown; run the promotion again." >&2
      return 1
    fi
    sentinels=""
    for addr in $(printf '%s\n' "$clients" | grep -E '(^| )name=sentinel-[^ ]+' | grep -oE '(^| )addr=[^ ]+' | sed 's/^ *addr=//' | sort -u); do
      # addr is ip:port, an IPv6 address within brackets or not.
      sentinel="${addr%:*}"
      sentinel="${sentinel#[}"
      sentinel="${sentinel%]}"
      [[ " $own " == *" $sentinel "* ]] || sentinels="$sentinels $addr"
    done
    sentinels="${sentinels# }"
    if ! is_empty "$sentinels"; then
      echo "Error: a Sentinel at $sentinels is connected to $fqdn, most likely the old source's, which would turn the promoted pod back into a replica. Fence the source, or run SENTINEL REMOVE on its Sentinels, then run the promotion again." >&2
      return 1
    fi
  done
}

promote() {
  if [ "${REPLICATION_MODE:-}" != "fenced" ]; then
    echo "Error: REPLICATION_MODE is '${REPLICATION_MODE:-}': only a fenced cluster can be promoted. Fence it first." >&2
    return 1
  fi
  target_fqdn=$(get_target_pod_fqdn_from_pod_fqdn_vars "$REDIS_POD_FQDN_LIST" "$CURRENT_POD_NAME")
  if is_empty "$target_fqdn"; then
    echo "Error: $CURRENT_POD_NAME isn't in REDIS_POD_FQDN_LIST: $REDIS_POD_FQDN_LIST." >&2
    return 1
  fi

  read_pod_states || return 1
  if [ -z "${pod_role[$target_fqdn]:-}" ]; then
    echo "Error: $target_fqdn, the pod to promote, doesn't answer." >&2
    return 1
  fi
  # A pod that doesn't answer may have received more of the old source's
  # stream than every pod that does; following the new primary drops that.
  if ! is_empty "$unreachable_pods" && [ "${ALLOW_UNREACHABLE_PODS:-false}" != "true" ]; then
    echo "Error: $unreachable_pods didn't answer, and may hold writes the others lack. Bring them back and run the promotion again, or set ALLOW_UNREACHABLE_PODS to \"true\" to promote without them and lose what only they hold." >&2
    return 1
  fi
  local fqdn
  for fqdn in "${!pod_role[@]}"; do
    if [ "$fqdn" != "$target_fqdn" ] && [ "${pod_role[$fqdn]}" = "master" ]; then
      echo "Error: $fqdn already runs as master; promote that pod, or point it back at $target_fqdn by hand." >&2
      return 1
    fi
  done

  # Worked out before anything changes: the register script's parser exits on
  # an advertised port it can't map, which in a subshell only fails this.
  local addr
  # What the parser says goes to stdout, through fd 3, as before.
  if ! { addr=$(resolve_primary_addr >&3 && printf '%s %s' "$primary_host" "$primary_port"); } 3>&1 || is_empty "$addr"; then
    echo "Error: can't work out the address $target_fqdn is replicated from and registered at; nothing was changed." >&2
    return 1
  fi
  read -r primary_host primary_port <<< "$addr"

  # A replica of anything but fenced.invalid or this pod hasn't restarted
  # fenced yet: it still replicates from the source, and authenticates with
  # the source's account, which this pod would reject once it is pointed
  # here. This pod itself must be fenced, or already a master.
  local master_host
  for fqdn in "${!pod_role[@]}"; do
    [ "${pod_role[$fqdn]}" = slave ] || continue
    master_host="${pod_master[$fqdn]%% *}"
    [ "$master_host" = fenced.invalid ] && continue
    if [ "$fqdn" = "$target_fqdn" ] || { [ "$master_host" != "$primary_host" ] && [ "$master_host" != "$target_fqdn" ]; }; then
      echo "Error: $fqdn still replicates from $master_host; wait until every pod has restarted fenced, then run the promotion again." >&2
      return 1
    fi
  done
  check_no_sentinel_clients || return 1

  # A cluster without a password keeps REPLICAOF away from the default user
  # while REPLICATION_MODE is set (see build_redis_default_accounts), and a
  # Sentinel connects as that user: the grant is taken back if anything after
  # it fails, so the cluster stays fenced.
  declare -gA default_grants=()
  changed_masters=""
  paused_pods=""
  pause_deadline=0
  priority_pods=""
  declare -gA prev_priority=()
  declare -gA sentinel_grants=()
  registered_sentinels=""
  if is_empty "$REDIS_DEFAULT_PASSWORD"; then
    local lacks
    for fqdn in "${!pod_role[@]}"; do
      lacks=0
      acl_lacks_replicaof "$fqdn" default || lacks=$?
      [ "$lacks" -eq 2 ] && { revoke_grants; return 1; }
      [ "$lacks" -eq 1 ] && continue
      default_grants[$fqdn]="$acl_missing"
      # shellcheck disable=SC2046,SC2086 # one rule per word
      promote_cli_ok "$fqdn" ACL SETUSER default $(acl_rules + $acl_missing) || { revoke_grants; return 1; }
    done
  fi
  if ! promote_target; then
    echo "The promotion failed; putting back what it changed, so the cluster stays fenced." >&2
    roll_back
    revoke_grants
    return 1
  fi
  if ! is_empty "$unreachable_pods"; then
    echo "Warning: $unreachable_pods didn't answer; each follows $primary_host once REPLICATION_MODE is taken away and it restarts."
  fi
  echo "promoted $CURRENT_POD_NAME. Take REPLICATION_MODE away next."
}

# Undoes what promote_target changed, newest first, so a failed promotion
# leaves the cluster fenced as it found it: no sentinel monitors it, the
# sentinel account can't redirect a pod, no pod is promotable, and each pod
# replicates from what it did before (fenced.invalid). A step that fails is
# reported and the rest still run.
roll_back() {
  local fqdn sentinel prev master_name="${CUSTOM_SENTINEL_MASTER_NAME:-$REDIS_COMPONENT_NAME}"
  local sentinel_user="${REDIS_SENTINEL_USER:-kbreplicator-sentinel}"
  for sentinel in $registered_sentinels; do
    execute_sentinel_sub_command "$sentinel" "${SENTINEL_SERVICE_PORT:-26379}" "SENTINEL REMOVE $master_name" >/dev/null ||
      echo "Warning: sentinel $sentinel may still monitor $master_name; run SENTINEL REMOVE $master_name there." >&2
  done
  local rules
  for fqdn in "${!sentinel_grants[@]}"; do
    # shellcheck disable=SC2086 # one rule per word
    rules=$(acl_rules - ${sentinel_grants[$fqdn]})
    # shellcheck disable=SC2086
    promote_cli_ok "$fqdn" ACL SETUSER "$sentinel_user" $rules ||
      echo "Warning: couldn't take ${sentinel_grants[$fqdn]} back from $sentinel_user on $fqdn; run ACL SETUSER $sentinel_user $rules there." >&2
  done
  for fqdn in $priority_pods; do
    promote_cli_ok "$fqdn" CONFIG SET replica-priority "${prev_priority[$fqdn]:-0}" ||
      echo "Warning: couldn't set replica-priority back to ${prev_priority[$fqdn]:-0} on $fqdn; run CONFIG SET replica-priority ${prev_priority[$fqdn]:-0} there." >&2
  done
  # The target comes first in the list, so it stops running as master before
  # the others are pointed back.
  for fqdn in $changed_masters; do
    prev="${pod_master[$fqdn]:-}"
    # shellcheck disable=SC2086 # "host port"
    promote_cli_ok "$fqdn" REPLICAOF ${prev:-fenced.invalid 6379} ||
      echo "Warning: couldn't point $fqdn back at ${prev:-fenced.invalid 6379}; run REPLICAOF ${prev:-fenced.invalid 6379} there." >&2
  done
  # Last: by now the pod that ran as master for the catch-up should be a
  # replica again, and refuse writes on its own.
  for fqdn in $paused_pods; do
    prev="${pod_master[$fqdn]:-fenced.invalid 6379}"
    # shellcheck disable=SC2086 # "host port"
    paused_pods="$fqdn" unpause_pods $prev
  done
  paused_pods=""
}

# unpause_pods <host> <port>: lifts the pause catch_up put on the pod ahead,
# which should replicate from <host> <port> by now, but only once that pod
# says it is a replica again. One that still runs as master, because the
# REPLICAOF that should have ended that failed, would take writes the moment
# the pause is lifted, and the role probe gives a master the primary role: it
# stays paused, and the operator is told to make it a replica before the pause
# runs out. One that doesn't say what it runs as stays paused too, and the
# operator is told to look first: it may well be the replica it should be. A
# pause that can't be lifted runs out by itself.
unpause_pods() {
  local fqdn info role master="$1 $2"
  local left="for up to $(( PROMOTE_CATCH_UP_TIMEOUT + PROMOTE_PAUSE_MARGIN ))s from when the catch-up started"
  for fqdn in $paused_pods; do
    info=$(promote_cli "$fqdn" INFO replication 2>/dev/null) || info=""
    role=$(info_field "$info" role)
    case "$role" in
      slave)
        promote_cli_ok "$fqdn" CLIENT UNPAUSE ||
          echo "Warning: couldn't lift the pause on $fqdn; its client writes stay paused until it runs out, or run CLIENT UNPAUSE there." >&2
        ;;
      master)
        echo "Warning: $fqdn still runs as master, so its client writes stay paused, $left. Before then, run REPLICAOF $master there, then CLIENT UNPAUSE, or it takes writes as a master." >&2
        ;;
      *)
        echo "Warning: $fqdn didn't say whether it runs as a replica, so its client writes stay paused, $left. Run INFO replication there: if its role is slave, CLIENT UNPAUSE is all it needs; if it is master, run REPLICAOF $master first, before the pause runs out." >&2
        ;;
    esac
  done
  paused_pods=""
}

revoke_grants() {
  local fqdn rules
  for fqdn in "${!default_grants[@]}"; do
    # shellcheck disable=SC2086 # one rule per word
    rules=$(acl_rules - ${default_grants[$fqdn]})
    # shellcheck disable=SC2086
    promote_cli_ok "$fqdn" ACL SETUSER default $rules ||
      echo "Warning: couldn't take ${default_grants[$fqdn]} back from the default user on $fqdn; run ACL SETUSER default $rules there." >&2
  done
}

# Everything after the checks and the ACL grant; fails without cleaning up.
promote_target() {
  local fqdn
  if [ "${pod_role[$target_fqdn]}" = "master" ]; then
    # A run that promoted this pod already: every other pod follows it, so
    # none is ahead. One that is ahead received the old source's stream past
    # this pod, which was promoted by hand behind it; pointing it here would
    # drop that, and this pod's own writes can't be merged into it.
    for fqdn in "${!pod_role[@]}"; do
      if [ "$fqdn" != "$target_fqdn" ] && [ -n "${pod_offset[$fqdn]}" ] && [ -n "${pod_offset[$target_fqdn]}" ] &&
        [ "${pod_offset[$fqdn]}" -gt "${pod_offset[$target_fqdn]}" ]; then
        echo "Error: $target_fqdn already runs as master but $fqdn is ahead of it (offset ${pod_offset[$fqdn]} against ${pod_offset[$target_fqdn]}). Choose which to keep by hand: REPLICAOF on the pod whose data goes." >&2
        return 1
      fi
    done
  fi

  # The pod this one caught up from, which follows it before anything else.
  local followed=""
  if [ "${pod_role[$target_fqdn]}" != "master" ]; then
    local ahead="" ahead_offset="${pod_offset[$target_fqdn]:-0}"
    for fqdn in "${!pod_role[@]}"; do
      if [ "$fqdn" != "$target_fqdn" ] && [ -n "${pod_offset[$fqdn]}" ] && [ "${pod_offset[$fqdn]}" -gt "$ahead_offset" ]; then
        ahead="$fqdn"
        ahead_offset="${pod_offset[$fqdn]}"
      fi
    done
    if ! is_empty "$ahead"; then
      catch_up "$ahead" "$ahead_offset" || return 1
    fi
    changed_masters="$changed_masters $target_fqdn"
    promote_cli_ok "$target_fqdn" REPLICAOF NO ONE || return 1
    echo "$target_fqdn runs as master."
    if ! is_empty "$ahead"; then
      # Straight away, while its pause holds: the priorities and the other
      # pods can wait, a master that could take writes can't.
      promote_cli_ok "$ahead" REPLICAOF "$primary_host" "$primary_port" || return 1
      echo "$ahead replicates from $primary_host:$primary_port."
      if [ "$(date +%s)" -ge "$pause_deadline" ]; then
        echo "Error: the pause on $ahead may have run out before it followed $target_fqdn (more than ${PROMOTE_PAUSE_MARGIN}s after the catch-up), so it may have taken writes that are now lost. Run the promotion again; raise PROMOTE_PAUSE_MARGIN if the pods answer this slowly." >&2
        return 1
      fi
      followed="$ahead"
      unpause_pods "$primary_host" "$primary_port"
    fi
  else
    echo "$target_fqdn already runs as master."
  fi
  # A run that failed may have left this pod paused: it was the pod ahead
  # then, stayed a master when the rollback couldn't make it a replica again,
  # and took the primary role with that. Promoted, it is the one pod that
  # must take writes, so it doesn't wait for that pause to run out.
  promote_cli_ok "$target_fqdn" CLIENT UNPAUSE ||
    echo "Warning: couldn't lift a pause an earlier run may have left on $target_fqdn; if it holds writes back, run CLIENT UNPAUSE there." >&2

  for fqdn in "${!pod_role[@]}"; do
    # Recorded only when this run changes it, with what it was, so a run
    # after one that succeeded doesn't put a working cluster back to 0.
    local reply priority status=0
    reply=$(promote_cli "$fqdn" CONFIG GET replica-priority) || status=$?
    reply=$(printf '%s' "$reply" | tr -d '\r')
    priority=$(printf '%s\n' "$reply" | sed -n 2p)
    # Two lines, the name and a number: anything else can't be put back.
    if [ "$status" -ne 0 ] || [ "$(printf '%s\n' "$reply" | sed -n 1p)" != replica-priority ] || [[ ! "$priority" =~ ^[0-9]+$ ]]; then
      echo "Error: can't read replica-priority on $fqdn (exit $status): ${reply:-no reply}." >&2
      return 1
    fi
    if [ "$priority" != 100 ]; then
      prev_priority[$fqdn]="$priority"
      priority_pods="$priority_pods $fqdn"
      promote_cli_ok "$fqdn" CONFIG SET replica-priority 100 || return 1
    fi
    if [ "$fqdn" != "$target_fqdn" ] && [ "$fqdn" != "$followed" ]; then
      changed_masters="$changed_masters $fqdn"
      promote_cli_ok "$fqdn" REPLICAOF "$primary_host" "$primary_port" || return 1
      echo "$fqdn replicates from $primary_host:$primary_port."
    fi
  done

  if ! is_empty "$SENTINEL_COMPONENT_NAME"; then
    register_promoted_pod || return 1
  fi
}

# The sentinel account lost SLAVEOF and REPLICAOF while REPLICATION_MODE was set
# (see sync-acl.sh); every sentinel forgot this cluster (see
# remove_component_from_sentinels).
register_promoted_pod() {
  local fqdn sentinel master_name="${CUSTOM_SENTINEL_MASTER_NAME:-$REDIS_COMPONENT_NAME}"
  local sentinel_user="${REDIS_SENTINEL_USER:-kbreplicator-sentinel}"
  local lacks
  for fqdn in "${!pod_role[@]}"; do
    lacks=0
    acl_lacks_replicaof "$fqdn" "$sentinel_user" || lacks=$?
    [ "$lacks" -eq 2 ] && return 1
    if [ "$lacks" -eq 0 ]; then
      sentinel_grants[$fqdn]="$acl_missing"
      # shellcheck disable=SC2046,SC2086 # one rule per word
      promote_cli_ok "$fqdn" ACL SETUSER "$sentinel_user" $(acl_rules + $acl_missing) || return 1
    fi
  done
  local addr
  for sentinel in $(split "$SENTINEL_POD_FQDN_LIST" ","); do
    # register_to_sentinel keeps whatever address a sentinel already monitors
    # the name at, so one that monitors another address forgets it first.
    addr=$(query_sentinel_master_addr "$sentinel" "$master_name") || return 1
    # One that already monitors the pod (a run that got this far before)
    # isn't this run's to undo.
    if is_empty "$addr" || ! is_primary_addr "$addr"; then
      registered_sentinels="$registered_sentinels $sentinel"
    fi
    if ! is_empty "$addr" && ! is_primary_addr "$addr"; then
      echo "sentinel $sentinel monitors $master_name at $addr; removing it."
      execute_sentinel_sub_command "$sentinel" "${SENTINEL_SERVICE_PORT:-26379}" "SENTINEL REMOVE $master_name" >/dev/null || return 1
    fi
    ( register_to_sentinel "$sentinel" "$master_name" "$primary_host" "$primary_port" ) || return 1
    addr=$(query_sentinel_master_addr "$sentinel" "$master_name") || return 1
    if ! is_primary_addr "$addr"; then
      echo "Error: sentinel $sentinel monitors $master_name at '${addr:-nothing}', not $primary_host $primary_port." >&2
      return 1
    fi
  done
  echo "every sentinel monitors $primary_host:$primary_port as $master_name."
}

# is_primary_addr "<host> <port>": whether a sentinel's answer names the
# promoted pod. A sentinel without announce-hostnames answers with its IP.
is_primary_addr() {
  local host="${1% *}" port="${1##* }"
  [ "$port" = "$primary_port" ] || return 1
  [ "$host" = "$primary_host" ] && return 0
  [ -n "$host" ] && getent hosts "$primary_host" | awk '{ print $1 }' | grep -qxF "$host"
}

# When included from shellspec, __SOURCED__ is defined and the script ends here.
${__SOURCED__:+false} : || return 0

load_common_library
promote
