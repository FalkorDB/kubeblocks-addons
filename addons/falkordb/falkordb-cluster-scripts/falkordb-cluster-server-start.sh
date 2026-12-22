#!/bin/bash

# shellcheck disable=SC2153
# shellcheck disable=SC2207
# shellcheck disable=SC2034
# shellcheck disable=SC1090

# This is magic for shellspec ut framework. "test" is a `test [expression]` well known as a shell command.
# Normally test without [expression] returns false. It means that __() { :; }
# function is defined if this script runs directly.
#
# shellspec overrides the test command and returns true *once*. It means that
# __() function defined internally by shellspec is called.
#
# In other words. If not in test mode, __ is just a comment. If test mode, __
# is a interception point.
# you should set ut_mode="true" when you want to run the script in shellspec file.
ut_mode="false"
test || __() {
  # when running in non-unit test mode, set the options "set -ex".
  set -ex;
}

service_port=${SERVICE_PORT:-6379}
cluster_bus_port=16379
redis_template_conf="/etc/conf/redis.conf"
redis_real_conf="/etc/redis/redis.conf"
redis_extra_conf="/etc/conf/extra/redis.conf"
redis_acl_file="/data/users.acl"
redis_acl_file_bak="/data/users.acl.bak"
retry_times=3
check_ready_times=30
retry_delay_second=2
# The server binary the image names. FalkorDB 6 images set FALKORDB_SERVER=valkey
# and ship valkey-server (with redis-server as a link to it); earlier images run
# redis-server.
falkordb_server_binary() {
  if [ "${FALKORDB_SERVER:-}" = "valkey" ] && command -v valkey-server >/dev/null 2>&1; then
    echo "valkey-server"
  else
    echo "redis-server"
  fi
}
# A server started under a name keeps it as its process name, which is how
# redis_server_pids finds it.
redis_server_process_name="$(falkordb_server_binary)"
redis_server_launcher_pid=""
pending_server_signal=""
proc_root="/proc"
# how often the start script checks whether the node may be promoted yet
failover_guard_poll_second=5
# how long the start script waits for known peers to come up after a full restart
rejoin_peer_max_attempts=12
rejoin_peer_retry_delay_second=5

# variables for scale out replica
current_comp_primary_node=()
current_comp_primary_fail_node=()
current_comp_other_nodes=()
other_comp_primary_nodes=()
other_comp_primary_fail_nodes=()
other_comp_other_nodes=()


init_environment(){
  if [[ -z "${CURRENT_SHARD_ADVERTISED_PORT}" ]]; then
    CURRENT_SHARD_ADVERTISED_PORT="${CURRENT_SHARD_LB_ADVERTISED_PORT}"
  fi
  if [[ -z "${CURRENT_SHARD_ADVERTISED_BUS_PORT}" ]]; then
    CURRENT_SHARD_ADVERTISED_BUS_PORT="${CURRENT_SHARD_LB_ADVERTISED_BUS_PORT}"
  fi
}

extract_lb_host_by_svc_name() {
  local svc_name="$1"
  for lb_composed_name in $(echo "$CURRENT_SHARD_LB_ADVERTISED_HOST" | tr ',' '\n' ); do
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

load_redis_cluster_common_utils() {
  # the common.sh and falkordb-cluster-common.sh scripts are defined in the falkordb-cluster-scripts-template configmap
  # and are mounted to the same path which defined in the cmpd.spec.scripts
  kblib_common_library_file="/scripts/common.sh"
  redis_cluster_common_library_file="/scripts/falkordb-cluster-common.sh"
  source "${kblib_common_library_file}"
  source "${redis_cluster_common_library_file}"
}

check_and_meet_node() {
  local source_endpoint="$1"
  local source_port="$2"
  local target_endpoint="$3"
  local target_port="$4"
  local target_bus_port="$5"

  # Check for invalid port numbers and exit immediately if found
  if [ "$target_port" -eq 0 ] || [ "$target_bus_port" -eq 0 ]; then
    echo "Error: target_port ($target_port) or target_bus_port ($target_bus_port) is 0. Exiting..."
    shutdown_redis_server "$service_port"
    exit 1
  fi

  while true; do
    # Get current announce IP from the target node
    current_announce_ip=$(get_cluster_announce_ip "$target_endpoint" "$target_port")
    echo "target: $target_endpoint:$target_port, current_announce_ip: $current_announce_ip"

    # If current_announce_ip is empty, retry
    if is_empty "$current_announce_ip"; then
      echo "Error: current_announce_ip is empty"
      sleep_when_ut_mode_false 3
      continue
    fi

    # send cluster meet command to the primary node
    if send_cluster_meet_with_retry "$source_endpoint" "$source_port" "$current_announce_ip" "$target_port" "$target_bus_port"; then
      echo "Meet the node $target_endpoint successfully with new announce ip $current_announce_ip..."
      break
    else
      echo "Failed to meet the node $target_endpoint" >&2
      shutdown_redis_server "$service_port"
      exit 1
    fi
  done
}

check_and_meet_other_primary_nodes() {
  local current_primary_endpoint="$1"
  local current_primary_port="$2"
  local meet_other_comp_primary_nodes=("${other_comp_primary_nodes[@]}" "${other_comp_primary_fail_nodes[@]}")
  if [ ${#meet_other_comp_primary_nodes[@]} -eq 0 ]; then
    echo "meet_other_comp_primary_nodes is empty, skip check_and_meet_other_primary_nodes"
    return
  fi

  # node_info value format: cluster_announce_ip#pod_fqdn#endpoint:port@bus_port
  for node_info in "${meet_other_comp_primary_nodes[@]}"; do
    node_endpoint_with_port=$(echo "$node_info" | awk -F '@' '{print $1}' | awk -F '#' '{print $3}')
    node_endpoint=$(echo "$node_endpoint_with_port" | awk -F ':' '{print $1}')
    node_port=$(echo "$node_endpoint_with_port" | awk -F ':' '{print $2}')
    node_bus_port=$(echo "$node_info" | awk -F '@' '{print $2}')

    check_and_meet_node "$current_primary_endpoint" "$current_primary_port" "$node_endpoint" "$node_port" "$node_bus_port"
    sleep_when_ut_mode_false 3
  done
}

check_and_meet_current_primary_node() {
  local primary_node_endpoint="$1"
  local primary_node_port="$2"
  local primary_bus_port="$3"

  check_and_meet_node "127.0.0.1" "$service_port" "$primary_node_endpoint" "$primary_node_port" "$primary_bus_port"
}

# get the current component nodes for scale out replica
get_current_comp_nodes_for_scale_out_replica() {
  local cluster_node="$1"
  local cluster_node_port="$2"
  cluster_nodes_info=$(get_cluster_nodes_info "$cluster_node" "$cluster_node_port")
  status=$?
  if [ $status -ne 0 ]; then
    echo "Failed to get cluster nodes info in get_current_comp_nodes_for_scale_out_replica: $cluster_nodes_info" >&2
    return 1
  fi

  # if the cluster_nodes_info contains only one line, it means that the cluster not be initialized
  shard_count=$(echo "${ALL_SHARDS_COMPONENT_SHORT_NAMES}" | tr ',' '\n' | wc -l)
  if [ "$(echo "$cluster_nodes_info" | wc -l)" -lt ${shard_count} ]; then
    echo "Cluster nodes info contains less than ${shard_count} nodes, returning..."
    return
  fi

  # determine network mode
  local network_mode="default"
  if ! is_empty "$CURRENT_SHARD_ADVERTISED_PORT"; then
    network_mode="advertised_svc"
  elif ! is_empty "$REDIS_CLUSTER_ALL_SHARDS_HOST_NETWORK_PORT"; then
    network_mode="host_network"
  fi

  parse_node_line_info() {
    # the output of line is like:
    # 1. using the pod fqdn as the nodeAddr
    # 4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287
    # 2. using the nodeport or lb ip as the nodeAddr
    # 4958e6dca033cd1b321922508553fab869a29d 172.10.0.1:31000@31888,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local master master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287
    # 3. using the host network ip as the nodeAddr
    # 4958e6dca033cd1b321922508553fab869a29d 172.10.0.1:1050@1051,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287
    local line="$1"

    local node_ip_port_fields
    # 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc
    node_ip_port_fields=$(echo "$line" | awk '{print $2}')

    local node_announce_ip_port
    # ip:port without bus port
    node_announce_ip_port=$(echo "$node_ip_port_fields" | awk -F '@' '{print $1}')

    local node_announce_ip
    node_announce_ip=$(echo "$node_announce_ip_port" | cut -d':' -f1)

    local node_port
    node_port=$(echo "$node_announce_ip_port" | cut -d':' -f2)

    local node_bus_port
    node_bus_port=$(echo "$node_ip_port_fields" | awk -F '@' '{print $2}' | awk -F ',' '{print $1}')

    local node_fqdn
    # falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local
    node_fqdn=$(echo "$line" | awk '{print $2}' | awk -F ',' '{print $2}')

    local node_role
    node_role=$(echo "$line" | awk '{print $3}')

    local node_slot_fields
    # fields 9 and later are the slots a node serves, and the [slot->-id] and
    # [slot-<-id] markers of slots it is migrating or importing, which it does not own
    node_slot_fields=$(echo "$line" | awk '{n = 0; for (i = 9; i <= NF; i++) if ($i ~ /^[0-9]+(-[0-9]+)?$/) n++; print n}')

    local node_link_state
    # field 8 is the link state, connected or disconnected
    node_link_state=$(echo "$line" | awk '{print $8}')

    printf "%s %s %s %s %s %s %s" "$node_announce_ip" "$node_fqdn" "$node_port" "$node_bus_port" "$node_role" "$node_slot_fields" "$node_link_state"
  }

  build_node_entry() {
    local mode="$1"
    local announce_ip="$2"
    local fqdn="$3"
    local port="$4"
    local bus_port="$5"

    case "$mode" in
      "advertised_svc")
        # example format using nodeport: 172.10.0.1#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#172.10.0.1:31000@31888
        echo "$announce_ip#$fqdn#$announce_ip:$port@$bus_port"
        ;;
      "host_network")
        # example format using host network: 172.10.0.1#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#172.10.0.1:1050@1051
        echo "$announce_ip#$fqdn#$announce_ip:$port@$bus_port"
        ;;
      *)
        # example format using pod fqdn: 10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379
        echo "$announce_ip#$fqdn#$fqdn:$port@$bus_port"
        ;;
    esac
  }

  # categorize node into appropriate array
  categorize_node() {
    local node_entry="$1"
    local node_fqdn="$2"
    local node_role="$3"
    local node_slot_fields="$4"
    local node_link_state="$5"

    if contains "$node_fqdn" "$CURRENT_SHARD_COMPONENT_NAME"; then
      if contains "$node_role" "master"; then
        if contains "$node_role" "fail"; then
          current_comp_primary_fail_node+=("$node_entry")
        elif [ "${node_slot_fields:-0}" -gt 0 ] && ! contains "$node_role" "noaddr" &&
          [ "$node_link_state" = "connected" ]; then
          # the shard's primary is the live master that serves its slots. A secondary that
          # met the cluster but never became a replica is a master too, serving none,
          # and CLUSTER NODES lists nodes in no fixed order: taken first, it would see
          # itself as the primary and never rejoin as a replica.
          current_comp_primary_node=("$node_entry" "${current_comp_primary_node[@]}")
        else
          current_comp_primary_node+=("$node_entry")
        fi
      else
        current_comp_other_nodes+=("$node_entry")
      fi
    else
      if contains "$node_role" "master"; then
        if contains "$node_role" "fail"; then
          other_comp_primary_fail_nodes+=("$node_entry")
        else
          other_comp_primary_nodes+=("$node_entry")
        fi
      else
        other_comp_other_nodes+=("$node_entry")
      fi
    fi
  }

  # process each node
  while read -r line; do
    local node_info
    node_info=$(parse_node_line_info "$line")
    local node_announce_ip node_fqdn node_port node_bus_port node_role node_slot_fields node_link_state
    read -r node_announce_ip node_fqdn node_port node_bus_port node_role node_slot_fields node_link_state <<< "$node_info"

    # build node entry based on network mode
    local node_entry
    node_entry=$(build_node_entry "$network_mode" "$node_announce_ip" "$node_fqdn" "$node_port" "$node_bus_port")

    # categorize nodes
    categorize_node "$node_entry" "$node_fqdn" "$node_role" "$node_slot_fields" "$node_link_state"
  done <<< "$cluster_nodes_info"

  echo "current_comp_primary_node: ${current_comp_primary_node[*]}"
  echo "current_comp_primary_fail_node: ${current_comp_primary_fail_node[*]}"
  echo "current_comp_other_nodes: ${current_comp_other_nodes[*]}"
  echo "other_comp_primary_nodes: ${other_comp_primary_nodes[*]}"
  echo "other_comp_primary_fail_nodes: ${other_comp_primary_fail_nodes[*]}"
  echo "other_comp_other_nodes: ${other_comp_other_nodes[*]}"
}

# Note: During rebuild-instance, a new PVC is created without existing data and having the rebuild.flag file.
# Therefore, we must rejoin this instance to the cluster as a secondary node.
is_rebuild_instance() {
  # Early return if rebuild flag doesn't exist
  [[ ! -f /data/rebuild.flag ]] && return 1

  # Check if nodes.conf exists
  if [[ ! -f /data/nodes.conf ]]; then
    echo "Rebuild instance detected: nodes.conf missing"
    return 0
  fi

  # Check if nodes.conf contains only one node
  if [[ $(grep -c ":" /data/nodes.conf) -eq 1 ]]; then
    echo "Rebuild instance detected: single node configuration"
    return 0
  fi

  return 1
}

# usage: meet_known_peer_by_fqdn <pod_fqdn> <known_node_id>
# reach the peer through its stable pod fqdn, read the address it announces now from its own
# "myself" entry and send CLUSTER MEET from the local node to that address.
# returns 0 when met, 1 when the peer is not reachable yet, and 2 when the pod now runs a
# different node ID than the one the local node knows: it was recreated, and meeting it would
# pull an empty node into the cluster before its own start script rejoins it as a replica.
meet_known_peer_by_fqdn() {
  local pod_fqdn="$1"
  local known_node_id="$2"
  local pod_name="${pod_fqdn%%.*}"
  local pod_port
  pod_port=$(get_pod_service_port_by_network_mode "$pod_name")

  # an unreachable peer is the expected state while it boots, so keep the probe quiet
  local peer_nodes_info
  peer_nodes_info=$(get_cluster_nodes_info "$pod_fqdn" "$pod_port" 2>/dev/null)
  local peer_myself_line
  peer_myself_line=$(echo "$peer_nodes_info" | awk '$3 ~ /myself/ {print; exit}')
  local peer_node_id
  peer_node_id=$(echo "$peer_myself_line" | awk '{print $1}')
  # myself line address field: ip:port@bus_port[,hostname]
  local peer_addr
  peer_addr=$(echo "$peer_myself_line" | awk '{print $2}' | awk -F ',' '{print $1}')
  local peer_ip="${peer_addr%%:*}"
  local peer_port="${peer_addr#*:}"
  peer_port="${peer_port%%@*}"
  local peer_bus_port="${peer_addr##*@}"
  if is_empty "$peer_node_id" || is_empty "$peer_addr" || is_empty "$peer_ip" || is_empty "$peer_port" || is_empty "$peer_bus_port"; then
    echo "peer $pod_fqdn is not reachable yet"
    return 1
  fi

  if [ "$peer_node_id" != "$known_node_id" ]; then
    echo "peer $pod_fqdn runs node $peer_node_id instead of the known $known_node_id, leave it to rejoin by itself"
    return 2
  fi

  if send_cluster_meet "127.0.0.1" "$service_port" "$peer_ip" "$peer_port" "$peer_bus_port" 2>/dev/null; then
    echo "met known peer $pod_fqdn at $peer_ip:$peer_port@$peer_bus_port"
    return 0
  fi
  return 1
}

# After a full stop (Stop/Start, a node or Kubernetes restart, a parallel update) every pod
# boots at the same time with a nodes.conf that still records its peers' previous pod IPs,
# and the cluster bus only ever dials those IPs. No peer is up yet to report the topology,
# so without this nobody re-meets anybody and the cluster stays at cluster_state:fail.
# Reach every peer this node already knows by its stable fqdn and meet it at the address it
# announces now: the handshake matches the node ID and replaces the stale address. Only the
# exact nodes in the local nodes.conf are met (same hostname and node ID), so an unjoined or
# recreated pod is never pulled into the cluster here.
# The wait is short on purpose: a peer that boots later runs this same step and meets this
# node then, so waiting longer only delays the rest of the start script.
rejoin_known_peers_by_fqdn() {
  local local_nodes_info
  local_nodes_info=$(get_cluster_nodes_info "127.0.0.1" "$service_port")
  # "hostname node_id" of every peer the local nodes.conf knows
  # (field 2 is ip:port@bus_port,hostname)
  local known_peers
  known_peers=$(echo "$local_nodes_info" | awk '$3 !~ /myself/ {n = split($2, addr, ","); if (n > 1) print addr[2], $1}')
  if is_empty "$known_peers"; then
    echo "local node does not know any peer, skip rejoin known peers"
    return 0
  fi

  local all_pod_fqdns
  all_pod_fqdns=$(get_all_shards_pod_fqdns)
  if is_empty "$all_pod_fqdns"; then
    all_pod_fqdns="$CURRENT_SHARD_POD_FQDN_LIST"
  fi

  # entries are "pod_fqdn known_node_id"
  local pending_peers=()
  local pod_fqdn pod_hostname known_node_id
  for pod_fqdn in $(echo "$all_pod_fqdns" | tr ',' '\n'); do
    if [ "${pod_fqdn%%.*}" == "$CURRENT_POD_NAME" ]; then
      continue
    fi
    pod_hostname=$(get_target_pod_cluster_announce_hostname "$pod_fqdn" "${pod_fqdn%%.*}")
    known_node_id=$(echo "$known_peers" | awk -v host="$pod_hostname" '$1 == host {print $2; exit}')
    if ! is_empty "$known_node_id"; then
      pending_peers+=("$pod_fqdn $known_node_id")
    fi
  done
  if [ ${#pending_peers[@]} -eq 0 ]; then
    echo "no known peer found in the pod fqdn list, skip rejoin known peers"
    return 0
  fi

  local attempt=1
  local still_pending peer meet_status
  while true; do
    still_pending=()
    for peer in "${pending_peers[@]}"; do
      read -r pod_fqdn known_node_id <<< "$peer"
      meet_known_peer_by_fqdn "$pod_fqdn" "$known_node_id" && meet_status=0 || meet_status=$?
      if [ "$meet_status" -eq 1 ]; then
        still_pending+=("$peer")
      fi
    done
    pending_peers=("${still_pending[@]}")
    if [ ${#pending_peers[@]} -eq 0 ]; then
      echo "all reachable known peers have been met"
      return 0
    fi
    if [ "$attempt" -ge "$rejoin_peer_max_attempts" ]; then
      # each of these meets this node from its own start script once it is up
      echo "stopped waiting for known peers: ${pending_peers[*]}"
      return 0
    fi
    attempt=$((attempt + 1))
    sleep_when_ut_mode_false "$rejoin_peer_retry_delay_second"
  done
}

# run a command against the local server; prints the reply and fails on any error reply
# (-e makes redis-cli exit non-zero on one; the ERR match covers a redis-cli without -e)
run_local_redis_command() {
  run_redis_command 127.0.0.1 "$service_port" "$@"
}

# usage: run_redis_command <host> <port> <command...>
run_redis_command() {
  local host="$1" port="$2"
  shift 2
  local output
  local status
  unset_xtrace_when_ut_mode_false
  if is_empty "$REDIS_DEFAULT_PASSWORD"; then
    output=$(redis-cli -e $REDIS_CLI_TLS_CMD -h "$host" -p "$port" "$@")
  else
    output=$(redis-cli -e $REDIS_CLI_TLS_CMD -h "$host" -p "$port" -a "$REDIS_DEFAULT_PASSWORD" "$@")
  fi
  status=$?
  set_xtrace_when_ut_mode_false
  echo "$output"
  if [ $status -ne 0 ] || [[ "$output" == ERR* ]]; then
    return 1
  fi
  return 0
}

# usage: local_node_role_is_settled <primary_node_id>
# returns 0 when the local node, by its own view, needs nothing from this script: it is a
# replica of the given primary, a replica of another live primary of its own shard (the
# given primary comes from another pod's view, which can lag behind a failover), or a
# master that serves slots. Returns 1 when it has to be repaired: a master that serves no
# slots (it met the cluster but never became a replica), or a replica of a primary that is
# failed, serves nothing or belongs to another shard. Returns 2 when its own view or the
# primary's node ID can not be read.
local_node_role_is_settled() {
  local primary_node_id="$1"
  local local_nodes_info
  local myself_line
  if is_empty "$primary_node_id"; then
    return 2
  fi
  local_nodes_info=$(get_cluster_nodes_info "127.0.0.1" "$service_port") || return 2
  myself_line=$(echo "$local_nodes_info" | awk '$3 ~ /myself/ {print; exit}')
  if is_empty "$myself_line"; then
    return 2
  fi
  # field 4 is the primary a replica follows; fields 9 and later are the slots a node serves
  if echo "$myself_line" | awk -v id="$primary_node_id" '
    ($3 ~ /slave/ && $4 == id) || ($3 ~ /master/ && NF > 8) {settled = 1}
    END {exit !settled}'; then
    return 0
  fi
  local followed_id
  followed_id=$(echo "$myself_line" | awk '$3 ~ /slave/ {print $4}')
  if is_empty "$followed_id"; then
    return 1
  fi
  # pods are named <shard>-<ordinal> and announce their pod name in the hostname
  echo "$local_nodes_info" | awk -v id="$followed_id" -v shard=",${CURRENT_POD_NAME%-*}-" '
    $1 == id && $3 ~ /master/ && $3 !~ /fail|noaddr|handshake/ && $8 == "connected" &&
      NF > 8 && index($2, shard) > 0 {settled = 1}
    END {exit !settled}'
}

# returns 0 when the local node is a replica by its own view of the cluster, 1 when it is
# not or its view can not be read
local_node_is_replica() {
  local local_nodes_info
  local_nodes_info=$(get_cluster_nodes_info "127.0.0.1" "$service_port" 2>/dev/null) || return 1
  echo "$local_nodes_info" | awk '$3 ~ /myself/ && $3 ~ /slave/ {found = 1} END {exit !found}'
}

# usage: repair_partially_joined_secondary <primary_node_id>
# A secondary that met the cluster but did not finish joining (an add-node attempt that
# stopped half way, or a cluster it knew before) is "not empty" to every later add-node.
# Its cluster state is on the data volume, so restarting the container only repeats the
# failure. Repair it from its own view of the cluster before add-node:
#   - it already replicates the primary: nothing to do
#   - it knows the primary: CLUSTER REPLICATE it directly
#   - it knows some other cluster: CLUSTER RESET SOFT, so add-node sees an empty node
# A node that owns slots, or a master that holds keys, is never reset.
# returns 0 when the node replicates the primary, 2 when add-node should run, 1 when the
# node can not be repaired without discarding its slots or keys
repair_partially_joined_secondary() {
  local primary_node_id="$1"
  local local_nodes_info
  local myself_line
  local myself_flags
  local myself_master_id
  local myself_slot_fields
  local output

  if ! local_nodes_info=$(get_cluster_nodes_info "127.0.0.1" "$service_port"); then
    echo "Failed to read the local cluster nodes, let add-node decide" >&2
    return 2
  fi
  if [ "$(echo "$local_nodes_info" | grep -c .)" -le 1 ]; then
    return 2
  fi
  echo "the local node already knows other nodes before joining the primary $primary_node_id:"
  echo "$local_nodes_info"

  myself_line=$(echo "$local_nodes_info" | awk '$3 ~ /myself/ {print; exit}')
  myself_flags=$(echo "$myself_line" | awk '{print $3}')
  myself_master_id=$(echo "$myself_line" | awk '{print $4}')
  # fields 9 and later are the slots the node serves
  myself_slot_fields=$(echo "$myself_line" | awk '{print NF - 8}')
  if contains "$myself_flags" "slave" && equals "$myself_master_id" "$primary_node_id"; then
    echo "the local node already replicates the primary $primary_node_id"
    return 0
  fi
  if [ "${myself_slot_fields:-0}" -gt 0 ]; then
    echo "the local node owns slots, refusing to reset it: $myself_line" >&2
    return 1
  fi

  if echo "$local_nodes_info" | awk -v id="$primary_node_id" '$1 == id {found = 1} END {exit !found}'; then
    # redis refuses this for a master that holds keys, so no data is dropped here
    if output=$(run_local_redis_command cluster replicate "$primary_node_id"); then
      echo "the local node knows the primary $primary_node_id, replicated it directly"
      return 0
    fi
    echo "CLUSTER REPLICATE $primary_node_id failed: $output" >&2
  fi

  # a replica's keys are a copy that the full sync from the new primary replaces anyway;
  # a master's keys may be the only copy
  if ! contains "$myself_flags" "slave"; then
    output=$(run_local_redis_command dbsize)
    if [ $? -ne 0 ] || ! equals "$output" "0"; then
      echo "the local node is a master holding keys (dbsize: $output), refusing to reset it" >&2
      return 1
    fi
  fi
  if ! output=$(run_local_redis_command cluster reset soft); then
    echo "CLUSTER RESET SOFT failed: $output" >&2
    return 1
  fi
  echo "reset the stale cluster state of the local node, add it to the primary again"
  return 2
}

remove_rebuild_instance_flag() {
  if [ -f /data/rebuild.flag ]; then
    rm -f /data/rebuild.flag
    echo "remove rebuild.flag file succeeded!"
  fi
}

# scale out replica of redis cluster shard if needed
scale_redis_cluster_replica() {
  # Waiting for redis-server to start
  check_current_ready_ip="127.0.0.1"
  if [ -n "$redis_announce_host_value" ]; then
    check_current_ready_ip=$redis_announce_host_value
  fi
  if check_redis_server_ready_with_retry "127.0.0.1" "$service_port"; then
    echo "FalkorDB server is ready, continue to scale out replica..."
  else
    echo "FalkorDB server is not ready, exit scale out replica..." >&2
    exit 1
  fi

  if [ -f /data/nodes.conf ]; then
    echo "the nodes.conf file after redis server start:"
    cat /data/nodes.conf
  else
    echo "the nodes.conf file after redis server start is not exist"
  fi

  # a restarted member re-meets its peers at their current addresses first, so the topology
  # lookup below works even when every pod of the cluster restarted at once
  rejoin_known_peers_by_fqdn

  current_shard_pod_count=$(echo "${CURRENT_SHARD_POD_NAME_LIST}" | tr ',' '\n' | wc -l)
  for target_node_name in $(echo "${CURRENT_SHARD_POD_NAME_LIST}" | tr ',' '\n'); do
     if [ "${CURRENT_POD_NAME}" == "${target_node_name}" ]; then
       # prefer the cluster view of the other pods: after a pod recreation the local node
       # may only know itself (isolated empty master), which would hide the real topology
       if [ -f /data/rebuild.flag ] || [ "${current_shard_pod_count}" -gt 1 ]; then
         continue
       fi
     fi
     target_node_fqdn=$(get_target_pod_fqdn_from_pod_fqdn_vars "$CURRENT_SHARD_POD_FQDN_LIST" "$target_node_name")
     if is_empty "$target_node_fqdn"; then
       echo "Error: Failed to get target node fqdn from current shard pod fqdn list: $CURRENT_SHARD_POD_FQDN_LIST. Exiting." >&2
       exit 1
     fi
     # get the current component nodes for scale out replica
     get_current_comp_nodes_for_scale_out_replica "$target_node_fqdn" "$service_port"
     if [ $? -eq 0 ]; then
       break
     fi
  done

  # check current_comp_primary_node is empty or not
  if [ ${#current_comp_primary_node[@]} -eq 0 ]; then
    if is_rebuild_instance; then
      echo "current instance is a rebuild-instance, the current shard primary cannot be empty, please check the cluster status" >&2
      shutdown_redis_server "$service_port"
      exit 1
    fi
    if [ ${#current_comp_primary_fail_node[@]} -eq 0 ]; then
      echo "current_comp_primary_node is empty, skip scale out replica"
      exit 0
    fi
    # if current_comp_primary_node is empty, use current_comp_primary_fail_node instead
    current_comp_primary_node=("${current_comp_primary_fail_node[@]}")
  fi

  # primary_node_info value format: cluster_announce_ip#pod_fqdn#endpoint:port@bus_port
  primary_node_info=${current_comp_primary_node[0]}
  primary_node_endpoint_with_port=$(echo "$primary_node_info" | awk -F '@' '{print $1}' | awk -F '#' '{print $3}')
  primary_node_endpoint=$(echo "$primary_node_endpoint_with_port" | awk -F ':' '{print $1}')
  primary_node_port=$(echo "$primary_node_endpoint_with_port" | awk -F ':' '{print $2}')
  primary_node_fqdn=$(echo "$primary_node_info" | awk -F '#' '{print $2}')
  primary_node_bus_port=$(echo "$primary_node_info" | awk -F '@' '{print $2}')
  if contains "$primary_node_fqdn" "$CURRENT_POD_NAME"; then
     echo "Current pod $CURRENT_POD_NAME is primary node, check and correct other primary nodes..."
     check_and_meet_other_primary_nodes "$primary_node_endpoint" "$primary_node_port"
     echo "Node $CURRENT_POD_NAME is already in the cluster, skipping scale out replica..."
     exit 0
  fi
  # get the node ID of the current (new) incarnation of this pod from the local server,
  # so membership checks are done by node ID instead of pod name/fqdn only. A recreated pod
  # gets a new node ID while the surviving nodes may still keep a stale entry with the old
  # node ID (in fail state) for the same pod fqdn.
  current_node_id=$(get_cluster_id_with_retry "127.0.0.1" "$service_port")
  # if the current pod is not a rebuild-instance and is already in the cluster with its
  # current node ID, skip scale out replica
  if ! is_rebuild_instance && check_node_in_cluster_with_retry "$primary_node_endpoint" "$primary_node_port" "$CURRENT_POD_NAME" "$current_node_id"; then
    # a node that met the cluster but never became a replica is "in the cluster" too, as a
    # master serving no slots, and so is a replica of another primary; both have to be
    # repaired below rather than left as they are
    local_node_role_is_settled "$(get_cluster_id_with_retry "$primary_node_endpoint" "$primary_node_port")" &&
      role_status=0 || role_status=$?
    if [ "$role_status" -eq 1 ]; then
      echo "Node $CURRENT_POD_NAME is in the cluster but not a replica of $primary_node_endpoint_with_port, repair it"
    elif [ "$role_status" -eq 2 ]; then
      # without its own view the role can not be confirmed; the repair below re-reads it,
      # and add-node or the replication check settle the rest
      echo "Failed to read the local cluster view of $CURRENT_POD_NAME or the node ID of its primary, verify its role through the join path" >&2
    else
      # if current pod is primary node, check the others primary info, if the others primary node info is expired, send cluster meet command again
      echo "Current pod $CURRENT_POD_NAME is a secondary node, check and meet current primary node..."
      check_and_meet_current_primary_node "$primary_node_endpoint" "$primary_node_port" "$primary_node_bus_port"
      echo "Node $CURRENT_POD_NAME is already in the cluster, skipping scale out replica..."
      exit 0
    fi
  fi

  # add the current node as a replica of the primary node
  primary_node_cluster_id=$(get_cluster_id_with_retry "$primary_node_endpoint" "$primary_node_port")
  status=$?
  if is_empty "$primary_node_cluster_id" || [ $status -ne 0 ]; then
    # A node that is a replica already, by its own cluster state, needs nothing from this
    # join: it finds its primary again by itself when that comes back. Restarting it would
    # not bring the primary back either, and with automatic failover held back until it is
    # in sync, a server that keeps restarting could not be promoted by hand
    # (CLUSTER FAILOVER TAKEOVER) when the primary is gone for good.
    if ! is_rebuild_instance && local_node_is_replica; then
      echo "The primary node $primary_node_endpoint_with_port can not be reached, keep $CURRENT_POD_NAME running as its replica"
      exit 0
    fi
    echo "Failed to get the cluster id of the primary node $primary_node_endpoint_with_port, sleep 30s for waiting next pod to start" >&2
    sleep 30s
    shutdown_redis_server "$service_port"
    exit 1
  fi
  # current_node_with_port do not use advertised svc and port, because advertised svc and port are not ready when Pod is not Ready.
  current_pod_fqdn=$(get_target_pod_fqdn_from_pod_fqdn_vars "$CURRENT_SHARD_POD_FQDN_LIST" "$CURRENT_POD_NAME")
  # forget any stale entries left behind by a previous incarnation of this pod (same fqdn,
  # different node ID, usually in fail state). If they are not forgotten before rejoining,
  # they defeat the rejoin logic and the recreated pod stays an isolated empty master.
  if ! forget_stale_nodes_for_pod "$primary_node_endpoint" "$primary_node_port" "$current_pod_fqdn" "$current_node_id"; then
    echo "Failed to forget stale nodes for pod $current_pod_fqdn, continue to rejoin anyway..." >&2
  fi
  current_node_with_port="$current_pod_fqdn:$service_port"
  repair_partially_joined_secondary "$primary_node_cluster_id" && repair_status=0 || repair_status=$?
  if [ "$repair_status" -eq 1 ]; then
    echo "Node $CURRENT_POD_NAME can not join the primary $primary_node_endpoint_with_port without discarding its slots or keys, shutdown redis server" >&2
    shutdown_redis_server "$service_port"
    exit 1
  fi
  replicated_output=""
  status=0
  if [ "$repair_status" -eq 2 ]; then
    replicated_output=$(secondary_replicated_to_primary "$current_node_with_port" "$primary_node_endpoint_with_port" "$primary_node_cluster_id")
    status=$?
  fi
  if [ $status -ne 0 ] ; then
    if is_rebuild_instance && contains "$replicated_output" "is not empty"; then
      echo "Current instance is a rebuild-instance, but the node already knows other nodes (check with CLUSTER NODES) or contains some key in database 0, shutdown redis server..." >&2
      shutdown_redis_server
      exit 1
    elif contains "$replicated_output" "is not empty"; then
      # an earlier attempt may have finished the join after all; anything else is a node
      # repair_partially_joined_secondary could not clean, and retrying add-node will not help
      if ! check_secondary_replicated_to_primary_with_retry "$primary_node_endpoint" "$primary_node_port" "$CURRENT_POD_NAME" "$primary_node_cluster_id"; then
        echo "Failed to add the node $current_pod_fqdn to the cluster in scale_redis_cluster_replica, Error message: $replicated_output, shutdown redis server" >&2
        shutdown_redis_server "$service_port"
        exit 1
      fi
      echo "Replica is not empty but already replicates the primary $primary_node_endpoint_with_port, continue"
    elif [[ $replicated_output == *"Not all 16384 slots are covered by nodes"* ]]; then
      # shutdown the redis server if the cluster is not fully covered by nodes
      echo "Not all 16384 slots are covered by nodes, shutdown redis server" >&2
      shutdown_redis_server
      exit 1
    else
      echo "Failed to add the node $current_pod_fqdn to the cluster in scale_redis_cluster_replica, Error message: $replicated_output, shutdown redis server" >&2
      shutdown_redis_server "$service_port"
      exit 1
    fi
  fi

  if is_rebuild_instance; then
    echo "replicate the node $current_pod_fqdn to the primary node $primary_node_endpoint_with_port successfully in rebuild-instance, remove rebuild.flag file..."
    remove_rebuild_instance_flag
  fi

  # Hacky: When the entire redis cluster is restarted, a hacky sleep is used to wait for all primaries to enter the restarting state
  sleep_when_ut_mode_false 5

  # cluster meet the primary node until the current node is successfully added to the cluster
  current_primary_met=false
  declare -A other_primary_met
  for node_info in "${other_comp_primary_nodes[@]}"; do
    other_primary_met["$node_info"]=false
  done
  while true; do
    all_met=true

    # meet current component primary node if not met yet
    if ! $current_primary_met; then
      if scale_out_replica_send_meet "$primary_node_endpoint" "$primary_node_port" "$primary_node_bus_port" "$CURRENT_POD_NAME" "$current_node_id"; then
        echo "Successfully meet the primary node $primary_node_endpoint_with_port in scale_redis_cluster_replica"
        current_primary_met=true
      else
        echo "Failed to meet current primary node $primary_node_endpoint_with_port"
        all_met=false
      fi
    fi

    # meet the other components primary nodes if not met yet
    for node_info in "${other_comp_primary_nodes[@]}"; do
      if [ "${other_primary_met[$node_info]}" = false ]; then
        node_endpoint_with_port=$(echo "$node_info" | awk -F '@' '{print $1}' | awk -F '#' '{print $3}')
        node_endpoint=$(echo "$node_endpoint_with_port" | awk -F ':' '{print $1}')
        node_port=$(echo "$node_endpoint_with_port" | awk -F ':' '{print $2}')
        node_bus_port=$(echo "$node_info" | awk -F '@' '{print $2}')

        if scale_out_replica_send_meet "$node_endpoint" "$node_port" "$node_bus_port" "$CURRENT_POD_NAME" "$current_node_id"; then
          echo "Successfully meet the primary node $node_endpoint_with_port in scale_redis_cluster_replica"
          other_primary_met["$node_info"]=true
        else
          echo "Failed to meet the other component primary node $node_endpoint_with_port in scale_redis_cluster_replica" >&2
          all_met=false
        fi
      fi
    done

    # If all nodes are met successfully, break the loop
    if $all_met && $current_primary_met; then
      echo "All primary nodes have been successfully met"
      break
    fi

    sleep_when_ut_mode_false 3
  done
}

# usage: config_line_argument <config line> <its directive as written>
# prints everything after the directive, without the quotes around it: a path may hold spaces
config_line_argument() {
  local argument="${1#"${1%%[![:space:]]*}"}"
  argument="${argument#"$2"}"
  argument="${argument#"${argument%%[![:space:]]*}"}"
  argument="${argument%"${argument##*[![:space:]]}"}"
  case "$argument" in
    \"*\"|\'*\') argument=${argument:1:${#argument}-2} ;;
  esac
  printf '%s\n' "$argument"
}

# usage: scan_replica_no_failover <config file> [files being read]
# Reads a redis config file the way the server does, top to bottom and into each file it
# includes (an include may be a glob) at the point of the include, and leaves the last
# cluster-replica-no-failover it finds in scanned_replica_no_failover. redis.conf may
# quote a value and end lines with CRLF; directive names and yes/no are case-insensitive,
# and cluster-slave-no-failover is the directive's old name. The server changes to a
# directory as soon as it reads its dir directive, so a relative include after one is
# looked up there: scanned_dir follows it.
scan_replica_no_failover() {
  local file="$1"
  # the files whose reading led here, each between newlines: a file that includes one of
  # them would never stop being read (redis itself refuses to start on such a loop), while
  # any depth of files that do not is read
  local chain="${2:-$'\n'}"
  local line key directive value rest included included_pattern new_dir
  if [ ! -r "$file" ]; then
    return 0
  fi
  case "$chain" in
    *$'\n'"$file"$'\n'*) return 0 ;;
  esac
  chain="$chain$file"$'\n'
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    read -r key value rest <<< "$line" || true
    case "$value" in
      \"*\"|\'*\') value=${value:1:${#value}-2} ;;
    esac
    # a directive name may be quoted too
    directive="$key"
    case "$directive" in
      \"*\"|\'*\') directive=${directive:1:${#directive}-2} ;;
    esac
    case "${directive,,}" in
      include)
        included_pattern=$(config_line_argument "$line" "$key")
        if [[ "$included_pattern" != /* ]] && ! is_empty "$scanned_dir"; then
          included_pattern="$scanned_dir/$included_pattern"
        fi
        # compgen expands a glob as redis does, and prints a plain path when it exists.
        # redis loads the matches in alphabetical order and the last value wins
        while IFS= read -r included; do
          scan_replica_no_failover "$included" "$chain"
        done < <(compgen -G "$included_pattern" | LC_ALL=C sort)
        ;;
      dir)
        new_dir=$(config_line_argument "$line" "$key")
        if [[ "$new_dir" != /* ]] && ! is_empty "$scanned_dir"; then
          new_dir="$scanned_dir/$new_dir"
        fi
        scanned_dir="$new_dir"
        ;;
      cluster-replica-no-failover|cluster-slave-no-failover)
        scanned_replica_no_failover="${value,,}"
        ;;
    esac
  done < "$file"
}

# The value of cluster-replica-no-failover the database is configured with, "no" when it
# sets none. redis.conf starts with an include of the template and of the extra config when
# there is one (load_redis_template_conf) and everything else is appended after them.
configured_replica_no_failover() {
  scanned_replica_no_failover=""
  scanned_dir=""
  scan_replica_no_failover "$redis_real_conf"
  if equals "$scanned_replica_no_failover" "yes"; then
    echo "yes"
  else
    echo "no"
  fi
}

# usage: replication_info_field <info replication output> <field>
# prints everything after the field's name: an IPv6 master_host holds colons itself
replication_info_field() {
  echo "$1" | awk -v field="$2" 'index($0, field ":") == 1 {print substr($0, length(field) + 2); exit}'
}

# how many times, a second apart, a replica is checked against one sample of its primary
failover_guard_catch_up_checks=3

# usage: replica_caught_up <info replication output of the local replica>
# returns 0 when the link to the primary is up and the replica has applied everything the
# primary held at a moment after that. The link is up as soon as a partial resync is
# accepted, before the replica has received the backlog it missed, so the link alone does
# not show that a restarted replica is no longer behind.
# Every call takes a new sample of the primary, so nothing is carried over a reconnection
# between two calls. An offset only compares within one replication history, so the
# replica also has to be on the replication id the sample was taken from.
replica_caught_up() {
  local replication_info="$1"
  local primary_host primary_port primary_info target_offset target_replid check
  echo "$replication_info" | grep -q '^master_link_status:up$' || return 1
  primary_host=$(replication_info_field "$replication_info" master_host)
  primary_port=$(replication_info_field "$replication_info" master_port)
  primary_info=$(run_redis_command "$primary_host" "$primary_port" info replication) || return 1
  primary_info=$(echo "$primary_info" | tr -d '\r')
  target_offset=$(replication_info_field "$primary_info" master_repl_offset)
  target_replid=$(replication_info_field "$primary_info" master_replid)
  [[ "$target_offset" =~ ^[0-9]+$ ]] || return 1
  is_empty "$target_replid" && return 1
  for ((check = 1; check <= failover_guard_catch_up_checks; check++)); do
    # the replica has moved on since its info was read
    replication_info=$(run_local_redis_command info replication) || return 1
    replication_info=$(echo "$replication_info" | tr -d '\r')
    echo "$replication_info" | grep -q '^master_link_status:up$' || return 1
    if replica_reached "$replication_info" "$target_replid" "$target_offset"; then
      return 0
    fi
    if [ "$check" -lt "$failover_guard_catch_up_checks" ]; then
      sleep_when_ut_mode_false 1
    fi
  done
  return 1
}

# usage: replica_reached <info replication output of the replica> <replication id> <offset>
replica_reached() {
  local local_offset
  equals "$(replication_info_field "$1" master_replid)" "$2" || return 1
  local_offset=$(replication_info_field "$1" slave_repl_offset)
  [[ "$local_offset" =~ ^[0-9]+$ ]] || return 1
  [ "$local_offset" -ge "$3" ]
}

# returns 0 when the local node holds data it may be promoted with: it is a primary that
# serves slots, or a replica that has caught up with its primary (replica_caught_up).
# Returns 1 for anything else, including a node that can not be read: a replica that is
# still syncing or receiving the backlog it missed, one that has not reached its primary
# since it started, and a master that serves no slots (a new or rebuilt pod before it
# joins its shard).
local_node_in_sync() {
  local replication_info
  local local_nodes_info
  replication_info=$(run_local_redis_command info replication) || return 1
  replication_info=$(echo "$replication_info" | tr -d '\r')
  if echo "$replication_info" | grep -q '^role:slave$'; then
    replica_caught_up "$replication_info"
    return $?
  fi
  echo "$replication_info" | grep -q '^role:master$' || return 1
  local_nodes_info=$(get_cluster_nodes_info "127.0.0.1" "$service_port" 2>/dev/null) || return 1
  # fields 9 and later are the slots a node serves, and the [slot-<-id] markers of slots
  # it is migrating or importing, which it does not own
  echo "$local_nodes_info" | awk '
    $3 ~ /myself/ && $3 ~ /master/ {
      for (i = 9; i <= NF; i++) if ($i ~ /^[0-9]+(-[0-9]+)?$/) found = 1
    }
    END {exit !found}'
}

# The server is started with cluster-replica-no-failover yes (build_redis_server_start_cmd).
# With cluster-replica-validity-factor 0 a replica stands for election as soon as its
# primary is marked failed, however little of the data it holds: a rebuilt pod that was
# still receiving its first full sync won the election when the primary went quiet for
# cluster-node-timeout, and the primary then synced from it and dropped its data. So a
# node may not be promoted until it has been in sync once since it started; from then on
# it runs with the value the database is configured with, also through a later resync. A manual failover (the
# switchover action) is not held back by the setting.
# returns 0 once the configured value is in place, 1 while the node has to wait.
# The configured value is the one read before the server started
# (desired_replica_no_failover): a CONFIG REWRITE while the guard is on writes the guard's
# own yes into redis.conf, which is not what the database is configured with.
desired_replica_no_failover=""
allow_failover_if_in_sync() {
  local configured="$desired_replica_no_failover"
  local output
  if is_empty "$configured"; then
    configured=$(configured_replica_no_failover)
  fi
  if equals "$configured" "yes"; then
    echo "cluster-replica-no-failover is configured as yes, leave it"
    return 0
  fi
  local_node_in_sync || return 1
  if ! output=$(run_local_redis_command config set cluster-replica-no-failover "$configured"); then
    # on stdout: allow_failover_once_in_sync drops the poll's stderr
    echo "Failed to set cluster-replica-no-failover $configured: $output"
    return 1
  fi
  echo "Node $CURRENT_POD_NAME is in sync, set cluster-replica-no-failover $configured"
  return 0
}

allow_failover_once_in_sync() {
  echo "Node $CURRENT_POD_NAME can not be promoted automatically until it is in sync"
  # the poll runs for as long as a full sync takes, and the helpers it calls switch
  # tracing back on; keep its trace out of the log
  while ! allow_failover_if_in_sync; do
    sleep_when_ut_mode_false "$failover_guard_poll_second"
  done 2>/dev/null
}

# Join the shard, then lift the failover guard. scale_redis_cluster_replica exits rather
# than returns, so it runs as a job of its own. The guard is waited on however the join
# ended: it gives up on a server that takes longer to load its data than it waits for,
# and that server still has to be allowed to fail over once it is in sync. When the join
# shut the server down instead, the container exits and takes this wait with it.
join_shard_then_allow_failover() {
  local status=0
  scale_redis_cluster_replica &
  wait $! || status=$?
  if [ "$status" -ne 0 ]; then
    echo "Joining the shard ended with status $status, still waiting for the node to be in sync"
  fi
  allow_failover_once_in_sync
}

scale_out_replica_send_meet() {
  local node_endpoint_to_meet="$1"
  local node_port_to_meet="$2"
  local node_bus_port_to_meet="$3"
  local node_to_join="$4"
  local node_to_join_id="$5"

  # the node is considered joined only if a healthy (non-fail) entry with the current
  # node ID exists; stale fail entries of a previous incarnation are ignored
  if check_node_in_cluster "$node_endpoint_to_meet" "$node_port_to_meet" "$node_to_join" "$node_to_join_id"; then
    echo "Node $CURRENT_POD_NAME is successfully added to the cluster."
    return 0
  fi

  node_cluster_announce_ip=$(get_cluster_announce_ip_with_retry "$node_endpoint_to_meet" "$node_port_to_meet")
  # send cluster meet command to the target node
  if send_cluster_meet_with_retry "127.0.0.1" "$service_port" "$node_cluster_announce_ip" "$node_port_to_meet" "$node_bus_port_to_meet"; then
    echo "scale out replica meet the node $node_cluster_announce_ip successfully..."
  else
    echo "Failed to meet the node $node_endpoint_to_meet in scale_redis_cluster_replica, shutdown redis server" >&2
    return 1
  fi

  return 0
}

load_redis_template_conf() {
  # Start from an empty file: it is on an emptyDir that survives a container
  # restart, so appending would keep the last start's lines and whatever
  # a CONFIG REWRITE added, including a loadmodule line that, with the
  # --loadmodule the server is started with, loads the module twice and aborts.
  echo "include $redis_template_conf" > $redis_real_conf
  # if the file redis_extra_conf exists, include it too
  if [ -f $redis_extra_conf ]; then
    echo "include $redis_extra_conf" >> $redis_real_conf
  fi
}

build_redis_default_accounts() {
  unset_xtrace_when_ut_mode_false
  if ! is_empty "$REDIS_REPL_PASSWORD"; then
    echo "masteruser $REDIS_REPL_USER" >> $redis_real_conf
    echo "masterauth $REDIS_REPL_PASSWORD" >> $redis_real_conf
    echo "user $REDIS_REPL_USER on +psync +replconf +ping >$REDIS_REPL_PASSWORD" >> $redis_acl_file
  fi
  if ! is_empty "$REDIS_DEFAULT_PASSWORD"; then
    echo "protected-mode yes" >> $redis_real_conf
    echo "user default on >$REDIS_DEFAULT_PASSWORD ~* &* +@all " >> $redis_acl_file
  else
    echo "protected-mode no" >> $redis_real_conf
  fi
  set_xtrace_when_ut_mode_false
  echo "aclfile /data/users.acl" >> $redis_real_conf
  echo "build redis default accounts succeeded!"
}

add_extra_falkordb_user_account() {
  if is_empty "$FALKORDB_EXTRA_USER_USERNAME" || is_empty "$FALKORDB_EXTRA_USER_PASSWORD"; then
    echo "No extra FalkorDB user configured, skipping."
    return
  fi

  local acl_rules="$FALKORDB_EXTRA_USER_ACL"
  if is_empty "$acl_rules"; then
    acl_rules="~* +@all"
  fi

  echo "Adding extra FalkorDB user $FALKORDB_EXTRA_USER_USERNAME to ACL file."
  # Remove any existing entry for this user to prevent duplicates
  if [ -f $redis_acl_file ]; then
    sed "/user $FALKORDB_EXTRA_USER_USERNAME on/d" $redis_acl_file > $redis_acl_file_bak && mv $redis_acl_file_bak $redis_acl_file
  fi
  echo "user $FALKORDB_EXTRA_USER_USERNAME on >$FALKORDB_EXTRA_USER_PASSWORD $acl_rules" >> $redis_acl_file
}

rebuild_redis_acl_file() {
  if [ -f $redis_acl_file ]; then
    sed "/user default on/d" $redis_acl_file > $redis_acl_file_bak && mv $redis_acl_file_bak $redis_acl_file
    sed "/user $REDIS_REPL_USER on/d" $redis_acl_file > $redis_acl_file_bak && mv $redis_acl_file_bak $redis_acl_file
    sed "/user $REDIS_SENTINEL_USER on/d" $redis_acl_file > $redis_acl_file_bak && mv $redis_acl_file_bak $redis_acl_file
  else
    touch $redis_acl_file
  fi
}

build_announce_ip_and_port() {
  local announce_host_value=""
  local announce_port_value=""
  # build announce ip and port according to whether the advertised svc is enabled
  if ! is_empty "$redis_announce_host_value" && ! is_empty "$redis_announce_port_value"; then
    echo "redis use advertised svc $redis_announce_host_value:$redis_announce_port_value to announce"
    announce_host_value="$redis_announce_host_value"
    announce_port_value="$redis_announce_port_value"
  elif [ "$FIXED_POD_IP_ENABLED" == "true" ]; then
    echo "redis use fixed pod ip: $CURRENT_POD_IP to announce"
    announce_host_value="$CURRENT_POD_IP"
  else
    current_pod_fqdn=$(get_target_pod_fqdn_from_pod_fqdn_vars "$CURRENT_SHARD_POD_FQDN_LIST" "$CURRENT_POD_NAME")
    if is_empty "$current_pod_fqdn"; then
      echo "Error: Failed to get current pod: $CURRENT_POD_NAME fqdn from current shard pod fqdn list: $CURRENT_SHARD_POD_FQDN_LIST. Exiting."
      exit 1
    fi
    echo "redis use kb pod fqdn $current_pod_fqdn to announce"
    announce_host_value="$current_pod_fqdn"
  fi

  announce_host_value=$(get_announce_hostname_override_or_default "$announce_host_value" "$CURRENT_POD_NAME")
  if ! is_empty "$ANNOUNCE_HOSTNAME_OVERRIDE"; then
    echo "announce hostname override is set, using $announce_host_value for replica announce"
  fi

  {
    if ! is_empty "$announce_port_value"; then
      echo "replica-announce-port $announce_port_value"
    fi
    echo "replica-announce-ip $announce_host_value"
  } >> $redis_real_conf
}

get_target_pod_cluster_announce_hostname() {
  local target_pod_fqdn="$1"
  local target_pod_name="$2"
  get_announce_hostname_override_or_default "$target_pod_fqdn" "$target_pod_name"
}

get_announce_hostname_override_or_default() {
  local default_value="$1"
  local pod_name="$2"
  if is_empty "$ANNOUNCE_HOSTNAME_OVERRIDE"; then
    echo "$default_value"
    return
  fi
  # Redis Cluster identifies nodes by endpoint, so every node needs a hostname of
  # its own and the override has to be a template. $(POD_NAME) reaches the script
  # unexpanded because no container declares POD_NAME.
  echo "${ANNOUNCE_HOSTNAME_OVERRIDE//\$(POD_NAME)/$pod_name}"
}

build_cluster_announce_info() {
  current_pod_fqdn=$(get_target_pod_fqdn_from_pod_fqdn_vars "$CURRENT_SHARD_POD_FQDN_LIST" "$CURRENT_POD_NAME")
  cluster_announce_hostname_value=$(get_target_pod_cluster_announce_hostname "$current_pod_fqdn" "$CURRENT_POD_NAME")
  if is_empty "$current_pod_fqdn"; then
    echo "Error: Failed to get current pod: $CURRENT_POD_NAME fqdn from current shard pod fqdn list: $CURRENT_SHARD_POD_FQDN_LIST. Exiting."
    exit 1
  fi
  if ! is_empty "$ANNOUNCE_HOSTNAME_OVERRIDE"; then
    echo "announce hostname override is set, using $cluster_announce_hostname_value for cluster announce"
  fi
  # build announce ip and port according to whether the advertised svc is enabled
  if ! is_empty "$redis_announce_host_value" && ! is_empty "$redis_announce_port_value" && ! is_empty "$redis_announce_bus_port_value"; then
    echo "redis cluster use advertised svc $redis_announce_host_value:$redis_announce_port_value@$redis_announce_bus_port_value to announce"
    {
      echo "cluster-announce-ip $redis_announce_host_value"
      echo "cluster-announce-bus-port $redis_announce_bus_port_value"
      echo "cluster-announce-hostname $cluster_announce_hostname_value"
      echo "cluster-preferred-endpoint-type ip"
      if [ "$TLS_ENABLED" == "true" ]; then
        echo "cluster-announce-tls-port $redis_announce_port_value"
        echo "cluster-announce-port 0"
      else
        echo "cluster-announce-port $redis_announce_port_value"
      fi
    } >> $redis_real_conf
  elif [ "$FIXED_POD_IP_ENABLED" == "true" ]; then
    echo "redis cluster use fixed pod ip: $CURRENT_POD_IP to announce"
    {
      echo "cluster-announce-ip $CURRENT_POD_IP"
      echo "cluster-announce-hostname $cluster_announce_hostname_value"
      echo "cluster-preferred-endpoint-type ip"
    } >> $redis_real_conf
  else
    echo "redis cluster use pod fqdn $cluster_announce_hostname_value to announce"
    {
      echo "cluster-announce-ip $CURRENT_POD_IP"
      echo "cluster-announce-hostname $cluster_announce_hostname_value"
      echo "cluster-preferred-endpoint-type hostname"
    } >> $redis_real_conf
  fi
}

build_redis_cluster_service_port() {
  if ! is_empty "$SERVICE_PORT"; then
    service_port=$SERVICE_PORT
  fi
  if ! is_empty "$CLUSTER_BUS_PORT"; then
    cluster_bus_port=$CLUSTER_BUS_PORT
  fi
  if [ "$TLS_ENABLED" == "true" ]; then
    echo "tls-port $service_port" >> $redis_real_conf
  else
    echo "port $service_port" >> $redis_real_conf
  fi
  echo "cluster-port $cluster_bus_port" >> $redis_real_conf
}

build_redis_tls_config() {
  if [ "$TLS_ENABLED" == "true" ]; then
    TLS_MOUNT_PATH=${TLS_MOUNT_PATH:-/etc/pki/tls}
    {
      echo "tls-cert-file $TLS_MOUNT_PATH/tls.crt"
      echo "tls-key-file $TLS_MOUNT_PATH/tls.key"
      echo "tls-ca-cert-file $TLS_MOUNT_PATH/ca.crt"
      echo "tls-auth-clients no"
      echo "tls-replication yes"
      echo "tls-cluster yes"
      echo "port 0"
    } >> $redis_real_conf
  fi
}

parse_redis_cluster_shard_announce_addr() {
  # The value format of CURRENT_SHARD_ADVERTISED_PORT and CURRENT_SHARD_ADVERTISED_BUS_PORT are "pod1Svc:advertisedPort1,pod2Svc:advertisedPort2,..."
  if is_empty "$CURRENT_SHARD_ADVERTISED_PORT" || is_empty "$CURRENT_SHARD_ADVERTISED_BUS_PORT"; then
    echo "Environment variable CURRENT_SHARD_ADVERTISED_PORT and CURRENT_SHARD_ADVERTISED_BUS_PORT not found. Ignoring."
    # if redis cluster is in host network mode, use the host ip and port as the announce ip and port
    if ! is_empty "${REDIS_CLUSTER_HOST_NETWORK_PORT}" && ! is_empty "${REDIS_CLUSTER_HOST_NETWORK_BUS_PORT}"; then
      echo "redis cluster server is in host network mode, use the host ip:$CURRENT_POD_HOST_IP and port:$REDIS_CLUSTER_HOST_NETWORK_PORT, bus port:$REDIS_CLUSTER_HOST_NETWORK_BUS_PORT as the announce ip and port."
      redis_announce_port_value="$REDIS_CLUSTER_HOST_NETWORK_PORT"
      redis_announce_bus_port_value="$REDIS_CLUSTER_HOST_NETWORK_BUS_PORT"
      redis_announce_host_value="$CURRENT_POD_HOST_IP"
    fi
    return 0
  fi

  local pod_name="$CURRENT_POD_NAME"
  local port
  local bus_port
  svc_and_port=$(parse_advertised_svc_and_port "$pod_name" "$CURRENT_SHARD_ADVERTISED_PORT" "true")
  status=$?
  if [[ $status -ne 0 ]] || is_empty "$svc_and_port"; then
    echo "Exiting due to error in CURRENT_SHARD_ADVERTISED_PORT."
    exit 1
  fi

  bus_port=$(parse_advertised_svc_and_port "$pod_name" "$CURRENT_SHARD_ADVERTISED_BUS_PORT")
  status=$?
  if [[ $status -ne 0 ]] || is_empty "$bus_port"; then
    echo "Exiting due to error in CURRENT_SHARD_ADVERTISED_BUS_PORT."
    exit 1
  fi
  redis_announce_port_value="${svc_and_port#*:}"
  redis_announce_bus_port_value="$bus_port"
  svc_name=${svc_and_port%:*}
  lb_host=$(extract_lb_host_by_svc_name "${svc_name}")
  if [ -n "$lb_host" ]; then
    echo "Found load balancer host for svcName '$svc_name', value is '$lb_host'."
    redis_announce_host_value="$lb_host"
    redis_announce_port_value="${SERVICE_PORT:-6379}"
    redis_announce_bus_port_value="16379"
  else
    redis_announce_host_value="$CURRENT_POD_HOST_IP"
  fi
}

build_redis_server_start_cmd() {
  local module_path="${1:-/var/lib/falkordb/bin}"
  local extra_module_args="${FALKORDB_EXTRA_MODULES_ARGS:-}"
  # The server starts unable to stand for election; allow_failover_once_in_sync lifts
  # that once the node holds data it may be promoted with. An option on the command
  # line overrides redis.conf, so the guard is in place before the first cluster tick.
  local exec_cmd="${redis_server_process_name} /etc/redis/redis.conf --cluster-replica-no-failover yes"
  # Moving a FalkorDB 4 volume to FalkorDB 6: Valkey refuses the save files
  # Redis 7.4 and later write unless their RDB version check is relaxed. The
  # image's own entrypoint does the same for FALKORDB_REDIS_MIGRATION=1, which
  # is set for one start only, until the data is saved in Valkey's format.
  if [ "${FALKORDB_REDIS_MIGRATION:-0}" = "1" ] && [ "${redis_server_process_name}" = "valkey-server" ]; then
    exec_cmd="$exec_cmd --rdb-version-check relaxed"
  fi
  if [ -f "${module_path}/falkordb.so" ]; then
    exec_cmd="$exec_cmd --loadmodule ${module_path}/falkordb.so ${FALKORDB_ARGS} ${extra_module_args}"
  fi
  echo "$exec_cmd"
}

start_redis_server() {
  local exec_cmd
  exec_cmd=$(build_redis_server_start_cmd)
  echo "Starting falkordb server cmd: $exec_cmd"
  # Each server line is tagged "[falkordb] ", replacing redis's own pid/role/timestamp
  # prefix when present. Trailing carriage returns are dropped: `script` runs the
  # server on a pty, which turns every "\n" into "\r\n" (and the INFO section of a
  # crash report, already "\r\n", into "\r\r\n"), leaving stray ^M in the logs.
  local log_format='s/\r+$//; s/^[0-9]+:[A-Z] [0-9]+ [A-Za-z]{3} [0-9]{4} [0-9:.]+ //; s/^/[falkordb] /'
  local log_pid server_status=0
  exec 3> >(sed -u -E "$log_format")
  log_pid=$!
  # This script is the container's PID 1, which ignores SIGTERM unless it traps
  # it, so the server runs in the background and the signal is passed on to it:
  # it shuts down cleanly (and fast) instead of being killed at the end of the
  # grace period. `script` would kill it, so it is signalled directly, and the
  # command is exec'd so the server is the child of `script`, not of a shell.
  # The traps go in first: a signal that comes before the server is running is
  # kept and passed on once it is.
  pending_server_signal=""
  trap 'handle_shutdown_signal TERM' TERM
  trap 'handle_shutdown_signal INT' INT
  if command -v script >/dev/null 2>&1; then
    script -q -f -e -c "exec $exec_cmd" /dev/null >&3 2>&1 &
  else
    eval "exec $exec_cmd" >&3 2>&1 &
  fi
  redis_server_launcher_pid=$!
  # wait returns early when a trapped signal arrives; wait again until the
  # server has exited, then once more for its status. Until the server can be
  # found the loop polls instead, as the trap can only keep a signal then. Once
  # it can be found, a kept signal is passed on, and the trap passes any later
  # one straight on, so none is left kept while the loop blocks in wait.
  while kill -0 "$redis_server_launcher_pid" 2>/dev/null; do
    if is_empty "$(redis_server_pids)"; then
      sleep 0.1
      continue
    fi
    if ! is_empty "$pending_server_signal"; then
      if forward_signal_to_redis_server "$pending_server_signal"; then
        pending_server_signal=""
      else
        sleep 0.1
        continue
      fi
    fi
    wait "$redis_server_launcher_pid" || true
  done
  wait "$redis_server_launcher_pid" || server_status=$?
  # let sed print the server's last lines before the container exits
  exec 3>&-
  wait "$log_pid" || true
  # Propagate the server's own status so the container exits non-zero after a
  # crash and kubelet records the failure and restarts it.
  echo "falkordb server exited with status $server_status"
  return "$server_status"
}

handle_shutdown_signal() {
  if ! forward_signal_to_redis_server "$1"; then
    echo "falkordb server is not running yet, passing SIG$1 on once it is"
    pending_server_signal="$1"
  fi
}

# Prints the pid of the server started by start_redis_server: the launcher
# itself when it exec'd the server, or its child when `script` runs it on a pty.
# The image has no ps or pkill, so the process is found in /proc. Prints
# nothing when there is no such server (yet).
redis_server_pids() {
  local proc pid stat ppid
  is_empty "$redis_server_launcher_pid" && return 0
  for proc in "$proc_root"/[0-9]*; do
    [ "$(cat "$proc/comm" 2>/dev/null)" = "$redis_server_process_name" ] || continue
    read -r stat < "$proc/stat" 2>/dev/null || continue
    # the fields after the parenthesised command name are: state ppid ...
    stat=${stat##*) }
    read -r _ ppid _ <<< "$stat"
    pid=${proc##*/}
    if [ "$pid" = "$redis_server_launcher_pid" ] || [ "$ppid" = "$redis_server_launcher_pid" ]; then
      echo "$pid"
    fi
  done
}

# Sends the signal to the server started by start_redis_server. Returns 1 when
# there is no such server (yet).
forward_signal_to_redis_server() {
  local signal="$1" pid found=1
  for pid in $(redis_server_pids); do
    echo "forwarding SIG$signal to falkordb server (pid $pid)"
    kill -"$signal" "$pid" && found=0
  done
  return $found
}

# build redis cluster configuration redis.conf
build_redis_conf() {
  load_redis_template_conf
  build_redis_cluster_service_port
  build_redis_tls_config
  build_announce_ip_and_port
  build_cluster_announce_info
  rebuild_redis_acl_file
  build_redis_default_accounts
  add_extra_falkordb_user_account
}

# This is magic for shellspec ut framework.
# Sometime, functions are defined in a single shell script.
# You will want to test it. but you do not want to run the script.
# When included from shellspec, __SOURCED__ variable defined and script
# end here. The script path is assigned to the __SOURCED__ variable.
${__SOURCED__:+false} : || return 0

init_environment
load_redis_cluster_common_utils
parse_redis_cluster_shard_announce_addr
build_redis_conf
# read before the server starts and can rewrite redis.conf
desired_replica_no_failover=$(configured_replica_no_failover)
# TODO: move to memberJoin action in the future
join_shard_then_allow_failover &
start_redis_server
