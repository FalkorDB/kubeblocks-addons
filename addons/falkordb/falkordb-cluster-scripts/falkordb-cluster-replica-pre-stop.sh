#!/bin/bash

# shellcheck disable=SC2034
ut_mode="false"
test || __() {
  # when running in non-unit test mode, set the options "set -e".
  set -ex;
}

load_common_library() {
  # the common.sh scripts is mounted to the same path which is defined in the cmpd.spec.scripts
  common_library_file="/scripts/common.sh"
  # shellcheck disable=SC1090
  source "${common_library_file}"
}

acl_save_before_stop() {
  if ! is_empty "$REDIS_DEFAULT_PASSWORD"; then
    acl_save_command="redis-cli $REDIS_CLI_TLS_CMD -h localhost -p $SERVICE_PORT -a $REDIS_DEFAULT_PASSWORD acl save"
    logging_mask_acl_save_command="${acl_save_command/$REDIS_DEFAULT_PASSWORD/********}"
  else
    acl_save_command="redis-cli $REDIS_CLI_TLS_CMD -h localhost -p $SERVICE_PORT acl save"
    logging_mask_acl_save_command="$acl_save_command"
  fi
  echo "acl save command: $logging_mask_acl_save_command"
  if output=$($acl_save_command 2>&1); then
    echo "acl save command executed successfully: $output"
  else
    echo "failed to execute acl save command: $output"
    exit 1
  fi
}

# seconds this pod may hold its shutdown back while it hands its slots over.
# The hook runs inside the pod's termination grace period, and the server still
# needs time to shut down after it, so keep this well below that period.
PRIMARY_HANDOVER_TIMEOUT_SECONDS=${PRIMARY_HANDOVER_TIMEOUT_SECONDS:-15}
# seconds to wait for a single command sent to another pod
PRIMARY_HANDOVER_COMMAND_TIMEOUT_SECONDS=${PRIMARY_HANDOVER_COMMAND_TIMEOUT_SECONDS:-2}
# a manual failover that has not completed is abandoned by the server after 5s
PRIMARY_HANDOVER_RETRY_INTERVAL=${PRIMARY_HANDOVER_RETRY_INTERVAL:-6}

# The longest the first failover request is held back, in milliseconds; the
# delay itself is random. Replicas of two shards that are asked to take over
# at the same moment start their elections for the same epoch, every primary
# votes once per epoch, and the one that loses may not hold another election
# for four node timeouts: far longer than a pod has to stop. A replica asked a
# little later has seen the new epoch and uses the next one. Shards are asked
# at the same moment whenever their pods are stopped together, by a rolling
# update that goes through the shards in parallel or by a node drain.
PRIMARY_HANDOVER_STAGGER_MAX_MS=${PRIMARY_HANDOVER_STAGGER_MAX_MS:-3000}

# prints a random delay below PRIMARY_HANDOVER_STAGGER_MAX_MS, in seconds
handover_stagger_seconds() {
  local max="$PRIMARY_HANDOVER_STAGGER_MAX_MS" ms
  if ! [[ "$max" =~ ^[0-9]+$ ]] || [ "$max" -le 0 ]; then
    echo "0"
    return
  fi
  ms=$(( (RANDOM * 32768 + RANDOM) % max ))
  printf '%d.%03d\n' $((ms / 1000)) $((ms % 1000))
}

# The second (of handover_clock) by which the handover has to be over. Set by
# handover_primary_before_stop; empty outside of it.
handover_deadline=""

# The clock the deadline is measured on, in whole seconds. A function of its
# own so that the unit tests can set the time instead of waiting for it.
handover_clock() {
  echo "$SECONDS"
}

# redis_cli_exec <host> <port> <command...>
# Runs in a subshell with xtrace off and passes the password through the
# environment, so that it reaches neither the trace nor argv. A command is given
# PRIMARY_HANDOVER_COMMAND_TIMEOUT_SECONDS, or what is left of the handover when
# that is less, and is not sent at all once the handover has run out of time.
redis_cli_exec() {
  (
    { set +x; } 2>/dev/null
    host="$1"
    port="$2"
    shift 2
    user_args=()
    if ! is_empty "$REDIS_DEFAULT_PASSWORD"; then
      export REDISCLI_AUTH="$REDIS_DEFAULT_PASSWORD"
      # the account is named when the component names one, as the cluster's
      # other redis-cli wrappers do
      if ! is_empty "$REDIS_DEFAULT_USER"; then
        user_args=(--user "$REDIS_DEFAULT_USER")
      fi
    fi
    limit="$PRIMARY_HANDOVER_COMMAND_TIMEOUT_SECONDS"
    if ! is_empty "$handover_deadline"; then
      # no command may outlast the handover it belongs to
      remaining=$((handover_deadline - $(handover_clock)))
      if [ "$remaining" -le 0 ]; then
        exit 1
      fi
      if [ "$remaining" -lt "$limit" ]; then
        limit="$remaining"
      fi
    fi
    # never without a bound: handover_primary_before_stop does not start
    # without the timeout command
    # shellcheck disable=SC2086
    timeout "$limit" redis-cli $REDIS_CLI_TLS_CMD "${user_args[@]}" -h "$host" -p "$port" "$@"
  )
}

timeout_available() {
  command -v timeout >/dev/null 2>&1
}

# usage: replication_field <info replication output> <field>
replication_field() {
  echo "$1" | tr -d '\r' | awk -v field="$2" 'index($0, field ":") == 1 {print substr($0, length(field) + 2); exit}'
}

# prints master, slave, or nothing when the node does not answer
replication_role() {
  local replication_info
  replication_info=$(redis_cli_exec "$1" "$2" info replication 2>/dev/null) || true
  replication_field "$replication_info" "role"
}

# A primary that owns no slots serves nothing, so there is nothing to hand over.
# That is the state of a shard being removed, after its slots were moved away.
primary_owns_slots() {
  local myself
  myself=$(redis_cli_exec localhost "$service_port" cluster nodes 2>/dev/null | grep "myself" | head -n 1) || true
  if is_empty "$myself"; then
    # cannot tell, assume it does
    return 0
  fi
  # <id> <addr> <flags> <master> <ping> <pong> <epoch> <link-state> [<slot> ...]
  # Fields 9 and later are the slots the node serves, and the [slot->-id] and
  # [slot-<-id] markers of slots it is migrating or importing, which say nothing
  # about what it owns: a shard being removed can show only those.
  echo "$myself" | awk '
    {for (i = 9; i <= NF; i++) if ($i ~ /^[0-9]+(-[0-9]+)?$/) found = 1}
    END {exit !found}'
}

# replica_state <fqdn> <replication id of the primary> <offset of the primary>
# prints in_sync, syncing, or other (not a replica, or it does not answer).
# A replica is in sync when its link is up and it has reached the offset this
# primary held when it was sampled, in the same replication history. The link
# alone is not enough: it is up as soon as a partial resync is accepted, before
# the replica has received the backlog it missed. A manual failover would not
# lose anything with such a replica, it waits for it to catch up, but it pauses
# this primary's writes while it waits and gives up after 5 s.
replica_state() {
  local replication_info role offset
  replication_info=$(redis_cli_exec "$1" "$service_port" info replication 2>/dev/null) || true
  role=$(replication_field "$replication_info" "role")
  if [ "$role" != "slave" ]; then
    echo "other"
    return
  fi
  offset=$(replication_field "$replication_info" "slave_repl_offset")
  if [ "$(replication_field "$replication_info" "master_link_status")" = "up" ] &&
    ! is_empty "$2" && [ "$(replication_field "$replication_info" "master_replid")" = "$2" ] &&
    [[ "$offset" =~ ^[0-9]+$ ]] && [[ "$3" =~ ^[0-9]+$ ]] && [ "$offset" -ge "$3" ]; then
    echo "in_sync"
  else
    echo "syncing"
  fi
}

# replica_follows <fqdn> <node id of this primary>
# Whether the pod itself names this primary as the node it replicates: returns
# 0 when it does, 1 when it names another node, and 2 when that could not be
# told (this primary's id is not known, or the pod did not answer), which is
# worth asking again. The replication id and offset say a pod holds this
# primary's data, not that it is this primary's replica now, and a CLUSTER
# FAILOVER sent to a replica of another primary takes over that one.
replica_follows() {
  local nodes master
  if is_empty "$2"; then
    return 2
  fi
  nodes=$(redis_cli_exec "$1" "$service_port" cluster nodes 2>/dev/null) || true
  # <id> <addr> <flags> <master> ...
  master=$(echo "$nodes" | tr -d '\r' | awk '$3 ~ /myself/ {print $4; exit}')
  if is_empty "$master"; then
    return 2
  fi
  [ "$master" = "$2" ]
}

# Hand the shard over to an in-sync replica before this primary stops.
#
# KubeBlocks calls the switchover action before it deletes a primary, but it
# ignores a failure of that action, and a node drain or a manual pod delete
# never calls it at all. This hook is the last point where the primary is still
# up, so a planned stop becomes a manual failover instead of a crash that the
# cluster has to detect.
#
# It never fails and never blocks for longer than
# PRIMARY_HANDOVER_TIMEOUT_SECONDS: with no replica that can take over, the
# pod stops anyway.
handover_primary_before_stop() {
  service_port=${SERVICE_PORT:-6379}
  # an absolute deadline: every command below is cut to what is left of it, so
  # several slow or unreachable pods can not add up to more than the timeout
  handover_deadline=$(($(handover_clock) + PRIMARY_HANDOVER_TIMEOUT_SECONDS))

  # Every command of the handover is bounded with it. Without it a pod that
  # does not answer could hold the hook for the whole termination grace period,
  # so the pod stops as it did before the handover existed.
  if ! timeout_available; then
    echo "the timeout command is not available, stopping without a handover"
    return 0
  fi

  if [ "$(replication_role localhost "$service_port")" != "master" ]; then
    echo "this pod is not a primary, no handover needed"
    return 0
  fi
  if is_empty "$CURRENT_SHARD_POD_FQDN_LIST"; then
    echo "no pod list for this shard, skip the handover"
    return 0
  fi
  if ! primary_owns_slots; then
    echo "this primary owns no slots, no handover needed"
    return 0
  fi

  local replica_fqdns=()
  local pod_fqdn
  IFS=',' read -ra shard_pod_fqdns <<< "$CURRENT_SHARD_POD_FQDN_LIST"
  for pod_fqdn in "${shard_pod_fqdns[@]}"; do
    case "$pod_fqdn" in
      "$CURRENT_POD_NAME".*|"") ;;
      *) replica_fqdns+=("$pod_fqdn") ;;
    esac
  done
  if [ ${#replica_fqdns[@]} -eq 0 ]; then
    echo "this shard has no other pod, no handover possible"
    return 0
  fi

  local attempt=0
  local next_request=0
  local replica_syncing result local_info candidate primary_id="" follows stagger
  stagger=$(handover_stagger_seconds)
  echo "holding the handover back for ${stagger}s, so that shards stopped together do not ask at once"
  sleep_when_ut_mode_false "$stagger"
  # the attempts bound the loop where time does not pass (the unit tests)
  while [ "$attempt" -lt "$PRIMARY_HANDOVER_TIMEOUT_SECONDS" ] && [ "$(handover_clock)" -lt "$handover_deadline" ]; do
    # sampled before the replicas are asked: one that has reached this offset
    # since then has caught up
    local_info=$(redis_cli_exec localhost "$service_port" info replication 2>/dev/null) || true
    if [ "$(replication_field "$local_info" "role")" = "slave" ]; then
      echo "handover done, this pod is now a replica"
      return 0
    fi

    if [ "$attempt" -ge "$next_request" ]; then
      replica_syncing="false"
      # asked again for as long as it did not answer: one lost reply must not
      # cost the handover
      if ! [[ "$primary_id" =~ ^[0-9a-f]{40}$ ]]; then
        primary_id=$(redis_cli_exec localhost "$service_port" cluster myid 2>/dev/null | tr -d '\r') || true
        [[ "$primary_id" =~ ^[0-9a-f]{40}$ ]] || primary_id=""
      fi
      for pod_fqdn in "${replica_fqdns[@]}"; do
        if [ "$(handover_clock)" -ge "$handover_deadline" ]; then
          # out of time part way through the pods: not the same as none answering
          replica_syncing="true"
          break
        fi
        candidate=$(replica_state "$pod_fqdn" "$(replication_field "$local_info" "master_replid")" "$(replication_field "$local_info" "master_repl_offset")")
        if [ "$candidate" = "in_sync" ]; then
          follows=0
          replica_follows "$pod_fqdn" "$primary_id" || follows=$?
          if [ "$follows" -eq 1 ]; then
            echo "$pod_fqdn does not name this primary as the node it replicates, not asking it"
            candidate="other"
          elif [ "$follows" -ne 0 ]; then
            echo "could not confirm that $pod_fqdn replicates this primary, asking again"
            candidate="syncing"
          fi
        fi
        case "$candidate" in
          in_sync)
            result=$(redis_cli_exec "$pod_fqdn" "$service_port" cluster failover 2>&1) || true
            echo "requested a failover to $pod_fqdn: $result"
            if [ "$result" = "OK" ]; then
              next_request=$((attempt + PRIMARY_HANDOVER_RETRY_INTERVAL))
              break
            fi
            replica_syncing="true"
            ;;
          syncing)
            replica_syncing="true"
            ;;
        esac
      done
      if [ "$next_request" -le "$attempt" ] && [ "$replica_syncing" = "false" ]; then
        echo "no replica of this shard can take over, stopping without a handover"
        return 0
      fi
    fi

    attempt=$((attempt + 1))
    # never sleep past the deadline
    if [ $(($(handover_clock) + 1)) -gt "$handover_deadline" ]; then
      break
    fi
    sleep_when_ut_mode_false 1
  done

  echo "handover did not complete within ${PRIMARY_HANDOVER_TIMEOUT_SECONDS}s, stopping anyway"
  return 0
}

# This is magic for shellspec ut framework.
# Sometime, functions are defined in a single shell script.
# You will want to test it. but you do not want to run the script.
# When included from shellspec, __SOURCED__ variable defined and script
# end here. The script path is assigned to the __SOURCED__ variable.
${__SOURCED__:+false} : || return 0

# main
load_common_library
# the handover must never keep the ACL file from being saved
# Kubernetes keeps nothing a hook prints unless it fails, and what this one
# decided is the only record of why a primary stopped without a handover: the
# output goes to the container's own, when that can be written to.
if (: >> /proc/1/fd/1) 2>/dev/null; then
  exec >> /proc/1/fd/1 2>&1
fi
handover_primary_before_stop || true
acl_save_before_stop
