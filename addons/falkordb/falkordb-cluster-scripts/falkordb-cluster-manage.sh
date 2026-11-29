#!/bin/bash

# shellcheck disable=SC2128
# shellcheck disable=SC2207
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
#
# you should set ut_mode="true" when you want to run the script in shellspec file.
#
# shellcheck disable=SC2034
ut_mode="false"
test || __() {
  # when running in non-unit test mode, set the options "set -ex".
  set -ex;
}

# declare the global variables for initialize redis cluster
declare -gA initialize_redis_cluster_primary_nodes
declare -gA initialize_redis_cluster_secondary_nodes
declare -gA initialize_pod_name_to_advertise_host_port_map

# declare the global variables for scale out redis cluster shard
declare -gA scale_out_shard_default_primary_node
declare -gA scale_out_shard_default_other_nodes
network_mode="default"

component_list_contains_exact() {
  local component_list="$1"
  local component="$2"

  if [[ -z "$component_list" || -z "$component" ]]; then
    return 1
  fi

  IFS=',' read -ra components <<< "$component_list"
  for item in "${components[@]}"; do
    if [[ "$item" == "$component" ]]; then
      return 0
    fi
  done
  return 1
}

component_matches_remove_shard_name() {
  local remove_shard_name="$1"
  local component_name="$2"
  local component_short_name="$3"

  if [[ -z "$remove_shard_name" || -z "$component_name" ]]; then
    return 1
  fi
  if [[ "$remove_shard_name" == "$component_name" ]]; then
    return 0
  fi
  if [[ -n "$component_short_name" && "$remove_shard_name" == "$component_short_name" ]]; then
    return 0
  fi
  if [[ "$component_name" == *-"$remove_shard_name" ]]; then
    return 0
  fi
  return 1
}

component_list_without_exact() {
  local component_list="$1"
  local component="$2"
  local result=""

  if [[ -z "$component_list" || -z "$component" ]]; then
    return 0
  fi

  IFS=',' read -ra components <<< "$component_list"
  for item in "${components[@]}"; do
    if [[ -z "$item" || "$item" == "$component" ]]; then
      continue
    fi
    if [[ -z "$result" ]]; then
      result="$item"
    else
      result="$result,$item"
    fi
  done
  echo "$result"
}

init_environment(){
  if [[ -z "${CURRENT_SHARD_ADVERTISED_PORT}" ]]; then
    CURRENT_SHARD_ADVERTISED_PORT="${CURRENT_SHARD_LB_ADVERTISED_PORT}"
  fi
  if [[ -z "${CURRENT_SHARD_ADVERTISED_BUS_PORT}" ]]; then
    CURRENT_SHARD_ADVERTISED_BUS_PORT="${CURRENT_SHARD_LB_ADVERTISED_BUS_PORT}"
  fi
  if [[ -z "${ALL_SHARDS_ADVERTISED_PORT}" ]]; then
    ALL_SHARDS_ADVERTISED_PORT="${ALL_SHARDS_LB_ADVERTISED_PORT}"
  fi
  if [[ -z "${ALL_SHARDS_ADVERTISED_BUS_PORT}" ]]; then
    ALL_SHARDS_ADVERTISED_BUS_PORT="${ALL_SHARDS_LB_ADVERTISED_BUS_PORT}"
  fi

  if [[ -n "$ALL_SHARDS_ADVERTISED_PORT" ]]; then
    network_mode="advertised_svc"
  elif [[ -n "$REDIS_CLUSTER_ALL_SHARDS_HOST_NETWORK_PORT" ]]; then
    network_mode="host_network"
  fi

  ALL_SHARDS_POD_NAME_LIST_COMBINED=$(get_all_shards_pods 2>/dev/null || true)
  ALL_SHARDS_POD_FQDN_LIST_COMBINED=$(get_all_shards_pod_fqdns 2>/dev/null || true)
  ALL_SHARDS_COMPONENT_LIST=$(get_all_shards_components 2>/dev/null || true)
  ALL_SHARDS_UNDELETED_COMPONENT_LIST="${ALL_SHARDS_UNDELETED_COMPONENT_LIST:-$ALL_SHARDS_COMPONENT_LIST}"
  ALL_SHARDS_DELETING_COMPONENT_LIST="${ALL_SHARDS_DELETING_COMPONENT_LIST:-}"
  CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="${CURRENT_SHARD_POD_NAME_LIST:-}"
  CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="${CURRENT_SHARD_POD_FQDN_LIST:-}"

  ## KubeBlocks 1.0 never invokes the ShardingDefinition shardRemove hook, so on
  ## that line the drain runs from the ComponentDefinition preTerminate action
  ## instead, and the shard being removed is identified by the builtin component
  ## lists rather than by KB_REMOVE_SHARD_NAME. Both are adopted verbatim: the
  ## undeleted list has to stay empty when every component is going away, which
  ## is how a whole-cluster delete is told apart from a scale-in below.
  if [[ -z "$ALL_SHARDS_DELETING_COMPONENT_LIST" && -n "${KB_CLUSTER_COMPONENT_DELETING_LIST:-}" ]]; then
    ALL_SHARDS_DELETING_COMPONENT_LIST="$KB_CLUSTER_COMPONENT_DELETING_LIST"
    ALL_SHARDS_UNDELETED_COMPONENT_LIST="${KB_CLUSTER_COMPONENT_UNDELETED_LIST:-}"
  fi

  if component_matches_remove_shard_name "${KB_REMOVE_SHARD_NAME:-}" "${CURRENT_SHARD_COMPONENT_NAME:-}" "${CURRENT_SHARD_COMPONENT_SHORT_NAME:-}"; then
    ALL_SHARDS_DELETING_COMPONENT_LIST="${ALL_SHARDS_DELETING_COMPONENT_LIST:-$CURRENT_SHARD_COMPONENT_SHORT_NAME}"
    if component_list_contains_exact "$ALL_SHARDS_UNDELETED_COMPONENT_LIST" "$CURRENT_SHARD_COMPONENT_SHORT_NAME"; then
      ALL_SHARDS_UNDELETED_COMPONENT_LIST=$(component_list_without_exact "$ALL_SHARDS_UNDELETED_COMPONENT_LIST" "$CURRENT_SHARD_COMPONENT_SHORT_NAME")
    fi
    echo "Detected shardRemove context from KB_REMOVE_SHARD_NAME"
  fi

  export ALL_SHARDS_POD_NAME_LIST_COMBINED
  export ALL_SHARDS_POD_FQDN_LIST_COMBINED
  export ALL_SHARDS_COMPONENT_LIST
  export ALL_SHARDS_UNDELETED_COMPONENT_LIST
  export ALL_SHARDS_DELETING_COMPONENT_LIST
  export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
  export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
  export network_mode
}

## Decide whether the current shard is being scaled in, as opposed to the whole
## cluster being deleted or a single member being replaced.
##
## The drain entrypoint is reached two different ways depending on the KubeBlocks
## version, and the two are mutually exclusive:
##   - 1.1 and later: the ShardingDefinition shardRemove hook, which sets
##     KB_REMOVE_SHARD_NAME. The builtin component lists are not populated.
##   - 1.0: the ComponentDefinition preTerminate action, which fires on every
##     component teardown and sets KB_CLUSTER_COMPONENT_DELETING_LIST and
##     KB_CLUSTER_COMPONENT_UNDELETED_LIST. KB_REMOVE_SHARD_NAME does not exist.
##
## On 1.1 and later preTerminate still fires on shard removal, but with neither
## KB_REMOVE_SHARD_NAME nor the builtin lists it falls through to a no-op here
## and only shardRemove drains, so the shard is never rebalanced twice.
##
## Returns 0 to drain, 1 to skip.
detect_scale_in_context() {
  if component_matches_remove_shard_name "${KB_REMOVE_SHARD_NAME:-}" "${CURRENT_SHARD_COMPONENT_NAME:-}" "${CURRENT_SHARD_COMPONENT_SHORT_NAME:-}"; then
    echo "Detected scale-in context from KB_REMOVE_SHARD_NAME"
    return 0
  fi

  if ! component_list_contains_exact "$ALL_SHARDS_DELETING_COMPONENT_LIST" "$CURRENT_SHARD_COMPONENT_SHORT_NAME"; then
    return 1
  fi
  ## a component that is both deleting and undeleted is mid-restart, not leaving
  if component_list_contains_exact "$ALL_SHARDS_UNDELETED_COMPONENT_LIST" "$CURRENT_SHARD_COMPONENT_SHORT_NAME"; then
    return 1
  fi
  ## nothing survives the teardown, so there is no cluster left to rebalance into
  if [[ -z "$ALL_SHARDS_UNDELETED_COMPONENT_LIST" ]]; then
    return 1
  fi

  echo "Detected scale-in context from the builtin component deleting/undeleted lists"
  return 0
}

load_redis_cluster_common_utils() {
  # the common.sh and falkordb-cluster-common.sh scripts are defined in the falkordb-cluster-scripts-template configmap
  # and are mounted to the same path which defined in the cmpd.spec.scripts
  kblib_common_library_file="/scripts/common.sh"
  redis_cluster_common_library_file="/scripts/falkordb-cluster-common.sh"
  source "${kblib_common_library_file}"
  source "${redis_cluster_common_library_file}"
}

check_initialize_nodes_ready() {
  local nodes=("$@")
  for node in "${nodes[@]}"; do
    local host port
    host=$(echo "$node" | cut -d':' -f1)
    port=$(echo "$node" | cut -d':' -f2)
    if ! check_redis_server_ready_with_retry "$host" "$port"; then
      return 1
    fi
  done
  return 0
}

# initialize the other component and pods info
init_other_components_and_pods_info() {
  local current_component="$1"
  local all_pod_fqdn_list="$2"
  local all_component_list="$3"
  local all_deleting_component_list="$4"
  local all_undeleted_component_list="$5"

  other_components=()
  other_deleting_components=()
  other_undeleted_components=()
  other_undeleted_component_pod_names=()
  other_undeleted_component_nodes=()
  echo "init other components and pods info, current component: $current_component"
  # filter out the components of the given component
  IFS=',' read -ra components <<< "$all_component_list"
  IFS=',' read -ra deleting_components <<< "$all_deleting_component_list"
  IFS=',' read -ra undeleted_components <<< "$all_undeleted_component_list"
  for comp in "${components[@]}"; do
    if contains "$comp" "$current_component"; then
      echo "skip the component $comp as it is the current component"
      continue
    fi
    other_components+=("$comp")
  done
  for comp in "${deleting_components[@]}"; do
    if contains "$comp" "$current_component"; then
      echo "skip the component $comp as it is the current component"
      continue
    fi
    other_deleting_components+=("$comp")
  done
  for comp in "${undeleted_components[@]}"; do
    if contains "$comp" "$current_component"; then
      echo "skip the component $comp as it is the current component"
      continue
    fi
    other_undeleted_components+=("$comp")
  done

  # filter out the pods of the given component
  for pod_fqdn in $(echo "$all_pod_fqdn_list" | tr ',' '\n'); do
    pod_name=${pod_fqdn%%.*}
    if echo "$pod_name" | grep "$current_component-"; then
      echo "skip the pod $pod_name as it belongs the component $current_component"
      continue
    fi

    # skip the pod belongs to the deleting component
    for deleting_comp in "${deleting_components[@]}"; do
      if echo "$pod_name" | grep "$deleting_comp-"; then
        echo "skip the pod $pod_name as it belongs the deleting component $deleting_comp"
        continue 2
      fi
    done

    other_undeleted_component_pod_names+=("$pod_name")

    local service_port
    service_port=$(get_pod_service_port_by_network_mode "$pod_name")

    other_undeleted_component_nodes+=("$pod_fqdn:$service_port")
  done

  echo "other_components: ${other_components[*]}"
  echo "other_deleting_components: ${other_deleting_components[*]}"
  echo "other_undeleted_components: ${other_undeleted_components[*]}"
  echo "other_undeleted_component_pod_names: ${other_undeleted_component_pod_names[*]}"
  echo "other_undeleted_component_nodes: ${other_undeleted_component_nodes[*]}"
}

find_exist_available_node() {
  local node_ip
  local node_port
  for node in "${other_undeleted_component_nodes[@]}"; do
    # the $node is the headless address by default, we should get the real node address from cluster nodes
    node_ip=$(echo "$node" | cut -d':' -f1)
    node_port=$(echo "$node" | cut -d':' -f2)
    # a node alone in a cluster of its own covers every slot too; joining it would
    # grow the split instead of the cluster
    if check_slots_covered "$node" "$node_port" && check_cluster_knows_other_shards "$node_ip" "$node_port"; then
      # the $node is the headless address by default, we should get the real node address from cluster nodes
      cluster_nodes_info=$(get_cluster_nodes_info "$node_ip" "$node_port")
      status=$?
      if [ $status -ne 0 ]; then
        echo "Failed to get cluster nodes info in find_exist_available_node" >&2
        exit 1
      fi
      # grep my self node and return the nodeIp:port(it may be the announceIp and announcePort, for example when cluster enable NodePort/LoadBalancer service)
      available_node_with_port=$(echo "$cluster_nodes_info" | grep "myself" | awk '{print $2}' | cut -d'@' -f1)
      echo "$available_node_with_port"
      return
    fi
  done
  echo ""
}

# fix_unstable_cluster_and_defer verifies the cluster is stable before a shard
# topology change. When it is not, it attempts a `--cluster fix` and always
# returns a non-zero status so the caller defers the current lifecycle action:
# the repair is asynchronous, so the next retry is the one that should observe
# the fixed state.
fix_unstable_cluster_and_defer() {
  local node_with_port="$1"
  local node_port
  node_port=$(echo "$node_with_port" | cut -d':' -f2)
  if check_slots_covered "$node_with_port" "$node_port"; then
    return 0
  fi

  # `--cluster fix` hands every unassigned slot to a random master the node knows. Pointed
  # at a node that has not joined the cluster yet (a shard still being created, or one that
  # restarted), or at a cluster that some shard has not joined, those masters are the wrong
  # ones: a lone node ends up holding all 16384 slots in a cluster of its own. Only fix a
  # cluster that has every other shard in it.
  if ! check_cluster_knows_other_shards "$(echo "$node_with_port" | cut -d':' -f1)" "$node_port"; then
    echo "FalkorDB Cluster node $node_with_port is not in a cluster with every other shard; not running cluster fix, defer lifecycle action for retry." >&2
    return 1
  fi

  echo "FalkorDB Cluster is not stable; run cluster fix and defer lifecycle action for retry." >&2
  if fix_cluster_slots "$node_with_port" "$node_port"; then
    echo "FalkorDB Cluster fix completed; defer current lifecycle action so the next retry observes the fixed state." >&2
  else
    echo "FalkorDB Cluster fix failed; defer current lifecycle action for operator-visible retry." >&2
  fi
  return 1
}

extract_pod_name_prefix() {
  local pod_name="$1"
  # shellcheck disable=SC2001
  prefix=$(echo "$pod_name" | sed 's/-[0-9]*$//')
  echo "$prefix"
}

extract_lb_host_by_svc_name() {
  local svc_name="$1"
  for lb_composed_name in $(echo "$ALL_SHARDS_LB_ADVERTISED_HOST" | tr ',' '\n' ); do
    lb_composed_name=${lb_composed_name#*@}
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

# get the current component primary node and other nodes for scale in
get_current_comp_nodes_for_scale_in() {

  parse_node_line_info() {
    local line="$1"

    local node_ip_port_fields
    # 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local
    node_ip_port_fields=$(echo "$line" | awk '{print $2}')

    local node_ip_port
    # ip:port without bus port
    node_ip_port=$(echo "$node_ip_port_fields" | awk -F '@' '{print $1}')

    local node_ip
    node_ip=$(echo "$node_ip_port" | cut -d':' -f1)

    local node_port
    node_port=$(echo "$node_ip_port" | cut -d':' -f2)

    local node_fqdn
    # falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc
    node_fqdn=$(echo "$line" | awk '{print $2}' | awk -F ',' '{print $2}')

    local node_role
    node_role=$(echo "$line" | awk '{print $3}')

    echo "$node_ip $node_port $node_fqdn $node_role"
  }

  get_node_address_by_network_mode() {
    local network_mode="$1"
    local node_ip="$2"
    local node_port="$3"
    local node_fqdn="$4"

    case "$network_mode" in
      "advertised_svc")
        echo "$node_ip:$node_port"
        ;;
      "host_network")
        echo "$node_ip:$REDIS_CLUSTER_HOST_NETWORK_PORT"
        ;;
      *)
        # shellcheck disable=SC2153
        echo "$node_fqdn:$SERVICE_PORT"
        ;;
    esac
  }

  categorize_node() {
    local node_address="$1"
    local node_fqdn="$2"
    local node_role="$3"

    ## Match the pod name exactly as KubeBlocks names this shard's pods:
    ## "<component>-<ordinal>", or "<component>-<instance template>-<ordinal>"
    ## when the shard uses instance templates. Shard names differ only in a short
    ## random suffix, so anything looser can pick up a shard that is being kept:
    ## the regex `"$name"*` this replaces applied the `*` to the last character
    ## only, so removing shard-w95 also drained and reset shard-w92. A sibling
    ## shard's name never starts with "<component>-", since every shard is named
    ## "<cluster>-<sharding>-<suffix>" with a suffix of the same length.
    ## Component names are DNS labels, so they carry no regex metacharacters.
    local node_pod_name="${node_fqdn%%.*}"
    local node_pod_name_pattern="^${CURRENT_SHARD_COMPONENT_NAME}-([a-z0-9]([-a-z0-9]*[a-z0-9])?-)?[0-9]+\$"
    if [[ -n "$CURRENT_SHARD_COMPONENT_NAME" && "$node_pod_name" =~ $node_pod_name_pattern ]]; then
      if [[ "$node_role" =~ "master" && ! "$node_role" =~ "fail" ]]; then
        current_comp_primary_node+=("$node_address")
      else
        current_comp_other_nodes+=("$node_address")
      fi
    fi
  }

  local cluster_node="$1"
  local cluster_node_port="$2"
  cluster_nodes_info=$(get_cluster_nodes_info "$cluster_node" "$cluster_node_port")
  status=$?
  if [ $status -ne 0 ]; then
    echo "Failed to get cluster nodes info in get_current_comp_nodes_for_scale_in" >&2
    return 1
  fi

  current_comp_primary_node=()
  current_comp_other_nodes=()

  # if the cluster_nodes_info contains only one line, it means that the cluster not be initialized
  if [ "$(echo "$cluster_nodes_info" | wc -l)" -eq 1 ]; then
    echo "Cluster nodes info contains only one line, returning..."
    return
  fi

  # determine network mode
  local network_mode="default"
  if ! is_empty "$CURRENT_SHARD_ADVERTISED_PORT"; then
    network_mode="advertised_svc"
  elif ! is_empty "$REDIS_CLUSTER_HOST_NETWORK_PORT"; then
    network_mode="host_network"
  fi

  # the output of line is like:
  # 1. using the pod fqdn as the nodeAddr
  # 4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287
  # 2. using the nodeport or lb ip as the nodeAddr
  # 4958e6dca033cd1b321922508553fab869a29d 172.10.0.1:31000@31888,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local master master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287
  # 3. using the host network ip as the nodeAddr
  # 4958e6dca033cd1b321922508553fab869a29d 172.10.0.1:1050@1051,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287
  while read -r line; do
    local node_info
    node_info=$(parse_node_line_info "$line")
    read -r node_ip node_port node_fqdn node_role <<< "$node_info"

    local node_address
    node_address=$(get_node_address_by_network_mode "$network_mode" "$node_ip" "$node_port" "$node_fqdn")
    categorize_node "$node_address" "$node_fqdn" "$node_role"
  done <<< "$cluster_nodes_info"

  echo "current_comp_primary_node: ${current_comp_primary_node[*]}"
  echo "current_comp_other_nodes: ${current_comp_other_nodes[*]}"
}

# init the current shard component default primary and secondary nodes for scale out shard.
# TODO: if advertised address is enable and instanceTemplate is specified, the pod service could not be parsed from the pod ordinal.
init_current_comp_default_nodes_for_scale_out() {
  if is_empty "$CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE" || is_empty "$CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE"; then
    echo "Error: Required environment variable CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE and CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE are not set when initializing current shard default nodes" >&2
    return 1
  fi

  # categorize the scale out node map
  categorize_scale_out_node_map() {
    local pod_name="$1"
    local node_address="$2"
    local pod_ordinal="$3"

    if equals "$pod_ordinal" "$min_lexicographical_pod_ordinal"; then
      scale_out_shard_default_primary_node["$pod_name"]="$node_address"
    else
      scale_out_shard_default_other_nodes["$pod_name"]="$node_address"
    fi
  }

  # handle the advertised service network mode (currently only support NodePort service type
  handle_advertised_svc_network_mode() {
    local pod_fqdn="$1"
    local pod_name_ordinal="$2"
    local pod_name=${pod_fqdn%%.*}

    local pod_host_ip
    local pod_service_port
    pod_service_port=$(get_pod_service_port_by_network_mode "$pod_name") || {
      echo "Failed to get service port for pod: $pod_name" >&2
      return 1
    }
    pod_host_ip=$(redis_config_get "$pod_fqdn" "$pod_service_port" "$REDIS_DEFAULT_PASSWORD" "config get cluster-announce-ip" | sed -n '2p')
    if is_empty "$pod_host_ip"; then
      echo "Failed to get host ip of pod $pod_name" >&2
      return 1
    fi

    local old_ifs="$IFS"
    IFS=','
    set -f
    read -ra advertised_infos <<< "$CURRENT_SHARD_ADVERTISED_PORT"
    set +f
    IFS="$old_ifs"

    local found_advertised_port=false
    for advertised_info in "${advertised_infos[@]}"; do
      local advertised_svc advertised_port advertised_svc_ordinal
      advertised_svc=$(echo "$advertised_info" | cut -d':' -f1)
      advertised_port=$(echo "$advertised_info" | cut -d':' -f2)
      advertised_svc_ordinal=$(extract_obj_ordinal "$advertised_svc")

      if [ "$pod_name_ordinal" == "$advertised_svc_ordinal" ]; then
        lb_host=$(extract_lb_host_by_svc_name "${advertised_svc}")
        if ! is_empty "$lb_host"; then
            echo "Found load balancer host for svcName '$advertised_svc', value is '$lb_host'."
            pod_host_ip="$lb_host"
            advertised_port="${SERVICE_PORT:-6379}"
        else
            pod_host_ip=$(parse_host_ip_from_built_in_envs "$pod_name" "$KB_CLUSTER_COMPONENT_POD_NAME_LIST" "$KB_CLUSTER_COMPONENT_POD_HOST_IP_LIST")
        fi
        status=$?
        if is_empty "$pod_host_ip" || [ $status -ne 0 ]; then
          echo "Failed to get host ip of pod $pod_name" >&2
          return 1
        fi

        categorize_scale_out_node_map "$pod_name" "$pod_host_ip:$advertised_port" "$pod_name_ordinal"
        found_advertised_port=true
        break
      fi
    done

    if [ "$found_advertised_port" = false ]; then
      echo "Advertised port not found for pod $pod_name" >&2
      return 1
    fi
    return 0
  }

  # handle the host network mode
  handle_host_network_mode() {
    local pod_fqdn="$1"
    local pod_name_ordinal="$2"
    local pod_name=${pod_fqdn%%.*}

    local pod_host_ip
    local pod_service_port
    pod_service_port=$(get_pod_service_port_by_network_mode "$pod_name") || {
      echo "Failed to get service port for pod: $pod_name" >&2
      return 1
    }
    pod_host_ip=$(redis_config_get "$pod_fqdn" "$pod_service_port" "$REDIS_DEFAULT_PASSWORD" "config get cluster-announce-ip" | sed -n '2p')
    if is_empty "$pod_host_ip"; then
      echo "Failed to get host ip of pod $pod_name in host network mode" >&2
      return 1
    fi

    categorize_scale_out_node_map "$pod_name" "$pod_host_ip:$REDIS_CLUSTER_HOST_NETWORK_PORT" "$pod_name_ordinal"
    return 0
  }

  # handle the default network mode
  handle_default_network_mode() {
    local pod_fqdn="$1"
    local pod_name_ordinal="$2"
    local pod_name=${pod_fqdn%%.*}

    local port="$SERVICE_PORT"

    if is_empty "$pod_fqdn"; then
      echo "Error: Failed to get pod $pod_name fqdn from current shard pod FQDN list" >&2
      return 1
    fi

    categorize_scale_out_node_map "$pod_name" "$pod_fqdn:$port" "$pod_name_ordinal"
    return 0
  }

  process_pod_by_network_mode() {
    local network_mode="$1"
    local pod_fqdn="$2"
    local pod_name_ordinal="$3"

    case "$network_mode" in
      "advertised_svc")
        handle_advertised_svc_network_mode "$pod_fqdn" "$pod_name_ordinal"
        ;;
      "host_network")
        handle_host_network_mode "$pod_fqdn" "$pod_name_ordinal"
        ;;
      *)
        handle_default_network_mode "$pod_fqdn" "$pod_name_ordinal"
        ;;
    esac
    return $?
  }

  local min_lexicographical_pod_name
  local min_lexicographical_pod_ordinal
  min_lexicographical_pod_name=$(min_lexicographical_order_pod "$CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE")
  min_lexicographical_pod_ordinal=$(extract_obj_ordinal "$min_lexicographical_pod_name")
  if is_empty "$min_lexicographical_pod_ordinal"; then
    echo "Failed to get the ordinal of the min lexicographical pod $min_lexicographical_pod_name in init_current_comp_default_nodes_for_scale_out" >&2
    return 1
  fi

  # determine network mode
  local network_mode="default"
  if ! is_empty "$CURRENT_SHARD_ADVERTISED_PORT"; then
    network_mode="advertised_svc"
  elif ! is_empty "$REDIS_CLUSTER_HOST_NETWORK_PORT"; then
    network_mode="host_network"
  fi

  for pod_fqdn in $(echo "$CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE" | tr ',' ' '); do
    local pod_name
    local pod_name_ordinal
    pod_name=${pod_fqdn%%.*}
    pod_name_ordinal=$(extract_obj_ordinal "$pod_name")
    process_pod_by_network_mode "$network_mode" "$pod_fqdn" "$pod_name_ordinal" || return 1
  done
  return 0
}

# initialize the redis cluster primary and secondary nodes, use the min lexicographical pod of each shard as the primary nodes by default.
gen_initialize_redis_cluster_node() {
  local is_primary=$1

  if is_empty "$ALL_SHARDS_POD_NAME_LIST_COMBINED" || is_empty "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"; then
    echo "Error: Required environment variable ALL_SHARDS_POD_NAME_LIST_COMBINED and ALL_SHARDS_POD_FQDN_LIST_COMBINED are not set when generating redis cluster nodes" >&2
    return 1
  fi

  categorize_node_maps() {
    local pod_name="$1"
    local host="$2"
    local port="$3"
    local is_primary="$4"

    local node_addr="$host:$port"

    if equals "$is_primary" "true"; then
      initialize_redis_cluster_primary_nodes["$pod_name"]="$node_addr"
    else
      initialize_redis_cluster_secondary_nodes["$pod_name"]="$node_addr"
    fi
    initialize_pod_name_to_advertise_host_port_map["$pod_name"]="$node_addr"
  }

  # determine if pod should be processed based on primary/secondary role
  should_process_pod() {
    local is_primary="$1"
    local pod_ordinal="$2"
    local min_pod_ordinal="$3"

    if [ "$is_primary" = "true" ]; then
      [ "$pod_ordinal" = "$min_pod_ordinal" ]
    else
      [ "$pod_ordinal" != "$min_pod_ordinal" ]
    fi
  }

  # Initialize node with advertised service configuration
  initialize_advertised_svc_node() {
    local pod_fqdn="$1"
    local pod_name_ordinal="$2"
    local is_primary="$3"
    local pod_name=${pod_fqdn%%.*}

    local pod_host_ip
    local pod_service_port
    pod_service_port=$(get_pod_service_port_by_network_mode "$pod_name") || {
      echo "Failed to get service port for pod: $pod_name" >&2
      return 1
    }
    pod_host_ip=$(redis_config_get "$pod_fqdn" "$pod_service_port" "$REDIS_DEFAULT_PASSWORD" "config get cluster-announce-ip" | sed -n '2p') || {
      echo "Failed to get host IP for pod: $pod_name" >&2
      return 1
    }
    if is_empty "$pod_host_ip"; then
      echo "Failed to get host IP for pod: $pod_name" >&2
      return 1
    fi

    ## the value format of ALL_SHARDS_ADVERTISED_PORT is "shard-98x@falkordb-shard-98x-falkordb-advertised-0:32024,falkordb-shard-98x-falkordb-advertised-1:31318.shard-cq7@falkordb-shard-cq7-falkordb-advertised-0:31828,falkordb-shard-cq7-falkordb-advertised-1:32000"
    local old_ifs="$IFS"
    IFS='.'
    set -f
    local shards
    read -ra shards <<< "$ALL_SHARDS_ADVERTISED_PORT"
    set +f
    IFS="$old_ifs"

    local shard
    for shard in "${shards[@]}"; do
      local shard_name
      shard_name=$(echo "$shard" | cut -d'@' -f1)

      # skip if pod doesn't belong to current shard
      if ! echo "$pod_name" | grep -q "$shard_name"; then
        continue
      fi

      # shard_advertised_infos like "falkordb-shard-98x-falkordb-advertised-0:32024,falkordb-shard-98x-falkordb-advertised-1:31318"
      local old_ifs="$IFS"
      IFS=','
      set -f
      local shard_advertised_infos
      read -ra shard_advertised_infos <<< "$(echo "$shard" | cut -d'@' -f2)"
      set +f
      IFS="$old_ifs"

      local shard_advertised_info
      for shard_advertised_info in "${shard_advertised_infos[@]}"; do
        local shard_advertised_svc
        local shard_advertised_port
        local shard_advertised_svc_ordinal

        shard_advertised_svc=$(echo "$shard_advertised_info" | cut -d':' -f1)
        shard_advertised_port=$(echo "$shard_advertised_info" | cut -d':' -f2)
        shard_advertised_svc_ordinal=$(extract_obj_ordinal "$shard_advertised_svc")

        if [ "$pod_name_ordinal" = "$shard_advertised_svc_ordinal" ]; then
          lb_host=$(extract_lb_host_by_svc_name "${shard_advertised_svc}")
          if [ -n "$lb_host" ]; then
            echo "Found load balancer host for svcName '$shard_advertised_svc', value is '$lb_host'."
            pod_host_ip="$lb_host"
            shard_advertised_port="${SERVICE_PORT:-6379}"
          fi
          categorize_node_maps "$pod_name" "$pod_host_ip" "$shard_advertised_port" "$is_primary"
          return 0
        fi
      done
    done
    return 0
  }

  # Initialize node with host network configuration
  initialize_host_network_node() {
    local pod_fqdn="$1"
    local is_primary="$2"
    local pod_name=${pod_fqdn%%.*}

    local pod_host_ip
    local service_port
    service_port=$(get_pod_service_port_by_network_mode "${pod_name}") || {
      echo "Failed to get service port for pod: $pod_name" >&2
      return 1
    }
    pod_host_ip=$(redis_config_get "$pod_fqdn" "$service_port" "$REDIS_DEFAULT_PASSWORD" "config get cluster-announce-ip" | sed -n '2p') || {
      echo "Failed to get host IP for pod: $pod_name" >&2
      return 1
    }
    if is_empty "$pod_host_ip"; then
      echo "Failed to get host IP for pod: $pod_name" >&2
      return 1
    fi

    categorize_node_maps "$pod_name" "$pod_host_ip" "$service_port" "$is_primary"
    return 0
  }

  # Initialize node with default network configuration
  initialize_default_network_node() {
    local pod_fqdn="$1"
    local is_primary="$2"
    local pod_name=${pod_fqdn%%.*}

    local service_port
    service_port=$(get_pod_service_port_by_network_mode "${pod_name}") || {
      echo "Failed to get service_port for pod: $pod_name" >&2
      return 1
    }

    if is_empty "$pod_fqdn"; then
      echo "Failed to get pod $pod_name fqdn from list: $ALL_SHARDS_POD_FQDN_LIST_COMBINED" >&2
      return 1
    fi

    categorize_node_maps "$pod_name" "$pod_fqdn" "$service_port" "$is_primary"
    return 0
  }

  # determine cluster network mode
  local network_mode="default"
  if ! is_empty "$ALL_SHARDS_ADVERTISED_PORT"; then
    network_mode="advertised_svc"
  elif ! is_empty "$REDIS_CLUSTER_ALL_SHARDS_HOST_NETWORK_PORT"; then
    network_mode="host_network"
  fi

  # get and validate the min lexicographical pod name and ordinal
  local min_lexicographical_pod_name
  local min_lexicographical_pod_ordinal
  min_lexicographical_pod_name=$(min_lexicographical_order_pod "$ALL_SHARDS_POD_NAME_LIST_COMBINED")
  min_lexicographical_pod_ordinal=$(extract_obj_ordinal "$min_lexicographical_pod_name")
  if is_empty "$min_lexicographical_pod_ordinal"; then
    echo "Failed to get the ordinal of the min lexicographical pod $min_lexicographical_pod_name in gen_initialize_redis_cluster_node" >&2
    return 1
  fi

  local pod_name
  local pod_fqdn
  for pod_fqdn in $(echo "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" | tr ',' ' '); do
    local pod_name_ordinal
    pod_name=${pod_fqdn%%.*}
    pod_name_ordinal=$(extract_obj_ordinal "$pod_name") || continue

    # skip pods based on primary/secondary role
    if ! should_process_pod "$is_primary" "$pod_name_ordinal" "$min_lexicographical_pod_ordinal"; then
      continue
    fi
    # initialize pod based on network mode
    case "$network_mode" in
      "advertised_svc")
        initialize_advertised_svc_node "$pod_fqdn" "$pod_name_ordinal" "$is_primary" || return 1
        ;;
      "host_network")
        initialize_host_network_node "$pod_fqdn" "$is_primary" || return 1
        ;;
      "default")
        initialize_default_network_node "$pod_fqdn" "$is_primary" || return 1
        ;;
    esac
  done
  return 0
}

gen_initialize_redis_cluster_primary_node() {
  gen_initialize_redis_cluster_node "true"
}

gen_initialize_redis_cluster_secondary_nodes() {
  gen_initialize_redis_cluster_node "false"
}

populate_pod_ip_name_list() {
  # This function populates KB_CLUSTER_POD_IP_LIST and KB_CLUSTER_POD_NAME_LIST
  # by retrieving all shard pod FQDNs and resolving them to IPs via getent hosts
  # 
  # Additionally, it populates KB_CLUSTER_COMPONENT_POD_NAME_LIST and KB_CLUSTER_COMPONENT_POD_HOST_IP_LIST
  # by resolving all pods in the current component (via the component-specific FQDN environment variable).
  #
  # It exports:
  #   KB_CLUSTER_POD_IP_LIST - comma-separated list of ALL pod IPs (all components/shards in cluster)
  #   KB_CLUSTER_POD_NAME_LIST - comma-separated list of ALL pod names (all components/shards in cluster)
  #   KB_CLUSTER_POD_HOST_IP_LIST - comma-separated list of ALL pod IPs (aligned with KB_CLUSTER_POD_NAME_LIST)
  #   KB_CLUSTER_COMPONENT_POD_NAME_LIST - comma-separated list of ALL pods in current component
  #   KB_CLUSTER_COMPONENT_POD_HOST_IP_LIST - comma-separated list of ALL pod IPs in current component
  #
  # Returns:
  #   0 if successful (even with partial failures)
  #   1 if unable to get pod FQDNs

  local pod_fqdns
  local pod_ips=()
  local pod_names=()
  local component_pod_names=()
  local component_pod_ips=()
  local pod_name
  local pod_ip

  # Get all shard pod FQDNs
  if ! pod_fqdns=$(get_all_shards_pod_fqdns); then
    echo "Error: Failed to get all shard pod FQDNs" >&2
    return 1
  fi

  # Handle empty FQDN list
  if [[ -z "$pod_fqdns" ]]; then
    echo "Error: Failed to get all shard pod FQDNs" >&2
    return 1
  fi

  # Resolve each FQDN to IP
  while IFS=',' read -r pod_fqdn; do
    # Extract pod name from FQDN (first part before the dot)
    pod_name="${pod_fqdn%%.*}"

    # Resolve FQDN to IP via getent hosts, get the first IP (IPv4)
    local getent_output
    getent_output=$(getent hosts "$pod_fqdn" 2>&1)
    pod_ip=$(echo "$getent_output" | awk '{print $1; exit}')

    # Skip pods that cannot be resolved
    if [[ -z "$pod_ip" ]]; then
      echo "Warning: Failed to resolve IP for pod FQDN: $pod_fqdn (getent output: $getent_output)" >&2
      continue
    fi

    pod_ips+=("$pod_ip")
    pod_names+=("$pod_name")
  done <<< "$(echo "$pod_fqdns" | tr ',' '\n')"

  # Export all pods (across all components/shards in cluster) as comma-separated values
  export KB_CLUSTER_POD_IP_LIST=$(IFS=,; echo "${pod_ips[*]}")
  export KB_CLUSTER_POD_NAME_LIST=$(IFS=,; echo "${pod_names[*]}")
  # Keep host IP list aligned with resolved pod IPs for downstream consumers
  export KB_CLUSTER_POD_HOST_IP_LIST="$KB_CLUSTER_POD_IP_LIST"

  # Export component-specific pods if CURRENT_SHARD_COMPONENT_NAME is set
  # Use the component-specific FQDN environment variable via CURRENT_SHARD_COMPONENT_SHORT_NAME
  # e.g., for CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-gds", use ALL_SHARDS_POD_FQDN_LIST_SHARD_GDS
  if [[ -n "$CURRENT_SHARD_COMPONENT_NAME" ]] && [[ -n "$CURRENT_SHARD_COMPONENT_SHORT_NAME" ]]; then
    # Extract the suffix after "shard-" from the short name
    # For "shard-gds", extract "gds"
    local shard_suffix
    shard_suffix="${CURRENT_SHARD_COMPONENT_SHORT_NAME##*shard-}"
    
    # Convert to uppercase for env var name
    local component_var_suffix
    component_var_suffix=$(echo "$shard_suffix" | tr '[:lower:]' '[:upper:]')
    
    local component_fqdn_var_name="ALL_SHARDS_POD_FQDN_LIST_SHARD_${component_var_suffix}"
    local component_pod_fqdns="${!component_fqdn_var_name}"

    if [[ -n "$component_pod_fqdns" ]]; then
      # Resolve component pod FQDNs to IPs
      while IFS=',' read -r pod_fqdn; do
        # Extract pod name from FQDN (first part before the dot)
        pod_name="${pod_fqdn%%.*}"

        # Resolve FQDN to IP via getent hosts, get the first IP (IPv4)
        local getent_output
        getent_output=$(getent hosts "$pod_fqdn" 2>&1)
        pod_ip=$(echo "$getent_output" | awk '{print $1; exit}')

        # Skip pods that cannot be resolved
        if [[ -z "$pod_ip" ]]; then
          echo "Warning: Failed to resolve IP for component pod FQDN: $pod_fqdn (getent output: $getent_output)" >&2
          continue
        fi

        component_pod_names+=("$pod_name")
        component_pod_ips+=("$pod_ip")
      done <<< "$(echo "$component_pod_fqdns" | tr ',' '\n')"

      # Export component-specific pods if any were found
      if [[ ${#component_pod_names[@]} -gt 0 ]]; then
        export KB_CLUSTER_COMPONENT_POD_NAME_LIST=$(IFS=,; echo "${component_pod_names[*]}")
        export KB_CLUSTER_COMPONENT_POD_HOST_IP_LIST=$(IFS=,; echo "${component_pod_ips[*]}")
      fi
    fi
  fi

  return 0
}

initialize_redis_cluster() {
  if is_empty "$ALL_SHARDS_POD_NAME_LIST_COMBINED" || is_empty "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"; then
    echo "Error: Required environment variable ALL_SHARDS_POD_NAME_LIST_COMBINED and ALL_SHARDS_POD_FQDN_LIST_COMBINED are not set when initializing redis cluster" >&2
    return 1
  fi

  # generate primary and secondary nodes
  gen_initialize_redis_cluster_primary_node
  gen_initialize_redis_cluster_secondary_nodes

  if [ ${#initialize_redis_cluster_primary_nodes[@]} -eq 0 ] || [ ${#initialize_redis_cluster_primary_nodes[@]} -lt 3 ]; then
    echo "Failed to get primary nodes or the primary nodes count is less than 3" >&2
    return 1
  fi

  # check all the primary nodes are ready
  local primary_nodes=""
  local primary_node_list=()
  for pod_name in "${!initialize_redis_cluster_primary_nodes[@]}"; do
    primary_nodes+="${initialize_redis_cluster_primary_nodes[$pod_name]} "
    primary_node_list+=("${initialize_redis_cluster_primary_nodes[$pod_name]}")
  done
  if ! check_initialize_nodes_ready "${primary_node_list[@]}"; then
    echo "Primary nodes health check failed" >&2
    return 1
  fi

  # check all the secondary nodes are ready
  if [ ${#initialize_redis_cluster_secondary_nodes[@]} -gt 0 ]; then
    secondary_node_list=()
    for pod_name in "${!initialize_redis_cluster_secondary_nodes[@]}"; do
      secondary_node_list+=("${initialize_redis_cluster_secondary_nodes[$pod_name]}")
    done
    if ! check_initialize_nodes_ready "${secondary_node_list[@]}"; then
      echo "Secondary nodes health check failed" >&2
      return 1
    fi
  fi

  # initialize all the primary nodes
  if create_redis_cluster "$primary_nodes"; then
    echo "FalkorDB cluster initialized primary nodes successfully, cluster nodes: $primary_nodes"
  else
    echo "Failed to create falkordb cluster when initializing" >&2
    return 1
  fi

  # get the first primary node to check the cluster
  first_primary_node=$(echo "$primary_nodes" | awk '{print $1}')
  if check_slots_covered "$first_primary_node" "$SERVICE_PORT"; then
    echo "FalkorDB cluster check primary nodes slots covered successfully."
  else
    echo "Failed to create falkordb cluster when checking slots covered" >&2
    return 1
  fi

  # initialize all the secondary nodes
  if [ ${#initialize_redis_cluster_secondary_nodes[@]} -eq 0 ]; then
    echo "No secondary nodes to initialize"
    return 0
  fi

  all_secondaries_ready=true
  for secondary_pod_name in "${!initialize_redis_cluster_secondary_nodes[@]}"; do
    secondary_endpoint_with_port=${initialize_redis_cluster_secondary_nodes["$secondary_pod_name"]}
    # shellcheck disable=SC2001
    mapping_primary_pod_name=$(echo "$secondary_pod_name" | sed 's/-[0-9]*$/-0/')
    mapping_primary_endpoint_with_port=${initialize_pod_name_to_advertise_host_port_map["$mapping_primary_pod_name"]}
    if is_empty "$mapping_primary_endpoint_with_port"; then
      echo "Failed to find the mapping primary node for secondary node: $secondary_pod_name" >&2
      return 1
    fi
    mapping_primary_endpoint=$(echo "$mapping_primary_endpoint_with_port" | cut -d':' -f1)
    mapping_primary_port=$(echo "$mapping_primary_endpoint_with_port" | cut -d':' -f2)
    mapping_primary_cluster_id=$(get_cluster_id "$mapping_primary_endpoint" "$mapping_primary_port")
    echo "mapping_primary_fqdn: $mapping_primary_endpoint, mapping_primary_endpoint_with_port: $mapping_primary_endpoint_with_port, mapping_primary_cluster_id: $mapping_primary_cluster_id"
    if is_empty "$mapping_primary_cluster_id"; then
      echo "Failed to get the cluster id from cluster nodes of the mapping primary node: $mapping_primary_endpoint_with_port" >&2
      return 1
    fi
    replicated_output=$(secondary_replicated_to_primary "$secondary_endpoint_with_port" "$mapping_primary_endpoint_with_port" "$mapping_primary_cluster_id")
    status=$?
    if [ $status -ne 0 ] ; then
      echo "Failed to initialize the secondary node $secondary_pod_name, secondary replicated output: $replicated_output" >&2
      return 1
    fi
    echo "FalkorDB cluster initialized secondary node $secondary_pod_name successfully"
    # waiting for all nodes sync the information
    sleep_when_ut_mode_false 5

    # verify secondary node is already in all primary nodes
    if ! verify_secondary_in_all_primaries "$secondary_pod_name" "${primary_node_list[@]}"; then
      echo "Failed to verify secondary node $secondary_pod_name in all primary nodes" >&2
      all_secondaries_ready=false
      continue
    fi
    echo "Secondary node $secondary_pod_name successfully joined the cluster and verified in all primaries"
  done

  if [ "$all_secondaries_ready" = false ]; then
    echo "Failed to initialize all secondary nodes" >&2
    return 1
  fi
  echo "FalkorDB cluster initialized all secondary nodes successfully"
  return 0
}

verify_secondary_in_all_primaries() {
  local secondary_pod_name="$1"
  local primary_nodes=("$@")
  # Skip the first argument
  shift
  for primary_node in "$@"; do
    local primary_host primary_port
    primary_host=$(echo "$primary_node" | cut -d':' -f1)
    primary_port=$(echo "$primary_node" | cut -d':' -f2)
    retry_count=0
    while ! check_node_in_cluster "$primary_host" "$primary_port" "$secondary_pod_name" && [ $retry_count -lt 30 ]; do
      sleep_when_ut_mode_false 3
      ((retry_count++))
    done
    # shellcheck disable=SC2086
    if [ $retry_count -eq 30 ]; then
      echo "Secondary node $secondary_pod_name not found in primary $primary_node after retry" >&2
      return 1
    fi
  done
  return 0
}

check_current_shard_other_nodes_are_joined() {
  local current_primary_host="$1"
  local service_port="$2"
  cluster_nodes_info=$(get_cluster_nodes_info "$current_primary_host" "$service_port")
  for secondary_pod_name in "${!scale_out_shard_default_other_nodes[@]}"; do
    if ! contains "$cluster_nodes_info" "$secondary_pod_name"; then
      echo "Secondary node $secondary_pod_name not found in primary $current_primary_host, need to joined" >&2
      return 1
    fi
  done
  return 0
}

## shards that each formed a cluster of their own all report cluster_state:ok and full
## slot coverage, so check that the node's cluster has a live member of every other
## shard. A failed, unreachable or half-met entry does not count: it is what a cluster
## keeps of a shard whose nodes left for a cluster of their own. A shard whose nodes have
## not joined any cluster yet (a shard being created alongside the current one) holds
## nothing that could be lost, and it joins by itself, so it is not waited for.
check_cluster_knows_other_shards() {
  local cluster_node="$1"
  local cluster_node_port="$2"
  local cluster_nodes_info
  local live_nodes
  local i
  local shard
  local comp
  local comp_found
  local own_shard
  local live_other_shards=0
  local -A shard_pod_indexes=()
  local missing_shards=()
  if ! cluster_nodes_info=$(get_cluster_nodes_info "$cluster_node" "$cluster_node_port") || is_empty "$cluster_nodes_info"; then
    echo "Failed to get cluster nodes info in check_cluster_knows_other_shards" >&2
    return 1
  fi
  # field 8 is the link state
  live_nodes=$(echo "$cluster_nodes_info" | awk '$3 !~ /fail|handshake|noaddr/ && $8 == "connected"')
  for i in "${!other_undeleted_component_pod_names[@]}"; do
    shard="${other_undeleted_component_pod_names[$i]%-*}"
    shard_pod_indexes[$shard]+="$i "
  done
  # a shard that should exist but has no pod listed has no usable member either
  for comp in "${other_undeleted_components[@]}"; do
    comp_found=false
    for shard in "${!shard_pod_indexes[@]}"; do
      if [[ "$shard" == *"$comp" ]]; then
        comp_found=true
      fi
    done
    if [ "$comp_found" = false ]; then
      missing_shards+=("$comp")
    fi
  done
  # the shard of the node being asked, which knows itself whatever its cluster is
  own_shard="${cluster_node%%.*}"
  own_shard="${own_shard%-*}"
  for shard in "${!shard_pod_indexes[@]}"; do
    if contains "$live_nodes" "$shard-"; then
      if [ "$shard" != "$own_shard" ]; then
        live_other_shards=$((live_other_shards + 1))
      fi
      continue
    fi
    if shard_has_not_joined_any_cluster "${shard_pod_indexes[$shard]}"; then
      # stderr: callers capture the output of functions that call this one
      echo "shard $shard has not joined any cluster yet, not waiting for it" >&2
      continue
    fi
    missing_shards+=("$shard")
  done
  if [ ${#missing_shards[@]} -gt 0 ]; then
    echo "The cluster of $cluster_node does not know the shards: ${missing_shards[*]}" >&2
    return 1
  fi
  # not waiting for shards that joined nothing must not let a lone node pass: if no other
  # shard is live in its cluster, it is not a formed cluster, and `--cluster fix` would hand
  # it every slot
  for shard in "${!shard_pod_indexes[@]}"; do
    if [ "$shard" != "$own_shard" ] && [ "$live_other_shards" -eq 0 ]; then
      echo "The cluster of $cluster_node has no live member of any other shard" >&2
      return 1
    fi
  done
  return 0
}

## usage: shard_has_not_joined_any_cluster "<index> <index> ..."
## succeeds when every pod of a shard (given by its indexes in the other_undeleted_*
## arrays) answers as a node that knows only itself and serves no slot; a pod that does
## not answer could be anything, so it fails the check
shard_has_not_joined_any_cluster() {
  local index
  local node
  local cluster_info
  local known_nodes
  local slots_assigned
  for index in $1; do
    node="${other_undeleted_component_nodes[$index]}"
    cluster_info=$(get_cluster_info "${node%%:*}" "${node##*:}")
    known_nodes=$(echo "$cluster_info" | awk -F: '/cluster_known_nodes/{print $2}' | tr -d '[:space:]')
    slots_assigned=$(echo "$cluster_info" | awk -F: '/cluster_slots_assigned/{print $2}' | tr -d '[:space:]')
    if [ "$known_nodes" != "1" ] || [ "$slots_assigned" != "0" ]; then
      return 1
    fi
  done
  return 0
}

## prints the first node of the other shards that is in a cluster with every other shard;
## other_undeleted_component_nodes[0] may be a node that has not joined anything yet
find_formed_cluster_node() {
  local node
  for node in "${other_undeleted_component_nodes[@]}"; do
    if check_cluster_knows_other_shards "${node%%:*}" "${node##*:}" >/dev/null; then
      echo "$node"
      return 0
    fi
  done
  return 1
}

## the share of the 16384 slots each shard should own once scaled out; fails when
## the current shard's pods cannot be counted
scale_out_slots_per_shard() {
  local current_comp_pod_count
  local all_comp_pod_count
  current_comp_pod_count=$(echo "$CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE" | tr ',' '\n' | grep -c "^$CURRENT_SHARD_COMPONENT_NAME-")
  all_comp_pod_count=$(echo "$ALL_SHARDS_POD_NAME_LIST_COMBINED" | tr ',' '\n' | grep -c ".*")
  if [ "$current_comp_pod_count" -eq 0 ] || [ "$all_comp_pod_count" -lt "$current_comp_pod_count" ]; then
    return 1
  fi
  echo $((16384 / (all_comp_pod_count / current_comp_pod_count)))
}

scale_out_redis_cluster_shard() {
  if is_empty "$CURRENT_SHARD_COMPONENT_SHORT_NAME" || is_empty "$ALL_SHARDS_POD_NAME_LIST_COMBINED" || is_empty "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" || is_empty "$CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE" || is_empty "$CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE"; then
    echo "Error: Required environment variable CURRENT_SHARD_COMPONENT_SHORT_NAME, ALL_SHARDS_POD_NAME_LIST_COMBINED, ALL_SHARDS_POD_FQDN_LIST_COMBINED, CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE and CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE are not set when scale out redis cluster shard" >&2
    return 1
  fi

  init_other_components_and_pods_info "$CURRENT_SHARD_COMPONENT_SHORT_NAME" "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" "$ALL_SHARDS_COMPONENT_LIST" "$ALL_SHARDS_DELETING_COMPONENT_LIST" "$ALL_SHARDS_UNDELETED_COMPONENT_LIST"
  if init_current_comp_default_nodes_for_scale_out; then
    echo "FalkorDB cluster scale out shard default primary and secondary nodes successfully"
  else
    echo "Failed to initialize the default primary and secondary nodes for scale out" >&2
    return 1
  fi

  # never reshard onto an unstable cluster: repair it first and let the next retry proceed
  if [ ${#other_undeleted_component_nodes[@]} -gt 0 ]; then
    local formed_cluster_node
    if ! formed_cluster_node=$(find_formed_cluster_node); then
      echo "No node of the other shards is in a cluster with every other shard yet, defer lifecycle action for retry." >&2
      return 1
    fi
    fix_unstable_cluster_and_defer "$formed_cluster_node" || return 1
  fi

  # check the current component shard whether is already scaled out
  if [ ${#scale_out_shard_default_primary_node[@]} -eq 0 ]; then
    echo "Failed to generate primary nodes when scaling out" >&2
    return 1
  fi
  primary_node_with_port=$(echo "${scale_out_shard_default_primary_node[*]}" | awk '{print $1}')
  primary_node_fqdn=$(echo "$primary_node_with_port" | awk -F ':' '{print $1}')
  primary_node_port=$(echo "$primary_node_with_port" | awk -F ':' '{print $2}')
  mapping_primary_cluster_id=$(get_cluster_id "$primary_node_fqdn" "$primary_node_port")
  local slots_per_shard
  slots_per_shard=$(scale_out_slots_per_shard) || slots_per_shard=""

  current_primary_joined=false
  if check_slots_covered "$primary_node_with_port" "$SERVICE_PORT"; then
    if ! check_cluster_knows_other_shards "$primary_node_fqdn" "$primary_node_port"; then
      echo "The current shard primary $primary_node_with_port serves a cluster without every other shard, the shards formed separate clusters" >&2
      return 1
    fi
    if check_current_shard_other_nodes_are_joined "$primary_node_fqdn" "$primary_node_port"; then
      ## slots covered cluster-wide and every node met is not enough: a retry after
      ## an interrupted reshard sees exactly that while this shard owns none or only
      ## part of its share, and returning here would leave it short with the Cluster
      ## reported ready
      local joined_slots
      joined_slots=$(count_node_slots "$primary_node_fqdn" "$primary_node_port" "$mapping_primary_cluster_id")
      if [ $? -eq 0 ] && [ -n "$slots_per_shard" ] && [ "${joined_slots:-0}" -ge "$slots_per_shard" ]; then
        echo "The current component shard is already scaled out, no need to scale out again."
        return 0
      fi
      echo "The current component shard has joined the cluster but owns ${joined_slots:-0} of its $slots_per_shard slots, continue to reshard."
    fi
    current_primary_joined=true
  fi

  # find the exist available node which is not in the current component
  available_node=$(find_exist_available_node)
  if is_empty "$available_node"; then
    echo "No exist available node found or cluster status is not ok" >&2
    return 1
  fi

  # add the primary node for the current shard
  if [ "$current_primary_joined" = false ]; then
    local scale_out_shard_default_primary
    for primary_pod_name in "${!scale_out_shard_default_primary_node[@]}"; do
      scale_out_shard_default_primary="${scale_out_shard_default_primary_node[$primary_pod_name]}"
      if scale_out_shard_primary_join_cluster "$scale_out_shard_default_primary" "$available_node"; then
        echo "FalkorDB cluster scale out shard primary node $primary_pod_name successfully"
      else
        echo "Failed to scale out shard primary node $primary_pod_name" >&2
        return 1
      fi
    done
  fi

  # waiting for all nodes sync the information
  sleep_when_ut_mode_false 5

  # add the secondary nodes to replicate the primary node
  local scale_out_shard_secondary_node
  for secondary_pod_name in "${!scale_out_shard_default_other_nodes[@]}"; do
    scale_out_shard_secondary_node="${scale_out_shard_default_other_nodes[$secondary_pod_name]}"
    echo "primary_node_with_port: $primary_node_with_port, primary_node_fqdn: $primary_node_fqdn, mapping_primary_cluster_id: $mapping_primary_cluster_id"
    if check_secondary_replicated_to_primary "$primary_node_fqdn" "$primary_node_port" "$secondary_pod_name" "$mapping_primary_cluster_id"; then
      echo "Secondary node $secondary_pod_name already joined the cluster, skip replicating to primary"
      continue
    fi
    if secondary_replicated_to_primary "$scale_out_shard_secondary_node" "$primary_node_with_port" "$mapping_primary_cluster_id"; then
      echo "FalkorDB cluster scale out shard secondary node $secondary_pod_name successfully"
    elif check_secondary_replicated_to_primary_with_retry "$primary_node_fqdn" "$primary_node_port" "$secondary_pod_name" "$mapping_primary_cluster_id"; then
      echo "Secondary node $secondary_pod_name already replicated to primary after add-node retry, treat as success"
    else
      echo "Failed to scale out shard secondary node $secondary_pod_name" >&2
      return 1
    fi
  done

  # do the reshard
  # TODO: optimize the number of reshard slots according to the cluster status
  local current_slots
  local remaining_slots
  if is_empty "$slots_per_shard"; then
    echo "Failed to compute the slots per shard for scale out reshard" >&2
    return 1
  fi
  # only move the slots this shard is still missing, otherwise a retry after a
  # partially completed reshard would move a second full share of slots
  current_slots=$(count_node_slots "$primary_node_fqdn" "$primary_node_port" "$mapping_primary_cluster_id")
  status=$?
  if [ $status -ne 0 ]; then
    echo "Failed to count current shard primary slots before scale out reshard" >&2
    return 1
  fi
  remaining_slots=$((slots_per_shard - current_slots))
  if [ "$remaining_slots" -le 0 ]; then
    if check_slots_covered "$primary_node_with_port" "$SERVICE_PORT"; then
      echo "FalkorDB cluster scale out shard already owns $current_slots slots and cluster is stable"
      return 0
    fi
    fix_unstable_cluster_and_defer "$primary_node_with_port" || return 1
  fi

  if scale_out_shard_reshard "$primary_node_with_port" "$mapping_primary_cluster_id" "$remaining_slots"; then
    echo "FalkorDB cluster scale out shard reshard successfully"
  else
    echo "Failed to scale out shard reshard" >&2
    return 1
  fi

  # TODO: rebalance the cluster
  return 0
}

sync_acl_for_redis_cluster_shard() {
  echo "Sync ACL rules for redis cluster shard..."
  set +ex
  redis_base_cmd="redis-cli $REDIS_CLI_TLS_CMD -p $SERVICE_PORT -a $REDIS_DEFAULT_PASSWORD"
  if [ -z "$REDIS_DEFAULT_PASSWORD" ]; then
     redis_base_cmd="redis-cli $REDIS_CLI_TLS_CMD -p $SERVICE_PORT"
  fi
  is_ok=false
  acl_list=""
  # 1. get acl list from other pods
  for pod_fqdn in $(echo "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" | tr ',' ' '); do
    pod_name=${pod_fqdn%%.*}
    pod_service_port=$(get_pod_service_port_by_network_mode "$pod_name")
    cluster_info=$(get_cluster_info_with_retry "$pod_fqdn" "$pod_service_port")
    status=$?
    if [ $status -ne 0 ]; then
      continue
    fi
    cluster_state=$(echo "$cluster_info" | awk -F: '/cluster_state/{print $2}' | tr -d '[:space:]')
    # Only a pod that explicitly reports cluster_state "ok" is a trusted ACL
    # source. An empty state means it could not be read, not that it is fine.
    if equals "$cluster_state" "ok"; then
       # A failed ACL LIST must not pass for "no ACL rules to sync"; try the
       # next pod instead. redis-cli exits 0 on an error reply (NOAUTH,
       # NOPERM, ...), so also reject output that is not all "user" rules.
       if ! acl_list=$($redis_base_cmd -h "$pod_fqdn" -p "$pod_service_port" ACL LIST) \
          || echo "$acl_list" | grep -qv -e '^user ' -e '^$'; then
         acl_list=""
         continue
       fi
       is_ok=true
       break
    fi
  done

  if [ "$is_ok" = false ]; then
      echo "Failed to get ACL LIST from other shard pods" >&2
      exit 1
  fi

  if [ -z "$acl_list" ]; then
      echo "No ACL rules found in other pods, skip synchronization" >&2
      return
  fi
  # 2. apply acl list to current shard pods
  set -e
  while IFS= read -r user_rule; do
      [[ -z "$user_rule" ]] && continue

      if [[ "$user_rule" =~ ^user[[:space:]]+([^[:space:]]+) ]]; then
          username="${BASH_REMATCH[1]}"
      else
        # skip invalid user rule
        continue
      fi

      if [[ "$username" == "default" ]]; then
          continue
      fi
      rule_part="${user_rule#user $username }"
      for pod_fqdn in $(echo "$CURRENT_SHARD_POD_FQDN_LIST" | tr ',' '\n'); do
         $redis_base_cmd -h $pod_fqdn ACL SETUSER "$username" $rule_part >&2
         $redis_base_cmd -h $pod_fqdn ACL save >&2
      done
  done <<< "$acl_list"
  set_xtrace_when_ut_mode_false
}

## Finish a scale-in that an earlier attempt left part-way: the shard was
## rebalanced to zero slots and some of its nodes were already deleted. Each of
## the shard's pods is asked for its own node id, so the check does not depend on
## how the cluster lists it. A pod whose id the cluster no longer knows is done;
## one it still knows is deleted, but only if none of them owns or is moving a
## slot. Anything that cannot be verified refuses, and the action retries.
scale_in_resume_partial_drain() {
  local available_node="$1"
  local available_node_host="${available_node%:*}"
  local available_node_port="${available_node##*:}"
  local cluster_nodes_view
  if ! cluster_nodes_view=$(get_cluster_nodes_info "$available_node_host" "$available_node_port"); then
    echo "Failed to get cluster nodes info from $available_node when resuming scale in" >&2
    return 1
  fi
  ## get_cluster_nodes_info can return success with no output when redis-cli
  ## fails, and an empty view would make every pod look as if it had already
  ## left. A real answer always lists the node that gave it.
  if ! echo "$cluster_nodes_view" | awk '$3 ~ /(^|,)myself(,|$)/ { found = 1 } END { exit !found }'; then
    echo "Cluster nodes info from $available_node does not list the node itself; refusing to resume scale in." >&2
    return 1
  fi

  local pod_fqdn pod_name pod_port pod_node_id pod_node_line
  local remaining_node_ids=()
  for pod_fqdn in $(echo "$CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE" | tr ',' ' '); do
    pod_name="${pod_fqdn%%.*}"
    pod_port=$(get_pod_service_port_by_network_mode "$pod_name")
    pod_node_id=$(get_cluster_id "$pod_fqdn" "$pod_port")
    if [ $? -ne 0 ] || is_empty "$pod_node_id"; then
      echo "Cannot read the node id of $pod_fqdn; refusing to resume scale in of shard $CURRENT_SHARD_COMPONENT_NAME." >&2
      return 1
    fi
    pod_node_line=$(echo "$cluster_nodes_view" | awk -v id="$pod_node_id" '$1 == id')
    if is_empty "$pod_node_line"; then
      echo "$pod_name ($pod_node_id) has already left the cluster"
      continue
    fi
    ## fields after the 8th are the slots the node owns or is migrating
    if [ "$(echo "$pod_node_line" | awk '{print NF}')" -gt 8 ]; then
      echo "$pod_name ($pod_node_id) still owns or is moving slots; refusing to scale in shard $CURRENT_SHARD_COMPONENT_NAME without evacuating it." >&2
      return 1
    fi
    remaining_node_ids+=("$pod_node_id")
  done

  local node_id
  for node_id in "${remaining_node_ids[@]}"; do
    if scale_in_shard_del_node "$available_node" "$node_id"; then
      echo "FalkorDB cluster scale in shard delete node $node_id successfully"
    else
      echo "Failed to delete the node $node_id from the cluster when resuming scale in" >&2
      return 1
    fi
  done
  return 0
}

scale_in_redis_cluster_shard() {
  if is_empty "$CURRENT_SHARD_COMPONENT_SHORT_NAME" || is_empty "$ALL_SHARDS_POD_NAME_LIST_COMBINED" || is_empty "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" || is_empty "$CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE" || is_empty "$CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE"; then
    echo "Error: Required environment variable CURRENT_SHARD_COMPONENT_SHORT_NAME, ALL_SHARDS_POD_NAME_LIST_COMBINED, ALL_SHARDS_POD_FQDN_LIST_COMBINED, CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE and CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE are not set when scale in redis cluster shard" >&2
    return 1
  fi

  # init information for the other components and pods
  init_other_components_and_pods_info "$CURRENT_SHARD_COMPONENT_SHORT_NAME" "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" "$ALL_SHARDS_COMPONENT_LIST" "$ALL_SHARDS_DELETING_COMPONENT_LIST" "$ALL_SHARDS_UNDELETED_COMPONENT_LIST"
  # never rebalance away from an unstable cluster: repair it first and let the next retry proceed
  if [ ${#other_undeleted_component_nodes[@]} -gt 0 ]; then
    local formed_cluster_node
    if ! formed_cluster_node=$(find_formed_cluster_node); then
      echo "No node of the other shards is in a cluster with every other shard yet, defer lifecycle action for retry." >&2
      return 1
    fi
    fix_unstable_cluster_and_defer "$formed_cluster_node" || return 1
  fi
  available_node=$(find_exist_available_node)
  if is_empty "$available_node"; then
    echo "No stable available FalkorDB Cluster node found before scaling in shard" >&2
    return 1
  fi
  available_node_fqdn=$(echo "$available_node" | awk -F ':' '{print $1}')
  available_node_port=$(echo "$available_node" | awk -F ':' '{print $2}')
  get_current_comp_nodes_for_scale_in "$available_node_fqdn" "$available_node_port"

  # Check if the number of shards in the cluster is less than 3 after scaling down.
  current_comp_pod_count=0
  for pod_name in $(echo "$CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE" | tr ',' ' '); do
    if [[ "$pod_name" == "$CURRENT_SHARD_COMPONENT_NAME"* ]]; then
      current_comp_pod_count=$((current_comp_pod_count + 1))
    fi
  done
  shard_count=$((${#other_undeleted_component_nodes[@]} / current_comp_pod_count))
  if [ $shard_count -lt 3 ]; then
    echo "The number of shards in the cluster is less than 3 after scaling in, please check." >&2
    return 1
  fi

  ## The drain rebalances these nodes to zero slots and then del-node resets them.
  ## Selecting a node of another shard silently takes that shard out of the
  ## cluster, so never drain more nodes than this shard has pods.
  local selected_node_count=$((${#current_comp_primary_node[@]} + ${#current_comp_other_nodes[@]}))
  if [ "$selected_node_count" -gt "$current_comp_pod_count" ]; then
    echo "Selected $selected_node_count cluster nodes (${#current_comp_primary_node[@]} primary) to drain but shard $CURRENT_SHARD_COMPONENT_NAME has $current_comp_pod_count pods (primary: ${current_comp_primary_node[*]}; others: ${current_comp_other_nodes[*]}); refusing to scale in." >&2
    return 1
  fi
  ## Fewer nodes, or no primary, is what a retry sees after an earlier attempt
  ## deleted some of them, but it is also what a missed primary looks like, and
  ## that one would leave its slots and keys to be lost with the shard. Only
  ## delete what is left once the shard's own pods prove nothing still owns slots.
  if [ "$selected_node_count" -ne "$current_comp_pod_count" ] || [ ${#current_comp_primary_node[@]} -eq 0 ]; then
    echo "Selected $selected_node_count cluster nodes (${#current_comp_primary_node[@]} primary) of the $current_comp_pod_count pods of shard $CURRENT_SHARD_COMPONENT_NAME; resuming a partial scale-in only if the shard is already evacuated."
    scale_in_resume_partial_drain "$available_node"
    return $?
  fi

  # set the current shard component slot to 0 by rebalance command
  for primary_node in "${current_comp_primary_node[@]}"; do
    primary_node_fqdn=$(echo "$primary_node" | awk -F ':' '{print $1}')
    primary_node_port=$(echo "$primary_node" | awk -F ':' '{print $2}')
    primary_node_cluster_id=$(get_cluster_id "$primary_node_fqdn" "$primary_node_port")
    if scale_in_shard_rebalance_to_zero "$primary_node" "$primary_node_cluster_id"; then
      echo "FalkorDB cluster scale in shard rebalance to zero successfully"
    else
      echo "Failed to rebalance the cluster for the current component when scaling in" >&2
      return 1
    fi
  done

  sleep_when_ut_mode_false 5

  # delete the current shard component nodes from the cluster
  for node_to_del in "${current_comp_primary_node[@]}" "${current_comp_other_nodes[@]}"; do
    node_to_del_fqdn=$(echo "$node_to_del" | awk -F ':' '{print $1}')
    node_to_del_port=$(echo "$node_to_del" | awk -F ':' '{print $2}')
    node_to_del_cluster_id=$(get_cluster_id "$node_to_del_fqdn" "$node_to_del_port")
    if scale_in_shard_del_node "$available_node" "$node_to_del_cluster_id"; then
      echo "FalkorDB cluster scale in shard delete node $node_to_del successfully"
    else
      echo "Failed to delete the node $node_to_del from the cluster when scaling in" >&2
      return 1
    fi
  done
  return 0
}

initialize_or_scale_out_redis_cluster() {
  # TODO: remove random sleep, it's a workaround for the multi components initialization parallelism issue
  sleep_random_second_when_ut_mode_false 10 1

  populate_pod_ip_name_list

  if is_empty "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" || is_empty "$ALL_SHARDS_POD_NAME_LIST_COMBINED"; then
    echo "Error: Required environment variable ALL_SHARDS_POD_FQDN_LIST_COMBINED and ALL_SHARDS_POD_NAME_LIST_COMBINED and SERVICE_PORT is not set." >&2
    return 1
  fi

  # if the cluster is not initialized, initialize it
  if ! check_cluster_initialized "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"; then
    echo "FalkorDB Cluster not initialized, initializing..."
    if initialize_redis_cluster; then
      echo "FalkorDB Cluster initialized successfully"
    else
      echo "Failed to initialize FalkorDB Cluster" >&2
      return 1
    fi
  else
    sync_acl_for_redis_cluster_shard
    echo "FalkorDB Cluster already initialized, scaling out the shard..."
    if scale_out_redis_cluster_shard; then
      echo "FalkorDB Cluster scale out shard successfully"
    else
      echo "Failed to scale out FalkorDB Cluster shard" >&2
      return 1
    fi
  fi
  return 0
}

# This is magic for shellspec ut framework.
# Sometime, functions are defined in a single shell script.
# You will want to test it. but you do not want to run the script.
# When included from shellspec, __SOURCED__ variable defined and script
# end here. The script path is assigned to the __SOURCED__ variable.
${__SOURCED__:+false} : || return 0

# main
if [ $# -eq 1 ]; then
  load_redis_cluster_common_utils
  init_environment
  case $1 in
  --help)
    echo "Usage: $0 [options]"
    echo "Options:"
    echo "  --help                show help information"
    echo "  --post-provision      initialize or scale out FalkorDB Cluster Shard"
    echo "  --pre-terminate       stop or scale in FalkorDB Cluster Shard"
    exit 0
    ;;
  --post-provision)
    if initialize_or_scale_out_redis_cluster; then
      echo "FalkorDB Cluster initialized or scale out shard successfully"
    else
      echo "Failed to initialize or scale out FalkorDB Cluster shard" >&2
      exit 1
    fi
    exit 0
    ;;
  --pre-terminate)
    if ! detect_scale_in_context; then
      echo "Current shard is not being scaled in, skipping the FalkorDB Cluster drain"
      exit 0
    fi
    if scale_in_redis_cluster_shard; then
      echo "FalkorDB Cluster scale in shard successfully"
    else
      echo "Failed to scale in FalkorDB Cluster shard" >&2
      exit 1
    fi
    exit 0
    ;;
  *)
    echo "Error: invalid option '$1'"
    exit 1
    ;;
  esac
fi
