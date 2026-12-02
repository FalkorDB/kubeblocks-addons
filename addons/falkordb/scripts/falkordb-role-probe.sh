#!/bin/bash
# The redis role probe asks sentinel which pod is the primary and compares the
# answer against this pod's fqdn. When ANNOUNCE_HOSTNAME_OVERRIDE is in use the
# primary is registered with sentinel under that hostname instead, so the
# comparison has to be made against the same name; otherwise the primary is
# reported as a secondary and the cluster ends up with no primary at all.

# With REPLICATION_MODE set (see falkordb-start.sh) every pod is a replica of a
# primary outside the deployment, so none is really primary. KubeBlocks still
# needs one: it runs postProvision only on a pod with the primary role, and
# reports the component Running only once postProvision ran. So the pod with
# the lowest ordinal takes the role. It takes no writes, like the others, and
# the lifecycle actions that run on it (registering to sentinel, switchover)
# do nothing in this mode.
external_replication_role() {
  local pod first_pod="" pod_names="${REDIS_POD_NAME_LIST:-}"
  for pod in ${pod_names//,/ }; do
    if [ -z "$first_pod" ] || [ "${pod##*-}" -lt "${first_pod##*-}" ]; then
      first_pod="$pod"
    fi
  done
  # Without the list, the first pod of a component is ordinal 0.
  first_pod="${first_pod:-${CURRENT_POD_NAME%-*}-0}"
  if [ "${CURRENT_POD_NAME:-}" = "$first_pod" ]; then
    printf '%s' primary
  else
    printf '%s' secondary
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
