#!/bin/bash
# The redis role probe asks sentinel which pod is the primary and compares the
# answer against this pod's fqdn. When ANNOUNCE_HOSTNAME_OVERRIDE is in use the
# primary is registered with sentinel under that hostname instead, so the
# comparison has to be made against the same name; otherwise the primary is
# reported as a secondary and the cluster ends up with no primary at all.

# With REPLICATION_MODE set (see falkordb-start.sh) every pod starts as a
# replica of a primary outside the deployment. KubeBlocks still needs a pod with
# the primary role: it runs postProvision only on such a pod, reports the
# component Running only once postProvision ran, and sends the primary Service's
# traffic to it. So:
# - a pod that runs as master, promoted by falkordb-promote.sh or by hand, holds
#   the role, so the primary Service follows it;
# - otherwise the pod with the lowest ordinal that answers holds it: ordinal 0,
#   or the next one while ordinal 0 is down. It takes no writes, like the
#   others, and registering to sentinel and switchover do nothing on it.

# Seconds each ROLE call may take. The calls run at once, so the probe as a
# whole stays inside its 3 second timeout.
ROLE_PROBE_PING_TIMEOUT="${ROLE_PROBE_PING_TIMEOUT:-2}"

# The role this pod's server last ran in, master or slave, and the pod's name,
# kept on the data volume. falkordb-start.sh reads it when no other pod answers
# as it starts: a promoted pod then takes its role back rather than following
# ordinal 0, which may hold older data and would take the role itself once it
# starts. The name keeps a copy of the volume (a backup or a snapshot restored
# to other pods) from passing for those pods' own record.
LAST_ROLE_FILE="${LAST_ROLE_FILE:-/data/.kb_last_role}"

# Prints master when the FalkorDB at $1 runs as master, slave when it runs as
# a replica, up when it answers anything else, an error reply such as LOADING
# included, and down when it doesn't answer.
pod_state() {
  local host="$1" output status=0
  if [ -n "${REDIS_DEFAULT_PASSWORD:-}" ]; then
    # shellcheck disable=SC2086 # REDIS_CLI_TLS_CMD holds several flags
    output=$(REDISCLI_AUTH="$REDIS_DEFAULT_PASSWORD" timeout "$ROLE_PROBE_PING_TIMEOUT" \
      redis-cli ${REDIS_CLI_TLS_CMD:-} -h "$host" -p "${SERVICE_PORT:-6379}" ROLE 2>&1) || status=$?
  else
    # shellcheck disable=SC2086
    output=$(unset REDISCLI_AUTH; timeout "$ROLE_PROBE_PING_TIMEOUT" \
      redis-cli ${REDIS_CLI_TLS_CMD:-} -h "$host" -p "${SERVICE_PORT:-6379}" ROLE 2>&1) || status=$?
  fi
  # Only a reply from the server counts: ROLE's first line, or an error reply,
  # which starts with an upper-case code (LOADING, NOAUTH, ERR...), after
  # "(error) " when redis-cli writes to a terminal. What
  # redis-cli says itself when it gets no reply (Could not connect, a TLS
  # handshake or a reset connection) doesn't, and timeout exits 124.
  local first="${output%%$'\n'*}"
  first="${first%$'\r'}"
  if [ "$status" -eq 124 ]; then
    printf '%s' down
  elif [ "$first" = master ] || [ "$first" = slave ]; then
    printf '%s' "$first"
  elif [[ "${first#(error) }" =~ ^[A-Z][A-Z_-]+( |$) ]]; then
    printf '%s' up
  else
    printf '%s' down
  fi
}

# Records "$1 $CURRENT_POD_NAME" in LAST_ROLE_FILE when $1 is master or slave
# and the file holds something else. It never fails the probe: a volume that
# can't be written only leaves the start script without the record.
record_last_role() {
  local role="$1" record recorded=""
  case "$role" in master|slave) ;; *) return 0 ;; esac
  [ -n "${CURRENT_POD_NAME:-}" ] && [ -d "${LAST_ROLE_FILE%/*}" ] || return 0
  record="$role $CURRENT_POD_NAME"
  recorded=$(cat "$LAST_ROLE_FILE" 2>/dev/null) || true
  [ "$recorded" = "$record" ] && return 0
  { printf '%s\n' "$record" > "$LAST_ROLE_FILE.tmp" && mv -f "$LAST_ROLE_FILE.tmp" "$LAST_ROLE_FILE"; } 2>/dev/null || true
  return 0
}

external_replication_role() {
  local current="${CURRENT_POD_NAME:-}" fqdn pod ordinal state states
  local current_ordinal="${current##*-}"
  if [ -z "${REDIS_POD_FQDN_LIST:-}" ]; then
    # Without the list, there is no pod to ask: ordinal 0 takes the role.
    [ "$current_ordinal" = "0" ] && printf '%s' primary || printf '%s' secondary
    return
  fi

  # Ask every pod, this one included, at once. Each prints one short line,
  # which reaches the pipe whole, and the substitution ends once all have.
  states=$(
    for fqdn in ${REDIS_POD_FQDN_LIST//,/ }; do
      pod="${fqdn%%.*}"
      { printf '%s %s %s\n' "$pod" "${pod##*-}" "$(pod_state "$fqdn")"; } &
    done
    wait
  )

  local self_state=down peer_master=false lower_master=false lower_up=false
  while read -r pod ordinal state; do
    [ -n "$pod" ] || continue
    if [ "$pod" = "$current" ]; then
      self_state="$state"
    elif [ "$state" = master ]; then
      peer_master=true
      [ "$ordinal" -lt "$current_ordinal" ] && lower_master=true
    elif [ "$state" != down ] && [ "$ordinal" -lt "$current_ordinal" ]; then
      lower_up=true
    fi
  done <<< "$states"
  record_last_role "$self_state"

  # A pod whose own server doesn't answer never holds the role, so the next
  # pod that answers takes it. When several pods run as master (two promoted
  # by hand), only the lowest of them holds it, so one pod has the role and
  # the primary Service one endpoint.
  if [ "$self_state" = master ] && ! $lower_master; then
    printf '%s' primary
  elif [ "$self_state" = down ] || [ "$self_state" = master ] || $peer_master || $lower_up; then
    printf '%s' secondary
  else
    printf '%s' primary
  fi
}

probe_role() {
  if [ -n "${REPLICATION_MODE:-}" ]; then
    external_replication_role
    return
  fi

  if [ -n "${ANNOUNCE_HOSTNAME_OVERRIDE:-}" ]; then
    # $(POD_NAME) is a placeholder the addon expands itself rather than a shell or
    # kubelet substitution; see falkordb-start.sh for why it arrives unexpanded.
    announce_hostname="${ANNOUNCE_HOSTNAME_OVERRIDE//\$(POD_NAME)/${CURRENT_POD_NAME:-}}"
    export KB_POD_FQDN="$announce_hostname"
    export POD_FQDN="$announce_hostname"
  fi

  # A short call, so dbctl keeps most of the probe's 3 seconds.
  record_last_role "$(ROLE_PROBE_PING_TIMEOUT=1 pod_state 127.0.0.1)"
  exec /tools/dbctl redis getrole
}

# When included from shellspec, __SOURCED__ is defined and the script ends here.
${__SOURCED__:+false} : || return 0

set -euo pipefail
probe_role
