#!/bin/bash

# Based on the Component Definition API, FalkorDB deployed independently, this script is used to register FalkorDB to Sentinel.
# And the script will only be executed once during the initialization of the FalkorDB cluster.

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
# shellcheck disable=SC2128
# shellcheck disable=SC2207
# shellcheck disable=SC2034
ut_mode="false"
test || __() {
  # when running in non-unit test mode, set the options "set -ex".
  set -ex;
}

# Set by the falkordb-register-to-sentinel OpsDefinition after a sentinel pod was
# rebuilt: only that sentinel is registered, the others already monitor the master.
REBUILD_SENTINEL_POD_NAME=${REBUILD_SENTINEL_POD_NAME:-""}
# The settings sentinel monitors the primary with. Each can be set for one
# database through an env var in the Cluster's componentSpecs[].env, which
# KubeBlocks adds to every container of the component, the lifecycle actions'
# included:
#   SENTINEL_QUORUM                   sentinels that must agree the primary is down (2)
#   SENTINEL_DOWN_AFTER_MILLISECONDS  how long it must stay unreachable first (30000)
#   SENTINEL_FAILOVER_TIMEOUT         failover-timeout in milliseconds (60000)
#   SENTINEL_PARALLEL_SYNCS           replicas resynced at once after a failover (1)
# 30 s down-after rides out a primary that restarts (it is back in about 5 s):
# with a shorter time sentinel fails over a primary that has already restarted
# and taken writes, and those writes are lost. A value that is not a positive
# integer of at most 2147483647 fails the registration rather than being ignored.
default_sentinel_quorum=2
default_sentinel_down_after_ms=30000
default_sentinel_failover_timeout_ms=60000
default_sentinel_parallel_syncs=1
# Set by the falkordb-register-to-sentinel OpsDefinition: the database already
# runs, so the settings the established sentinels have win over the env, which
# may predate a change made to them since (see load_established_sentinel_settings).
KEEP_ESTABLISHED_SENTINEL_SETTINGS=${KEEP_ESTABLISHED_SENTINEL_SETTINGS:-"false"}
# The settings read from an established sentinel, in established_<field> with
# the dashes of the sentinel field name as underscores (no associative array, so
# that the script still parses in bash 3).
established_quorum=""
established_down_after_milliseconds=""
established_failover_timeout=""
established_parallel_syncs=""
redis_announce_host_value=""
redis_announce_port_value=""
redis_default_service_port=${SERVICE_PORT:-6379}
# The start script creates /data/.fixed_pod_ip_enabled from FIXED_POD_IP_ENABLED.
# The falkordb-register-to-sentinel ops pod has no /data, so it passes the env instead.
if [ -f /data/.fixed_pod_ip_enabled ] || [ "${FIXED_POD_IP_ENABLED:-}" == "true" ]; then
  # if the file /data/.fixed_pod_ip_enabled exists, it means that the redis pod is running in fixed pod ip mode.
  FIXED_POD_IP_ENABLED=true
else
  FIXED_POD_IP_ENABLED=false
fi

load_common_library() {
  # the common.sh scripts is mounted to the same path which is defined in the cmpd.spec.scripts
  common_library_file="/scripts/common.sh"
  # shellcheck disable=SC1090
  source "${common_library_file}"
}

get_announce_hostname_override_or_default() {
  local default_value="$1"
  local pod_name="$2"
  if is_empty "$ANNOUNCE_HOSTNAME_OVERRIDE"; then
    echo "$default_value"
    return
  fi
  # What is being registered here is the primary's address, so the template is
  # expanded with the primary's pod name rather than the pod running the action.
  echo "${ANNOUNCE_HOSTNAME_OVERRIDE//\$(POD_NAME)/$pod_name}"
}

init_redis_service_port() {
  if env_exist SERVICE_PORT; then
    redis_default_service_port=$SERVICE_PORT
  fi
}

extract_lb_host_by_svc_name() {
  local svc_name="$1"
  for lb_composed_name in $(echo "$REDIS_LB_ADVERTISED_HOST" | tr ',' '\n' ); do
    if [[ ${lb_composed_name} == *":"* ]]; then
       if [[ ${lb_composed_name%:*} == "$svc_name" ]]; then
         echo "${lb_composed_name#*:}"
         break
       fi
    else
       break
    fi
  done
}

# TODO: if instanceTemplate is specified, the pod service could not be parsed from the pod ordinal.
parse_redis_primary_announce_addr() {
  if is_empty "$REDIS_ADVERTISED_PORT"; then
     REDIS_ADVERTISED_PORT="$REDIS_LB_ADVERTISED_PORT"
  fi
  if is_empty "$REDIS_ADVERTISED_PORT"; then
    echo "Environment variable REDIS_ADVERTISED_PORT not found. Ignoring."
    # if redis primary is in host network mode, use the host ip and port as the announce ip and port first
    if ! is_empty "${REDIS_HOST_NETWORK_PORT}"; then
      redis_announce_port_value="$REDIS_HOST_NETWORK_PORT"
      # the post provision action is executed in the primary pod, so we can get the host ip from the env defined in the action context.
      redis_announce_host_value="$CURRENT_POD_HOST_IP"
      echo "redis is in host network mode, use the host ip:$CURRENT_POD_HOST_IP and port:$REDIS_HOST_NETWORK_PORT as the announce ip and port."
    fi
    return 0
  fi

  local pod_name="$1"
  local found=false
  pod_name_ordinal=$(extract_obj_ordinal "$pod_name")
  # the value format of REDIS_ADVERTISED_PORT is "pod1Svc:advertisedPort1,pod2Svc:advertisedPort2,..."
  # shellcheck disable=SC2207
  advertised_ports=($(split "$REDIS_ADVERTISED_PORT" ","))
  for advertised_port in "${advertised_ports[@]}"; do
    # shellcheck disable=SC2207
    parts=($(split "$advertised_port" ":"))
    local svc_name="${parts[0]}"
    local port="${parts[1]}"
    svc_name_ordinal=$(extract_obj_ordinal "$svc_name")
    if [[ "$svc_name_ordinal" == "$pod_name_ordinal" ]]; then
      echo "Found matching svcName and port for podName '$pod_name', REDIS_ADVERTISED_PORT: $REDIS_ADVERTISED_PORT. svcName: $svc_name, port: $port."
      redis_announce_port_value="$port"
      # TODO: get the host ip from env defined in the action context.
      lb_host=$(extract_lb_host_by_svc_name "$svc_name")
      if [ -n "$lb_host" ]; then
        echo "Found load balancer host for svcName '$svc_name', value is '$lb_host'."
        redis_announce_host_value="$lb_host"
        redis_announce_port_value="${SERVICE_PORT:-6379}"
      else
        redis_announce_host_value="$CURRENT_POD_HOST_IP"
      fi
      found=true
      break
    fi
  done

  if equals "$found" false; then
    echo "Error: No matching svcName and port found for podName '$pod_name', REDIS_ADVERTISED_PORT: $REDIS_ADVERTISED_PORT. Exiting." >&2
    exit 1
  fi
}

# the sentinel fields this script sets for the master it registers
sentinel_setting_fields=(quorum down-after-milliseconds failover-timeout parallel-syncs)

# A positive integer of at most 2147483647 (2^31-1), the same limit the start and
# switchover scripts apply to the env.
is_valid_sentinel_setting() {
  [[ "$1" =~ ^[1-9][0-9]{0,9}$ ]] && [ "$1" -le 2147483647 ]
}

# usage: sentinel_setting_env_name <field>
sentinel_setting_env_name() {
  case $1 in
    quorum) echo "SENTINEL_QUORUM" ;;
    down-after-milliseconds) echo "SENTINEL_DOWN_AFTER_MILLISECONDS" ;;
    failover-timeout) echo "SENTINEL_FAILOVER_TIMEOUT" ;;
    parallel-syncs) echo "SENTINEL_PARALLEL_SYNCS" ;;
    *) echo "Error: unknown sentinel setting $1" >&2; return 1 ;;
  esac
}

# usage: sentinel_setting_default <field>
sentinel_setting_default() {
  case $1 in
    quorum) echo "$default_sentinel_quorum" ;;
    down-after-milliseconds) echo "$default_sentinel_down_after_ms" ;;
    failover-timeout) echo "$default_sentinel_failover_timeout_ms" ;;
    parallel-syncs) echo "$default_sentinel_parallel_syncs" ;;
    *) echo "Error: unknown sentinel setting $1" >&2; return 1 ;;
  esac
}

# usage: resolve_sentinel_setting <field>
# Prints the value to register: the one the established sentinels have (only
# set when KEEP_ESTABLISHED_SENTINEL_SETTINGS is true), else the env var's,
# else the default. Fails for an env value that is not valid.
resolve_sentinel_setting() {
  local field=$1 env_name value established_var
  established_var="established_${field//-/_}"
  value="${!established_var:-}"
  if ! is_empty "$value"; then
    echo "$value"
    return 0
  fi
  env_name=$(sentinel_setting_env_name "$field") || return 1
  value="${!env_name:-}"
  if is_empty "$value"; then
    sentinel_setting_default "$field"
    return
  fi
  if ! is_valid_sentinel_setting "$value"; then
    echo "Error: $env_name='$value' is not a positive integer of at most 2147483647" >&2
    return 1
  fi
  echo "$value"
}

# Checks every setting before any sentinel is touched, so that a bad value
# fails the registration instead of leaving the sentinels half configured.
validate_sentinel_settings() {
  local field failed=0
  for field in "${sentinel_setting_fields[@]}"; do
    resolve_sentinel_setting "$field" > /dev/null || failed=1
  done
  return $failed
}

construct_sentinel_sub_command() {
  local command=$1
  local master_name=$2
  local redis_primary_host=$3
  local redis_primary_port=$4

  local value
  case $command in
    "monitor")
      value=$(resolve_sentinel_setting quorum) || return 1
      echo "SENTINEL monitor $master_name $redis_primary_host $redis_primary_port $value"
      ;;
    # quorum too: SENTINEL monitor sets it only for a master the sentinel does
    # not monitor yet, and is skipped for one it does
    "quorum"|"down-after-milliseconds"|"failover-timeout"|"parallel-syncs")
      value=$(resolve_sentinel_setting "$command") || return 1
      echo "SENTINEL set $master_name $command $value"
      ;;
    "auth-user")
      echo "SENTINEL set $master_name auth-user $REDIS_SENTINEL_USER"
      ;;
    "auth-pass")
      if ! is_empty "$REDIS_SENTINEL_PASSWORD"; then
        echo "SENTINEL set $master_name auth-pass $REDIS_SENTINEL_PASSWORD"
      fi
      ;;
    *)
      echo "Unknown command: $command" >&2
      return 1
      ;;
  esac
}

check_connectivity() {
  local host=$1
  local port=$2
  local password=$3
  echo "Checking connectivity to $host on port $port using redis-cli..."
  if is_empty "$password"; then
    redis-cli $REDIS_CLI_TLS_CMD -h "$host" -p "$port" PING | grep -q "PONG"
  else
    redis-cli $REDIS_CLI_TLS_CMD -h "$host" -p "$port" -a "$password" PING | grep -q "PONG"
  fi
  if [ $? -eq 0 ]; then
    echo "$host is reachable on port $port."
    return 0
  else
    echo "$host is not reachable on port $port." >&2
    return 1
  fi
}

# function to execute and log redis-cli command
execute_sentinel_sub_command() {
  local sentinel_host=$1
  local sentinel_port=$2
  local command=$3

  local output
  if is_empty "$SENTINEL_PASSWORD"; then
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" $command)
  else
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" -a "$SENTINEL_PASSWORD" $command)
  fi
  local status=$?
  echo "$output"

  if [ $status -ne 0 ] || ! equals "$output" "OK"; then
    echo "Command failed with status $status or output:$output not OK." >&2
    return 1
  else
    echo "Command executed successfully."
    return 0
  fi
}

get_master_addr_by_name(){
  local sentinel_host=$1
  local sentinel_port=$2
  local command=$3
  local output
  if is_empty "$SENTINEL_PASSWORD"; then
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" $command)
  else
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" -a "$SENTINEL_PASSWORD" $command)
  fi
  local status=$?
  if [ $status -ne 0 ]; then
    echo "Command failed with status $status." >&2
    return 1
  fi
  local ip_addr=$(echo "$output" | head -n1)
  if is_empty "$ip_addr" || echo "$ip_addr" | grep -E '^([a-zA-Z0-9-]+\.[a-zA-Z0-9-]+\.default\.svc(\.[a-zA-Z0-9.-]+)?|([0-9]{1,3}\.){3}[0-9]{1,3})$' > /dev/null; then
    echo "$output" 
    return 0
  else
    echo "Command failed with $output" >&2
    return 1
  fi
}

# usage: register_to_sentinel <sentinel_host> <master_name> <redis_primary_host> <redis_primary_port>
# redis sentinel configuration refer: https://redis.io/docs/management/sentinel/#configuring-sentinel
register_to_sentinel() {
  local sentinel_host=$1
  local master_name=$2
  local sentinel_port=${SENTINEL_SERVICE_PORT:-26379}
  local redis_primary_host=$3
  local redis_primary_port=$4

  unset_xtrace_when_ut_mode_false
  # Check connectivity to sentinel host and redis primary host
  call_func_with_retry 3 5 check_connectivity "$sentinel_host" "$sentinel_port" "$SENTINEL_PASSWORD" || exit 1
  call_func_with_retry 3 5 check_connectivity "$redis_primary_host" "$redis_primary_port" "$REDIS_DEFAULT_PASSWORD" || exit 1

  # Check if Sentinel is already monitoring the FalkorDB primary
  if ! master_addr=$(call_func_with_retry 3 5 get_master_addr_by_name "$sentinel_host" "$sentinel_port" "SENTINEL get-master-addr-by-name $master_name"); then
    echo "Failed to get master address after maximum retries." >&2
    exit 1
  fi
  if is_empty "$master_addr"; then
    echo "Sentinel is not monitoring $master_name. Registering it..."
    # Register the FalkorDB primary with Sentinel
    sentinel_monitor_cmd=$(construct_sentinel_sub_command "monitor" "$master_name" "$redis_primary_host" "$redis_primary_port") || exit 1
    call_func_with_retry 3 5 execute_sentinel_sub_command "$sentinel_host" "$sentinel_port" "$sentinel_monitor_cmd" || exit 1
  else
    echo "Sentinel is already monitoring $master_name at $master_addr. Skipping monitor registration."
  fi
  #configure the FalkorDB primary with Sentinel
  sentinel_configure_commands=("quorum" "down-after-milliseconds" "failover-timeout" "parallel-syncs" "auth-pass")
  if [ "$IS_REDIS5" != "true" ]; then
    sentinel_configure_commands+=("auth-user")
  fi
  for cmd in "${sentinel_configure_commands[@]}"
  do
    sentinel_cli_cmd=$(construct_sentinel_sub_command "$cmd" "$master_name" "$redis_primary_host" "$redis_primary_port") || exit 1
    if [ -n "$sentinel_cli_cmd" ]; then
       call_func_with_retry 3 5 execute_sentinel_sub_command "$sentinel_host" "$sentinel_port" "$sentinel_cli_cmd" || exit 1
    fi
  done
  set_xtrace_when_ut_mode_false
  echo "redis sentinel register to $sentinel_host succeeded!"
}

function register_to_sentinel_for_redis5() {
  local sentinel_pod_fqdn=${1:? "Error: Required argument sentinel_pod_fqdn is not set."}
  sentinel_pod_ip=$(getent hosts "$sentinel_pod_fqdn" | awk '{ print $1 }')
  if [ -z "$sentinel_pod_ip" ]; then
    echo "Error: Failed to resolve pod ip for $sentinel_pod_fqdn."
    exit 1
  fi
  if ! is_empty "$redis_announce_host_value" && ! is_empty "$redis_announce_port_value"; then
    redis_primary_host=$(get_announce_hostname_override_or_default "$redis_announce_host_value" "$redis_default_primary_pod_name")
    echo "register to sentinel:$sentinel_pod_fqdn with announce addr: redis_primary_host=$redis_primary_host, redis_announce_port_value=$redis_announce_port_value"
    register_to_sentinel "$sentinel_pod_ip" "$master_name" "$redis_primary_host" "$redis_announce_port_value"
  elif [ "$FIXED_POD_IP_ENABLED" == "true" ]; then
    # the post provision action is executed in the primary pod, so we can get the primary pod ip from the env defined in the action context.
    redis_primary_host=$(get_announce_hostname_override_or_default "$CURRENT_POD_IP" "$redis_default_primary_pod_name")
    echo "register to sentinel:$sentinel_pod_fqdn with fixed primary host: redis_primary_host=$redis_primary_host, redis_default_service_port=$redis_default_service_port"
    register_to_sentinel "$sentinel_pod_ip" "$master_name" "$redis_primary_host" "$redis_default_service_port"
  else
    redis_primary_host=$(get_announce_hostname_override_or_default "$redis_default_primary_pod_fqdn" "$redis_default_primary_pod_name")
    echo "register to sentinel:$sentinel_pod_fqdn with pod host: redis_primary_host=$redis_primary_host, redis_default_service_port=$redis_default_service_port"
    register_to_sentinel "$sentinel_pod_ip" "$master_name" "$redis_primary_host" "$redis_default_service_port"
  fi
}

function register_to_sentinel_for_redis() {
  local sentinel_pod_fqdn=${1:? "Error: Required argument sentinel_pod_fqdn is not set."}
  if ! is_empty "$redis_announce_host_value" && ! is_empty "$redis_announce_port_value"; then
    redis_primary_host=$(get_announce_hostname_override_or_default "$redis_announce_host_value" "$redis_default_primary_pod_name")
    echo "register to sentinel:$sentinel_pod_fqdn with announce addr: redis_primary_host=$redis_primary_host, redis_announce_port_value=$redis_announce_port_value"
    register_to_sentinel "$sentinel_pod_fqdn" "$master_name" "$redis_primary_host" "$redis_announce_port_value"
  elif [ "$FIXED_POD_IP_ENABLED" == "true" ]; then
    # the post provision action is executed in the primary pod, so we can get the primary pod ip from the env defined in the action context.
    redis_primary_host=$(get_announce_hostname_override_or_default "$CURRENT_POD_IP" "$redis_default_primary_pod_name")
    echo "register to sentinel:$sentinel_pod_fqdn with fixed primary host: redis_primary_host=$redis_primary_host, redis_default_service_port=$redis_default_service_port"
    register_to_sentinel "$sentinel_pod_fqdn" "$master_name" "$redis_primary_host" "$redis_default_service_port"
  else
    redis_primary_host=$(get_announce_hostname_override_or_default "$redis_default_primary_pod_fqdn" "$redis_default_primary_pod_name")
    echo "register to sentinel:$sentinel_pod_fqdn with pod host: redis_primary_host=$redis_primary_host, redis_default_service_port=$redis_default_service_port"
    register_to_sentinel "$sentinel_pod_fqdn" "$master_name" "$redis_primary_host" "$redis_default_service_port"
  fi
}

register_to_sentinel_wrapper() {
  # check required environment variables, we use REDIS_COMPONENT_NAME as the master_name registered to sentinel
  if is_empty "$REDIS_COMPONENT_NAME" || is_empty "$REDIS_POD_NAME_LIST"; then
    echo "Error: Required environment variable REDIS_COMPONENT_NAME and REDIS_POD_NAME_LIST is not set." >&2
    return 1
  fi

  # parse redis sentinel pod fqdn list from $SENTINEL_POD_FQDN_LIST env
  # shellcheck disable=SC2153
  if is_empty "$SENTINEL_POD_FQDN_LIST"; then
    echo "Error: Required environment variable SENTINEL_POD_FQDN_LIST is not set." >&2
    return 1
  fi

  # get minimum lexicographical order pod name as default primary node (the same logic as redis initialize primary node selection)
  redis_default_primary_pod_name=$(min_lexicographical_order_pod "$REDIS_POD_NAME_LIST")
  redis_default_primary_pod_fqdn=$(get_target_pod_fqdn_from_pod_fqdn_vars "$REDIS_POD_FQDN_LIST" "$redis_default_primary_pod_name")
  parse_redis_primary_announce_addr "$redis_default_primary_pod_name"
  if is_empty "$CUSTOM_SENTINEL_MASTER_NAME"; then
    master_name=$REDIS_COMPONENT_NAME
  else
    master_name="$CUSTOM_SENTINEL_MASTER_NAME"
  fi
  sentinel_pod_fqdn_list=($(split "$SENTINEL_POD_FQDN_LIST" ","))
  # The env first, before any sentinel is asked: a bad value fails even when
  # the established settings would have taken its place.
  if ! validate_sentinel_settings; then
    echo "Error: invalid sentinel settings, not registering $master_name." >&2
    return 1
  fi
  load_established_sentinel_settings || return 1
  if ! is_empty "$REBUILD_SENTINEL_POD_NAME"; then
    register_to_rebuilt_sentinel
    return $?
  fi
  for sentinel_pod_fqdn in "${sentinel_pod_fqdn_list[@]}"; do
    if [ "$IS_REDIS5" == "true" ]; then
       register_to_sentinel_for_redis5 "${sentinel_pod_fqdn}"
    else
       register_to_sentinel_for_redis "${sentinel_pod_fqdn}"
    fi
  done
}

# usage: query_sentinel_master_addr <sentinel_host> <master_name>
# Prints `<host> <port>` of the master the sentinel monitors under that name, and
# nothing when it does not monitor it. Fails, with the reason on stderr, when the
# sentinel cannot be asked: redis-cli exits non-zero when it cannot connect, but
# exits 0 for an error reply such as NOAUTH, so the reply is checked as well.
query_sentinel_master_addr() {
  local sentinel_host=$1
  local master_name=$2
  local sentinel_port=${SENTINEL_SERVICE_PORT:-26379}
  local output status
  # REDIS_CLI_TLS_CMD holds several flags, so it is split on purpose.
  # shellcheck disable=SC2086
  if is_empty "$SENTINEL_PASSWORD"; then
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" SENTINEL get-master-addr-by-name "$master_name" 2>&1)
  else
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" -a "$SENTINEL_PASSWORD" --no-auth-warning SENTINEL get-master-addr-by-name "$master_name" 2>&1)
  fi
  status=$?
  if [ $status -ne 0 ]; then
    echo "sentinel $sentinel_host cannot be reached: $output" >&2
    return 1
  fi
  # a master the sentinel does not monitor is a nil reply, printed as an empty line.
  if is_empty "$output" || equals "$output" "(nil)"; then
    return 0
  fi
  local host port
  host=$(echo "$output" | sed -n 1p)
  port=$(echo "$output" | sed -n 2p)
  if is_empty "$host" || [[ ! "$port" =~ ^[0-9]+$ ]] || [ "$(echo "$output" | wc -l)" -ne 2 ]; then
    echo "sentinel $sentinel_host answered with an error: $output" >&2
    return 1
  fi
  echo "$host $port"
}

# usage: query_sentinel_master_settings <sentinel_host> <master_name>
# Prints `<field> <value>` for each of sentinel_setting_fields the sentinel has
# for the master, and nothing when it does not monitor it. Fails, with the
# reason on stderr, when the sentinel cannot be asked: redis-cli exits 0 for an
# error reply such as NOAUTH, so the reply is checked as well.
query_sentinel_master_settings() {
  local sentinel_host=$1
  local master_name=$2
  local sentinel_port=${SENTINEL_SERVICE_PORT:-26379}
  local output="" status=0 field value xtrace_was_on=false
  # The password is an argument, so it is not traced. The caller may already
  # have tracing off, so it is restored, not forced on.
  case $- in *x*) xtrace_was_on=true ;; esac
  set +x
  # REDIS_CLI_TLS_CMD holds several flags, so it is split on purpose.
  # shellcheck disable=SC2086
  if is_empty "$SENTINEL_PASSWORD"; then
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" SENTINEL master "$master_name" 2>&1) || status=$?
  else
    output=$(redis-cli $REDIS_CLI_TLS_CMD -h "$sentinel_host" -p "$sentinel_port" -a "$SENTINEL_PASSWORD" --no-auth-warning SENTINEL master "$master_name" 2>&1) || status=$?
  fi
  if [ "$xtrace_was_on" = true ]; then set -x; fi
  output=${output//$'\r'/}
  if [ $status -ne 0 ]; then
    echo "sentinel $sentinel_host cannot be reached: $output" >&2
    return 1
  fi
  if [[ "$output" == *"No such master"* ]]; then
    return 0
  fi
  if [[ "$output" != *$'\n'* ]]; then
    echo "sentinel $sentinel_host answered with an error: $output" >&2
    return 1
  fi
  for field in "${sentinel_setting_fields[@]}"; do
    value=$(echo "$output" | sed -n "/^${field}\$/{n;p;q;}")
    if is_valid_sentinel_setting "$value"; then
      echo "$field $value"
    fi
  done
}

# usage: load_established_sentinel_settings
# Only when KEEP_ESTABLISHED_SENTINEL_SETTINGS is true, that is when the ops
# registers a database that already runs: sets the established_* settings to
# the ones most sentinels that monitor the master report, so that
# re-registering keeps the settings the database has, which may differ from the
# env (set at creation) and the defaults (which change between addon versions).
# Not the first sentinel's: a run cut short between SENTINEL monitor and the
# SENTINEL set commands leaves one sentinel with Redis's own defaults, and a
# retry must not copy those to the others. The rebuilt sentinel
# (REBUILD_SENTINEL_POD_NAME) is never asked: it has lost its settings.
# Fails when sentinels disagree with no majority, or when none reported settings
# and some could not be asked: they may well have them, and registering the
# configured ones instead would overwrite the settings the database runs with.
load_established_sentinel_settings() {
  local sentinel_pod_fqdn settings reports="" counts top total field value unanswered=0
  if [ "$KEEP_ESTABLISHED_SENTINEL_SETTINGS" != "true" ]; then
    return 0
  fi
  for sentinel_pod_fqdn in "${sentinel_pod_fqdn_list[@]}"; do
    if ! is_empty "$REBUILD_SENTINEL_POD_NAME" && [[ "$sentinel_pod_fqdn" == "$REBUILD_SENTINEL_POD_NAME."* ]]; then
      continue
    fi
    if ! settings=$(query_sentinel_master_settings "$sentinel_pod_fqdn" "$master_name"); then
      unanswered=$((unanswered + 1))
      continue
    fi
    if is_empty "$settings"; then
      continue
    fi
    # one line per sentinel, `field=value` pairs in the order of sentinel_setting_fields
    reports+="$(echo "$settings" | tr ' ' '=' | paste -sd, -)"$'\n'
  done
  if is_empty "$reports"; then
    if [ "$unanswered" -gt 0 ]; then
      echo "Error: no reachable sentinel reported settings for $master_name and $unanswered could not be asked; not registering, so that the settings it runs with are not overwritten. Retry once the sentinels are reachable." >&2
      return 1
    fi
    echo "no established sentinel reported settings for $master_name, using the configured ones."
    return 0
  fi
  # "<count> <settings>" lines, the most reported first
  counts=$(printf '%s' "$reports" | sort | uniq -c | sort -rn)
  top=$(echo "$counts" | sed -n 1p | awk '{print $1}')
  total=$(echo "$counts" | awk '{n += $1} END {print n + 0}')
  # more than half of the reports, not just the most: with 4 sentinels a 2-1-1
  # split has no majority
  if [ $((top * 2)) -le "$total" ]; then
    echo "Error: the sentinels disagree on the settings for $master_name, with no majority: $(echo "$counts" | awk '{print $2 " (" $1 ")"}' | paste -sd' ' -); not registering. Set them with SENTINEL SET on every sentinel, then retry." >&2
    return 1
  fi
  settings=$(echo "$counts" | sed -n 1p | awk '{print $2}')
  while IFS='=' read -r field value; do
    printf -v "established_${field//-/_}" '%s' "$value"
  done <<< "$(echo "$settings" | tr ',' '\n')"
  echo "keeping the settings $top sentinel(s) have for $master_name: $settings"
}

# The master as the established sentinels see it now. After a failover this is no
# longer the lexicographically smallest pod that postProvision registers, and a
# rebuilt sentinel pointed at a replica would never agree with its peers.
# Returns 1 when every peer answered and none monitors the master, and 2 when no
# peer reported it but some could not be asked, in which case nothing is known.
current_master_addr_from_peers() {
  local rebuilt_sentinel_pod_fqdn=$1
  local peer addr unanswered=0
  for peer in "${sentinel_pod_fqdn_list[@]}"; do
    if equals "$peer" "$rebuilt_sentinel_pod_fqdn"; then
      continue
    fi
    if ! addr=$(query_sentinel_master_addr "$peer" "$master_name"); then
      unanswered=$((unanswered + 1))
      continue
    fi
    if ! is_empty "$addr"; then
      echo "$addr"
      return 0
    fi
  done
  if [ "$unanswered" -gt 0 ]; then
    return 2
  fi
  return 1
}

# Registers only the sentinel named by REBUILD_SENTINEL_POD_NAME. A rebuilt
# sentinel keeps its pod name but gets a fresh /data volume, so it comes back
# monitoring nothing, and memberJoin does not fire for it.
register_to_rebuilt_sentinel() {
  local sentinel_pod_fqdn rebuilt_sentinel_pod_fqdn=""
  for sentinel_pod_fqdn in "${sentinel_pod_fqdn_list[@]}"; do
    if [[ "$sentinel_pod_fqdn" == "$REBUILD_SENTINEL_POD_NAME."* ]]; then
      rebuilt_sentinel_pod_fqdn="$sentinel_pod_fqdn"
      break
    fi
  done
  if is_empty "$rebuilt_sentinel_pod_fqdn"; then
    echo "Error: sentinel pod $REBUILD_SENTINEL_POD_NAME is not in SENTINEL_POD_FQDN_LIST: $SENTINEL_POD_FQDN_LIST" >&2
    return 1
  fi

  local master_addr status=0
  master_addr=$(current_master_addr_from_peers "$rebuilt_sentinel_pod_fqdn") || status=$?
  case $status in
    0)
      local master_host="${master_addr% *}"
      local master_port="${master_addr#* }"
      echo "register to rebuilt sentinel:$rebuilt_sentinel_pod_fqdn with the master its peers monitor: redis_primary_host=$master_host, redis_primary_port=$master_port"
      register_to_sentinel "$rebuilt_sentinel_pod_fqdn" "$master_name" "$master_host" "$master_port"
      return $?
      ;;
    2)
      # a peer that could not be asked may well monitor the master elsewhere, so
      # registering a guess could split the fleet.
      echo "Error: no reachable sentinel reported the master $master_name and some could not be asked, not registering $rebuilt_sentinel_pod_fqdn. Retry once the sentinels are reachable." >&2
      return 1
      ;;
  esac

  # Every peer answered that it monitors nothing. The ops runs on the current
  # primary, so register that pod rather than the lexicographically smallest one,
  # which is a replica after any failover.
  local current_pod_fqdn=""
  if ! is_empty "$CURRENT_POD_NAME"; then
    current_pod_fqdn=$(get_target_pod_fqdn_from_pod_fqdn_vars "$REDIS_POD_FQDN_LIST" "$CURRENT_POD_NAME") || true
  fi
  if ! is_empty "$current_pod_fqdn"; then
    redis_default_primary_pod_name="$CURRENT_POD_NAME"
    redis_default_primary_pod_fqdn="$current_pod_fqdn"
    redis_announce_host_value=""
    redis_announce_port_value=""
    parse_redis_primary_announce_addr "$CURRENT_POD_NAME"
  fi
  echo "no other sentinel monitors $master_name, registering the rebuilt sentinel with the primary $redis_default_primary_pod_name."
  if [ "$IS_REDIS5" == "true" ]; then
    register_to_sentinel_for_redis5 "$rebuilt_sentinel_pod_fqdn"
  else
    register_to_sentinel_for_redis "$rebuilt_sentinel_pod_fqdn"
  fi
}

# Notice: make sure post provision action execute in redis primary pod by kbagent
register_to_sentinel_if_needed() {
  # Registering would let the Sentinels promote a pod of a deployment that
  # follows a primary outside it, or point its pods back at a local primary.
  # This still succeeds: postProvision runs here on the pod that only holds the
  # primary role for KubeBlocks (see falkordb-role-probe.sh), and the component
  # is not Running until it has.
  if ! is_empty "$REPLICATION_MODE"; then
    echo "REPLICATION_MODE is $REPLICATION_MODE: this deployment follows a primary outside it, skip register to sentinel."
    return 0
  fi
  if ! is_empty "$SENTINEL_COMPONENT_NAME"; then
    echo "redis sentinel component found, register to redis sentinel."
    if ! register_to_sentinel_wrapper; then
      echo "Failed to register to sentinel." >&2
      exit 1
    fi
  else
    echo "redis sentinel component not found, skip register to sentinel."
    return 0
  fi
}

# This is magic for shellspec ut framework.
# Sometime, functions are defined in a single shell script.
# You will want to test it. but you do not want to run the script.
# When included from shellspec, __SOURCED__ variable defined and script
# end here. The script path is assigned to the __SOURCED__ variable.
${__SOURCED__:+false} : || return 0

# main
load_common_library
register_to_sentinel_if_needed

