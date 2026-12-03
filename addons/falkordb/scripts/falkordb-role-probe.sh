#!/bin/bash
# The redis role probe asks sentinel which pod is the primary and compares the
# answer against this pod's fqdn. When ANNOUNCE_HOSTNAME_OVERRIDE is in use the
# primary is registered with sentinel under that hostname instead, so the
# comparison has to be made against the same name; otherwise the primary is
# reported as a secondary and the cluster ends up with no primary at all.

# With REPLICATION_MODE set (see falkordb-start.sh) every pod is a replica of a
# primary outside the deployment, so none is really primary. KubeBlocks still
# needs one: it runs postProvision only on a pod with the primary role, reports
# the component Running only once postProvision ran, and sends the primary
# Service's traffic to it. So the pod with the lowest ordinal that answers takes
# the role: ordinal 0 normally, the next one while ordinal 0 is down. It takes
# no writes, like the others, unless an operator promotes it by hand, and the
# lifecycle actions that run on it (registering to sentinel, switchover) do
# nothing in this mode.

# Seconds each PING to a lower pod may take. The pings run at once, so the
# probe as a whole stays inside its 3 second timeout.
ROLE_PROBE_PING_TIMEOUT="${ROLE_PROBE_PING_TIMEOUT:-2}"

# Succeeds when the FalkorDB at $1 answers at all. A reply that is an error,
# such as LOADING while it loads its data, still means the pod is up.
pod_answers() {
  local host="$1" output status=0
  if [ -n "${REDIS_DEFAULT_PASSWORD:-}" ]; then
    # shellcheck disable=SC2086 # REDIS_CLI_TLS_CMD holds several flags
    output=$(REDISCLI_AUTH="$REDIS_DEFAULT_PASSWORD" timeout "$ROLE_PROBE_PING_TIMEOUT" \
      redis-cli ${REDIS_CLI_TLS_CMD:-} -h "$host" -p "${SERVICE_PORT:-6379}" PING 2>&1) || status=$?
  else
    # shellcheck disable=SC2086
    output=$(unset REDISCLI_AUTH; timeout "$ROLE_PROBE_PING_TIMEOUT" \
      redis-cli ${REDIS_CLI_TLS_CMD:-} -h "$host" -p "${SERVICE_PORT:-6379}" PING 2>&1) || status=$?
  fi
  # timeout exits 124; redis-cli says "Could not connect" when nothing listens
  # or the name doesn't resolve.
  [ "$status" -ne 124 ] && [ -n "$output" ] && [[ "$output" != *"Could not connect"* ]]
}

external_replication_role() {
  local current="${CURRENT_POD_NAME:-}" fqdn pod ordinal
  local current_ordinal="${current##*-}"
  if [ -z "${REDIS_POD_FQDN_LIST:-}" ]; then
    # Without the list, there is no pod to ask: ordinal 0 takes the role.
    [ "$current_ordinal" = "0" ] && printf '%s' primary || printf '%s' secondary
    return
  fi

  local pids=() pid role=primary
  for fqdn in ${REDIS_POD_FQDN_LIST//,/ }; do
    pod="${fqdn%%.*}"
    ordinal="${pod##*-}"
    if [ "$pod" != "$current" ] && [ "$ordinal" -lt "$current_ordinal" ]; then
      pod_answers "$fqdn" &
      pids+=("$!")
    fi
  done
  # Wait for every ping, so none outlives the probe.
  for pid in "${pids[@]}"; do
    if wait "$pid"; then
      role=secondary
    fi
  done
  printf '%s' "$role"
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

  exec /tools/dbctl redis getrole
}

# When included from shellspec, __SOURCED__ is defined and the script ends here.
${__SOURCED__:+false} : || return 0

set -euo pipefail
probe_role
