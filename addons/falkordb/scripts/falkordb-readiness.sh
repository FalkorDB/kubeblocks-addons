#!/bin/bash

# Readiness check for a FalkorDB data pod, of a shard of a cluster and of a
# primary/replica deployment alike.
#
# Answering a command says the server process is up; it says nothing about
# whether a replica holds the data. A replica that has just restarted answers
# while it is still running its sync with the primary. KubeBlocks counts a Ready
# pod as available during a rolling update and moves on to the primary, so a
# replica must not report Ready before it has caught up.
#
#   loading its data                         -> not Ready
#   primary                                  -> Ready when it answers
#   replica, link up, caught up              -> Ready
#   replica, link up, still behind           -> not Ready
#   replica, link down, primary answers      -> not Ready (it is syncing)
#   replica, primary busy (no reply in time) -> not Ready
#   replica, primary gone (nothing listens)  -> Ready
#   REPLICATION_MODE set                     -> Ready when it answers
#
# "Caught up" is the test the cluster start script uses before it lets a node
# be promoted (replica_caught_up in falkordb-cluster-server-start.sh): the link
# is up as soon as a partial resync is accepted, before the replica has received
# the backlog it missed, so the replica also has to reach an offset the primary
# held after that. It is asked for once per run of the server, for as long as
# the link stays up: after
# that a replica under write load is always a little behind, and that must not
# make it flap. Once the probe sees the link down, the replica is not Ready and
# has to pass the test again when the link is back.
#
# A replica whose primary is gone is Ready on purpose. It cannot sync,
# so holding it not Ready achieves nothing. It also keeps podManagementPolicy
# OrderedReady from deadlocking: when pod 0 is the replica and both pods are
# down, pod 1 is only created once pod 0 is Ready. Whether such a replica may
# be promoted is not decided here but by the cluster's failover guard, or by
# Sentinel.
#
# With REPLICATION_MODE set (see falkordb-start.sh) every pod is a replica of a
# primary outside the deployment, or of nothing. No pod here is waiting to take
# over from another, so there is no rollout to hold back, and a follower whose
# source answers but never accepts it would otherwise keep pod 0 not Ready and
# the rest of the deployment from being created.

# This is magic for shellspec ut framework. "test" is a `test [expression]` well known as a shell command.
# Normally test without [expression] returns false. It means that __() { :; }
# function is defined if this script runs directly.
#
# shellspec overrides the test command and returns true *once*. It means that
# __() function defined internally by shellspec is called.
#
# In other words. If not in test mode, __ is just a comment. If test mode, __
# is a interception point.
#
# you should set ut_mode="true" when you want to run the script in shellspec file.
#
# shellcheck disable=SC2034
ut_mode="false"
test || __() {
  # No xtrace here: the probe runs every few seconds and its output is only
  # surfaced when it fails. No errexit either: every status is checked.
  :
}

# seconds to wait for the primary to answer before treating it as unreachable.
# It has to stay well below the probe's timeoutSeconds.
PRIMARY_PING_TIMEOUT_SECONDS=${PRIMARY_PING_TIMEOUT_SECONDS:-2}
# how many times, a second apart, the replica is checked against one sample of
# its primary within a single run of the probe. With the wait for the primary
# this has to fit the shortest probe timeout that runs this script (5 s).
REPLICA_CATCH_UP_CHECKS=${REPLICA_CATCH_UP_CHECKS:-2}

load_common_library() {
  # the common.sh scripts is mounted to the same path which is defined in the cmpd.spec.scripts
  common_library_file="/scripts/common.sh"
  # shellcheck disable=SC1090
  source "${common_library_file}"
}

# redis_cli <host> <port> <command...>
# The password goes through the environment so that it never shows up in argv.
# The account is named when the component names one (REDIS_DEFAULT_USER), as
# the cluster's other redis-cli wrappers do.
redis_cli() {
  local host="$1"
  local port="$2"
  shift 2
  if ! is_empty "$REDIS_DEFAULT_PASSWORD"; then
    local user_args=()
    if ! is_empty "$REDIS_DEFAULT_USER"; then
      user_args=(--user "$REDIS_DEFAULT_USER")
    fi
    # shellcheck disable=SC2086
    REDISCLI_AUTH="$REDIS_DEFAULT_PASSWORD" redis-cli $REDIS_CLI_TLS_CMD "${user_args[@]}" -h "$host" -p "$port" "$@"
  else
    # shellcheck disable=SC2086
    redis-cli $REDIS_CLI_TLS_CMD -h "$host" -p "$port" "$@"
  fi
}

# redis_cli_with_timeout <seconds> <host> <port> <command...>
redis_cli_with_timeout() {
  local seconds="$1"
  shift
  if ! command -v timeout >/dev/null 2>&1; then
    redis_cli "$@"
    return
  fi
  local host="$1"
  local port="$2"
  shift 2
  (
    user_args=()
    if ! is_empty "$REDIS_DEFAULT_PASSWORD"; then
      export REDISCLI_AUTH="$REDIS_DEFAULT_PASSWORD"
      if ! is_empty "$REDIS_DEFAULT_USER"; then
        user_args=(--user "$REDIS_DEFAULT_USER")
      fi
    fi
    # shellcheck disable=SC2086
    timeout "$seconds" redis-cli $REDIS_CLI_TLS_CMD "${user_args[@]}" -h "$host" -p "$port" "$@"
  )
}

# usage: replication_info_field <info replication output> <field>
# prints everything after the field's name: an IPv6 master_host holds colons itself
replication_info_field() {
  echo "$1" | tr -d '\r' | awk -v field="$2" 'index($0, field ":") == 1 {print substr($0, length(field) + 2); exit}'
}

# Any reply from the server, even an error, proves that it is there.
is_server_reply() {
  case "$1" in
    PONG*|\#*|LOADING*|BUSY*|NOAUTH*|WRONGPASS*|NOPERM*|MASTERDOWN*|ERR*)
      return 0
      ;;
  esac
  return 1
}

# seconds to wait for the primary's port to accept a connection
PRIMARY_CONNECT_TIMEOUT_SECONDS=${PRIMARY_CONNECT_TIMEOUT_SECONDS:-1}

# usage: primary_port_open <host> <port>
# A primary that is busy, with a long query say, accepts a connection and then
# does not answer in time. That is not a primary that is gone, and a replica
# must not be let through on it. Only the connection is tried, so TLS and
# authentication do not matter here.
primary_port_open() {
  if command -v timeout >/dev/null 2>&1; then
    timeout "$PRIMARY_CONNECT_TIMEOUT_SECONDS" bash -c 'exec 3<>"/dev/tcp/$0/$1"' "$1" "$2" 2>/dev/null
  else
    (exec 3<>"/dev/tcp/$1/$2") 2>/dev/null
  fi
}

# usage: primary_is_there <host> <port> <what a command sent to it printed>
# returns 0 when the primary replied, with anything, or at least listens
primary_is_there() {
  is_server_reply "$3" || primary_port_open "$1" "$2"
}

# usage: replica_reached <info replication output of the replica> <replication id> <offset>
# An offset only compares within one replication history.
replica_reached() {
  local local_offset
  [ "$(replication_info_field "$1" master_replid)" = "$2" ] || return 1
  local_offset=$(replication_info_field "$1" slave_repl_offset)
  [[ "$local_offset" =~ ^[0-9]+$ ]] || return 1
  [ "$local_offset" -ge "$3" ]
}

caught_up_marker() {
  echo "${READINESS_STATE_DIR:-/tmp}/falkordb-replica-caught-up"
}

forget_caught_up() {
  rm -f "$(caught_up_marker)" 2>/dev/null || true
}

# The marker holds the run id of the server that caught up, so it says nothing
# about a server started later, whether or not the file outlived the old one.
server_run_id=""
caught_up_before() {
  ! is_empty "$server_run_id" && [ "$(cat "$(caught_up_marker)" 2>/dev/null)" = "$server_run_id" ]
}

remember_caught_up() {
  # best effort: without the marker the check simply runs again next time
  if ! is_empty "$server_run_id"; then
    echo "$server_run_id" > "$(caught_up_marker)" 2>/dev/null || true
  fi
}

# usage: check_replica_caught_up <primary host> <primary port>
# returns 0 when the replica has reached an offset the primary held when it was
# sampled, or when the primary is gone; 1 while the replica is behind or the
# primary is there but could not be sampled.
check_replica_caught_up() {
  local primary_host="$1"
  local primary_port="$2"
  local primary_info target_offset target_replid replication_info check

  primary_info=$(redis_cli_with_timeout "$PRIMARY_PING_TIMEOUT_SECONDS" "$primary_host" "$primary_port" info replication 2>&1)
  target_offset=$(replication_info_field "$primary_info" master_repl_offset)
  target_replid=$(replication_info_field "$primary_info" master_replid)
  if ! [[ "$target_offset" =~ ^[0-9]+$ ]] || is_empty "$target_replid"; then
    if primary_is_there "$primary_host" "$primary_port" "$primary_info"; then
      echo "could not read the offset of the primary $primary_host:$primary_port: ${primary_info:-no reply in time}" >&2
      return 1
    fi
    echo "the primary $primary_host:$primary_port is unreachable, reporting ready"
    return 0
  fi

  for ((check = 1; check <= REPLICA_CATCH_UP_CHECKS; check++)); do
    # the replica has moved on since its info was read
    replication_info=$(redis_cli localhost "$service_port" info replication 2>&1)
    if [ "$(replication_info_field "$replication_info" master_link_status)" != "up" ]; then
      break
    fi
    if replica_reached "$replication_info" "$target_replid" "$target_offset"; then
      remember_caught_up
      return 0
    fi
    if [ "$check" -lt "$REPLICA_CATCH_UP_CHECKS" ]; then
      sleep_when_ut_mode_false 1
    fi
  done

  echo "replica has not caught up with its primary $primary_host:$primary_port yet" >&2
  return 1
}

check_ready() {
  service_port=${SERVICE_PORT:-6379}
  local replication_info role link_status primary_host primary_port

  # one command in the common case: a server that is building a large index can
  # take seconds to answer each one. INFO is answered while the server loads its
  # data, when PING and every other command get LOADING, so the persistence
  # section is read with it and loading has to be over. The server section
  # gives the run id the caught-up marker is tied to.
  replication_info=$(redis_cli localhost "$service_port" info server replication persistence 2>&1)
  role=$(replication_info_field "$replication_info" role)
  server_run_id=$(replication_info_field "$replication_info" run_id)

  if [ "$role" != "master" ] && [ "$role" != "slave" ]; then
    echo "falkordb is not answering, response: $replication_info" >&2
    return 1
  fi
  if [ "$(replication_info_field "$replication_info" loading)" != "0" ]; then
    # A server loads when it starts and when a full sync replaces its data.
    # Either way what it had caught up with is gone, and a probe may see
    # nothing of a resync but this.
    forget_caught_up
    echo "falkordb is loading its data" >&2
    return 1
  fi
  if [ "$role" = "master" ]; then
    # what it caught up with as a replica says nothing about the next time
    forget_caught_up
    echo "FalkorDB is ready"
    return 0
  fi
  if ! is_empty "$REPLICATION_MODE"; then
    echo "FalkorDB is ready (REPLICATION_MODE is $REPLICATION_MODE)"
    return 0
  fi

  link_status=$(replication_info_field "$replication_info" master_link_status)
  primary_host=$(replication_info_field "$replication_info" master_host)
  primary_port=$(replication_info_field "$replication_info" master_port)
  if is_empty "$primary_host" || is_empty "$primary_port"; then
    echo "replica has no primary configured, reporting ready"
    return 0
  fi

  if [ "$link_status" != "up" ]; then
    # the next time the link is up the replica may be receiving a backlog it
    # missed, so it has to pass the offset test again
    forget_caught_up
  fi

  if [ "$link_status" = "up" ]; then
    if ! caught_up_before; then
      check_replica_caught_up "$primary_host" "$primary_port" || return 1
    fi
    echo "FalkorDB is ready"
    return 0
  fi

  if primary_is_there "$primary_host" "$primary_port" "$(redis_cli_with_timeout "$PRIMARY_PING_TIMEOUT_SECONDS" "$primary_host" "$primary_port" ping 2>&1)"; then
    echo "replica is not in sync with its primary $primary_host:$primary_port (master_link_status:$link_status)" >&2
    return 1
  fi

  echo "replica link is down and its primary $primary_host:$primary_port is unreachable, reporting ready"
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
check_ready || exit 1
