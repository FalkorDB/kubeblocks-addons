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

# Prints master when the FalkorDB at $1 runs as master, up when it answers
# anything else, an error such as LOADING included, and down when it doesn't
# answer.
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
  # timeout exits 124; redis-cli says "Could not connect" when nothing listens
  # or the name doesn't resolve.
  if [ "$status" -eq 124 ] || [ -z "$output" ] || [[ "$output" == *"Could not connect"* ]]; then
    printf '%s' down
  elif [ "${output%%$'\n'*}" = master ]; then
    printf '%s' master
  else
    printf '%s' up
  fi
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

  local self_master=false peer_master=false lower_up=false
  while read -r pod ordinal state; do
    [ -n "$pod" ] || continue
    if [ "$pod" = "$current" ]; then
      [ "$state" = master ] && self_master=true
    elif [ "$state" = master ]; then
      peer_master=true
    elif [ "$state" = up ] && [ "$ordinal" -lt "$current_ordinal" ]; then
      lower_up=true
    fi
  done <<< "$states"

  if $self_master; then
    printf '%s' primary
  elif $peer_master || $lower_up; then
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

  exec /tools/dbctl redis getrole
}

# When included from shellspec, __SOURCED__ is defined and the script ends here.
${__SOURCED__:+false} : || return 0

set -euo pipefail
probe_role
