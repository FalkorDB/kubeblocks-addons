# shellcheck shell=bash
# shellcheck disable=SC2034

# validate_shell_type_and_version defined in shellspec/spec_helper.sh used to validate the expected shell type and version this script needs to run.
if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "redis_cluster_common_spec.sh skip cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

# The unit test needs to rely on the common library functions defined in kblib.
# Therefore, we first dynamically generate the required common library files from the kblib library chart.
common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "FalkorDB Cluster Common Bash Script Tests"
  # load the scripts to be tested and dependencies
  Include $common_library_file
  Include ../falkordb-cluster-scripts/falkordb-cluster-common.sh

  init() {
    # set ut_mode to true to hack control flow in the script
    ut_mode="true"
  }
  BeforeAll "init"

  cleanup() {
    rm -f $common_library_file;
  }
  AfterAll 'cleanup'

  Describe "get_all_shards_components()"
    Context "when ALL_SHARDS_COMPONENT_SHORT_NAMES is not set"
      It "returns 1 when ALL_SHARDS_COMPONENT_SHORT_NAMES is not set"
        When call get_all_shards_components
        The status should be failure
        The stderr should include "Error: Required environment variable ALL_SHARDS_COMPONENT_SHORT_NAMES is not set."
      End
    End

    Context "when ALL_SHARDS_COMPONENT_SHORT_NAMES is set"
      setup() {
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="shard-98x:shard-98x,shard-cq7:shard-cq7,shard-hy7:shard-hy7"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_COMPONENT_SHORT_NAMES
      }
      After "un_setup"

      It "returns all shard components"
        When call get_all_shards_components
        The status should be success
        The output should eq "shard-98x,shard-cq7,shard-hy7"
      End
    End
  End

  Describe "get_all_shards_pods()"
    setup() {
      export ALL_SHARDS_POD_NAME_LIST_SHARD_98X="falkordb-shard-98x-0,falkordb-shard-98x-1"
      export ALL_SHARDS_POD_NAME_LIST_SHARD_CQ7="falkordb-shard-cq7-0,falkordb-shard-cq7-1"
      export ALL_SHARDS_POD_NAME_LIST_SHARD_HY7="falkordb-shard-hy7-0,falkordb-shard-hy7-1"
    }
    Before "setup"

    un_setup() {
      unset ALL_SHARDS_POD_NAME_LIST_SHARD_98X
      unset ALL_SHARDS_POD_NAME_LIST_SHARD_CQ7
      unset ALL_SHARDS_POD_NAME_LIST_SHARD_HY7
    }
    After "un_setup"

    It "returns all shard pods"
      When call get_all_shards_pods
      The status should be success
      The output should eq "falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-cq7-0,falkordb-shard-cq7-1,falkordb-shard-hy7-0,falkordb-shard-hy7-1"
    End
  End

  Describe "get_all_shards_pod_fqdns()"
    setup() {
      export ALL_SHARDS_POD_FQDN_LIST_SHARD_98X="falkordb-shard-98x-0.falkordb-shard-98x-headless.default.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.default.cluster.local"
      export ALL_SHARDS_POD_FQDN_LIST_SHARD_CQ7="falkordb-shard-cq7-0.falkordb-shard-cq7-headless.default.cluster.local,falkordb-shard-cq7-1.falkordb-shard-cq7-headless.default.cluster.local"
      export ALL_SHARDS_POD_FQDN_LIST_SHARD_HY7="falkordb-shard-hy7-0.falkordb-shard-hy7-headless.default.cluster.local,falkordb-shard-hy7-1.falkordb-shard-hy7-headless.default.cluster.local"
    }
    Before "setup"

    un_setup() {
      unset ALL_SHARDS_POD_FQDN_LIST_SHARD_98X
      unset ALL_SHARDS_POD_FQDN_LIST_SHARD_CQ7
      unset ALL_SHARDS_POD_FQDN_LIST_SHARD_HY7
    }
    After "un_setup"

    It "returns all shard pod FQDNs"
      When call get_all_shards_pod_fqdns
      The status should be success
      The output should eq "falkordb-shard-98x-0.falkordb-shard-98x-headless.default.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.default.cluster.local,falkordb-shard-cq7-0.falkordb-shard-cq7-headless.default.cluster.local,falkordb-shard-cq7-1.falkordb-shard-cq7-headless.default.cluster.local,falkordb-shard-hy7-0.falkordb-shard-hy7-headless.default.cluster.local,falkordb-shard-hy7-1.falkordb-shard-hy7-headless.default.cluster.local"
    End
  End

  Describe "parse_advertised_svc_and_port()"
    It "parses advertised port from pod name and advertised ports"
      When call parse_advertised_svc_and_port "falkordb-shard-98x-0" "falkordb-shard-98x-advertised-0:6379,falkordb-shard-98x-advertised-1:6380"
      The status should be success
      The output should eq "6379"
    End

    It "returns 1 when advertised port not found"
      When call parse_advertised_svc_and_port "falkordb-shard-98x-2" "falkordb-shard-98x-advertised-0:6379,falkordb-shard-98x-advertised-1:6380"
      The status should be failure
    End
  End

  Describe "get_cluster_nodes_info()"
    # the status used to be read after set_xtrace_when_ut_mode_false, so it was
    # that helper's, which is 0 whatever redis-cli returned
    It "returns the output when redis-cli succeeds"
      redis-cli() {
        echo "node1 172.0.0.1:6379@16379 myself,master - 0 1 1 connected 0-16383"
        return 0
      }

      When call get_cluster_nodes_info "172.0.0.1" "6379"
      The status should be success
      The output should eq "node1 172.0.0.1:6379@16379 myself,master - 0 1 1 connected 0-16383"
    End

    It "returns 1 when redis-cli fails even though the xtrace helper succeeds"
      redis-cli() {
        return 1
      }
      # in production this helper runs `set -x`, which succeeds
      set_xtrace_when_ut_mode_false() {
        return 0
      }

      When call get_cluster_nodes_info "172.0.0.1" "6379"
      The status should be failure
      The output should eq ""
      The stderr should include "Failed to execute the get cluster nodes info command"
    End
  End

  Describe "get_cluster_info()"
    It "returns 1 when redis-cli fails even though the xtrace helper succeeds"
      redis-cli() {
        return 1
      }
      # in production this helper runs `set -x`, which succeeds
      set_xtrace_when_ut_mode_false() {
        return 0
      }

      When call get_cluster_info "172.0.0.1" "6379"
      The status should be failure
      The output should eq ""
      The stderr should include "Failed to execute the get cluster info command"
    End
  End

  Describe "check_redis_server_ready()"
    It "succeeds when redis-cli answers PONG"
      redis-cli() {
        echo "PONG"
        return 0
      }

      When call check_redis_server_ready "172.0.0.1" "6379"
      The status should be success
    End

    # a failed ping normally prints no PONG, which fails the output check alone;
    # only a non-zero exit with PONG shows that redis-cli's own status is kept
    It "returns 1 when redis-cli fails even though it printed PONG"
      redis-cli() {
        echo "PONG"
        return 1
      }
      # in production this helper runs `set -x`, which succeeds
      set_xtrace_when_ut_mode_false() {
        return 0
      }

      When call check_redis_server_ready "172.0.0.1" "6379"
      The status should be failure
      The stderr should include "Failed to execute the check ready command"
    End

    Describe "with a default account password"
      setup() {
        REDIS_DEFAULT_PASSWORD="ut-secret-pass"
        redis_cli_args_file=$(mktemp)
      }
      Before "setup"

      un_setup() {
        rm -f "$redis_cli_args_file"
        unset REDIS_DEFAULT_PASSWORD redis_cli_args_file
      }
      After "un_setup"

      # redis-cli runs inside $(...), so what it was given is kept in a file
      redis-cli() {
        echo "$*" > "$redis_cli_args_file"
        return 1
      }

      It "masks the password in the failure message"
        When call check_redis_server_ready "172.0.0.1" "6379"
        The status should be failure
        The stderr should include "Failed to execute the check ready command: redis-cli"
        The stderr should include "-h 172.0.0.1 -p 6379 -a ******** ping"
        The stderr should not include "ut-secret-pass"
        The stdout should not include "ut-secret-pass"
        # the command that ran still carried the real password
        The contents of file "$redis_cli_args_file" should include "-a ut-secret-pass ping"
      End

      It "masks a password that holds pattern characters"
        REDIS_DEFAULT_PASSWORD="ut*[se]cret?pass"
        When call check_redis_server_ready "172.0.0.1" "6379"
        The status should be failure
        The stderr should include "-a ******** ping"
        The stderr should not include "cret"
      End
    End

    It "prints the plain command in the failure message when no password is set"
      unset REDIS_DEFAULT_PASSWORD
      redis-cli() {
        return 1
      }

      When call check_redis_server_ready "172.0.0.1" "6379"
      The status should be failure
      The stderr should include "-h 172.0.0.1 -p 6379 ping"
      The stderr should not include "********"
    End
  End

  Describe "get_cluster_id()"
    It "gets cluster ID successfully"
      get_cluster_nodes_info() {
        echo "node1 172.0.0.1:6379@16379 myself,master - 0 1590000000000 1 connected 0-5460"$'\n'"node2 172.0.0.2:6379@16379 master - 0 1590000000000 2 connected 5461-10922"
        return 0
      }

      When call get_cluster_id "172.0.0.1" "6379"
      The status should be success
      The output should eq "node1"
    End

    It "returns 1 when failed to get cluster nodes info"
      get_cluster_nodes_info() {
        echo "Error"
        return 1
      }

      When call get_cluster_id "172.0.0.1" "6379"
      The status should be failure
      The stderr should include "Failed to get cluster nodes info in get_cluster_id"
    End
  End

  Describe "get_cluster_announce_ip()"
    It "gets cluster announce IP successfully"
      get_cluster_nodes_info() {
        echo "node1 172.0.0.1:6379@16379 myself,master - 0 1590000000000 1 connected 0-5460"$'\n'"node2 172.0.0.2:6379@16379 master - 0 1590000000000 2 connected 5461-10922"
        return 0
      }

      When call get_cluster_announce_ip "172.0.0.1" "6379"
      The status should be success
      The output should eq "172.0.0.1"
    End

    It "returns 1 when failed to get cluster nodes info"
      get_cluster_nodes_info() {
        echo "Error"
        return 1
      }

      When call get_cluster_announce_ip "172.0.0.1" "6379"
      The status should be failure
      The stderr should include "Failed to get cluster nodes info in get_cluster_announce_ip"
    End
  End

  Describe "check_node_in_cluster()"
    It "returns 0 when node exists in the cluster"
      get_cluster_nodes_info() {
        echo "node1 172.0.0.1:6379@16379 myself,master - 0 1590000000000 1 connected 0-5460"$'\n'"node2 172.0.0.2:6379@16379 master - 0 1590000000000 2 connected 5461-10922"
        return 0
      }

      When call check_node_in_cluster "172.0.0.1" "6379" "node1"
      The status should be success
    End

    It "returns 1 when node does not exist in the cluster"
      get_cluster_nodes_info() {
        echo "node1 172.0.0.1:6379@16379 myself,master - 0 1590000000000 1 connected 0-5460"$'\n'"node2 172.0.0.2:6379@16379 master - 0 1590000000000 2 connected 5461-10922"
        return 0
      }

      When call check_node_in_cluster "172.0.0.1" "6379" "node3"
      The status should be failure
    End

    It "returns 1 when failed to get cluster nodes info"
      get_cluster_nodes_info() {
        echo "Error"
        return 1
      }

      When call check_node_in_cluster "172.0.0.1" "6379" "node1"
      The status should be failure
      The stderr should include "Failed to get cluster nodes info in check_node_in_cluster"
    End

    It "returns 1 when the only matching entry is a stale fail entry"
      get_cluster_nodes_info() {
        echo "old-node-id shard-njx-1.headless:6379@16379 slave,fail primary-id 0 1590000000000 1 connected"$'\n'"primary-id shard-njx-0.headless:6379@16379 master - 0 1590000000000 2 connected 0-5460"
        return 0
      }

      When call check_node_in_cluster "172.0.0.1" "6379" "shard-njx-1"
      The status should be failure
    End

    It "returns 0 when a healthy entry matches the expected node id"
      get_cluster_nodes_info() {
        echo "new-node-id shard-njx-1.headless:6379@16379 slave primary-id 0 1590000000000 1 connected"$'\n'"primary-id shard-njx-0.headless:6379@16379 master - 0 1590000000000 2 connected 0-5460"
        return 0
      }

      When call check_node_in_cluster "172.0.0.1" "6379" "shard-njx-1" "new-node-id"
      The status should be success
    End

    It "returns 1 when the healthy matching entry carries a different node id"
      get_cluster_nodes_info() {
        echo "old-node-id shard-njx-1.headless:6379@16379 slave primary-id 0 1590000000000 1 connected"$'\n'"primary-id shard-njx-0.headless:6379@16379 master - 0 1590000000000 2 connected 0-5460"
        return 0
      }

      When call check_node_in_cluster "172.0.0.1" "6379" "shard-njx-1" "new-node-id"
      The status should be failure
    End
  End

  Describe "forget_stale_nodes_for_pod()"
    It "skips when current node id is empty"
      When call forget_stale_nodes_for_pod "172.0.0.1" "6379" "shard-njx-1" ""
      The status should be success
      The stderr should include "current node id is empty, skip forgetting stale nodes for pod shard-njx-1"
    End

    It "returns 1 when failed to get cluster nodes info"
      get_cluster_nodes_info() {
        echo "Error"
        return 1
      }

      When call forget_stale_nodes_for_pod "172.0.0.1" "6379" "shard-njx-1" "new-node-id"
      The status should be failure
      The stderr should include "Failed to get cluster nodes info in forget_stale_nodes_for_pod"
    End

    It "does nothing when no stale entries exist for the pod"
      get_cluster_nodes_info() {
        echo "new-node-id shard-njx-1.headless:6379@16379 slave primary-id 0 1590000000000 1 connected"$'\n'"primary-id shard-njx-0.headless:6379@16379 master - 0 1590000000000 2 connected 0-5460"
        return 0
      }

      redis-cli() {
        echo "should not be called"
        return 1
      }

      When call forget_stale_nodes_for_pod "172.0.0.1" "6379" "shard-njx-1" "new-node-id"
      The status should be success
      The output should not include "Forgetting stale node id"
    End

    It "forgets stale node ids of a previous incarnation of the pod"
      get_cluster_nodes_info() {
        echo "old-node-id shard-njx-1.headless:6379@16379 slave,fail primary-id 0 1590000000000 1 connected"$'\n'"new-node-id shard-njx-1.headless:6379@16379 master - 0 1590000000000 3 connected"$'\n'"primary-id shard-njx-0.headless:6379@16379 master - 0 1590000000000 2 connected 0-5460"
        return 0
      }

      redis-cli() {
        echo "cluster forget called with: $*"
        return 0
      }

      When call forget_stale_nodes_for_pod "172.0.0.1" "6379" "shard-njx-1" "new-node-id"
      The status should be success
      The output should include "Forgetting stale node id old-node-id of pod shard-njx-1 on all cluster nodes"
      The output should include "cluster forget old-node-id"
      The output should not include "Forgetting stale node id new-node-id"
    End
  End

  Describe "check_secondary_replicated_to_primary()"
    It "returns 0 when secondary is replicated to the expected primary"
      get_cluster_nodes_info() {
        echo "primary-id falkordb-shard-98x-0:6379@16379 master - 0 1590000000000 1 connected 0-5460"$'\n'"secondary-id falkordb-shard-98x-1:6379@16379 slave primary-id 0 1590000000000 2 connected"
        return 0
      }

      When call check_secondary_replicated_to_primary "falkordb-shard-98x-0" "6379" "falkordb-shard-98x-1" "primary-id"
      The status should be success
    End

    It "returns 1 when secondary is replicated to another primary"
      get_cluster_nodes_info() {
        echo "primary-id falkordb-shard-98x-0:6379@16379 master - 0 1590000000000 1 connected 0-5460"$'\n'"secondary-id falkordb-shard-98x-1:6379@16379 slave other-primary-id 0 1590000000000 2 connected"
        return 0
      }

      When call check_secondary_replicated_to_primary "falkordb-shard-98x-0" "6379" "falkordb-shard-98x-1" "primary-id"
      The status should be failure
    End
  End

  Describe "check_slots_covered()"
    Context "when all slots are covered and the cluster is stable"
      redis-cli() {
        echo "[OK] All 16384 slots covered."
      }

      It "returns success"
        When call check_slots_covered "10.42.0.1:6379" "6379"
        The status should be success
      End
    End

    Context "when all slots are covered but slots are still open"
      redis-cli() {
        echo "[WARNING] The following slots are open: 5461"
        echo "[OK] All 16384 slots covered."
      }

      It "returns failure so the caller can repair the cluster"
        When call check_slots_covered "10.42.0.1:6379" "6379"
        The status should be failure
        The stderr should include "FalkorDB Cluster slots are covered but cluster check is not stable"
      End
    End

    Context "when slots are not covered"
      redis-cli() {
        echo "[ERR] Not all 16384 slots are covered by nodes."
      }

      It "returns failure"
        When call check_slots_covered "10.42.0.1:6379" "6379"
        The status should be failure
        The stderr should include "FalkorDB Cluster slots are not fully covered"
      End
    End
  End

  Describe "fix_cluster_slots()"
    Context "when the cluster fix succeeds"
      redis-cli() {
        echo "redis-cli $*"
        return 0
      }

      It "runs cluster fix and returns success"
        When call fix_cluster_slots "10.42.0.1:6379" "6379"
        The status should be success
        The stdout should include "--cluster fix 10.42.0.1:6379 -p 6379 --cluster-yes"
        The stderr should include "fix FalkorDB Cluster slots command:"
      End
    End

    Context "when a default password is set"
      redis-cli() {
        return 0
      }

      setup() {
        export REDIS_DEFAULT_PASSWORD="topsecret"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After "un_setup"

      It "masks the password in the logged command"
        When call fix_cluster_slots "10.42.0.1:6379" "6379"
        The status should be success
        The stderr should include "********"
        The stderr should not include "topsecret"
      End
    End

    Context "when the cluster fix fails"
      redis-cli() {
        return 1
      }

      It "returns failure"
        When call fix_cluster_slots "10.42.0.1:6379" "6379"
        The status should be failure
        The stderr should include "Failed to fix FalkorDB Cluster slots for 10.42.0.1:6379"
      End
    End
  End

  Describe "count_node_slots()"
    Context "when the node owns single slots and slot ranges"
      get_cluster_nodes_info() {
        echo "node-id-1 10.42.0.1:6379@16379 myself,master - 0 0 1 connected 0-5460 5462 5470-5472"
        echo "node-id-2 10.42.0.2:6379@16379 master - 0 0 2 connected 5473-10922"
      }

      It "sums single slots and ranges"
        When call count_node_slots "10.42.0.1" "6379" "node-id-1"
        The status should be success
        The output should equal "5465"
      End
    End

    Context "when the node owns no slots"
      get_cluster_nodes_info() {
        echo "node-id-1 10.42.0.1:6379@16379 myself,slave node-id-2 0 0 1 connected"
      }

      It "returns zero"
        When call count_node_slots "10.42.0.1" "6379" "node-id-1"
        The status should be success
        The output should equal "0"
      End
    End

    Context "when the node id is not part of the cluster"
      get_cluster_nodes_info() {
        echo "node-id-2 10.42.0.2:6379@16379 master - 0 0 2 connected 0-16383"
      }

      It "returns failure"
        When run count_node_slots "10.42.0.1" "6379" "node-id-1"
        The status should be failure
      End
    End

    Context "when the cluster nodes info cannot be fetched"
      get_cluster_nodes_info() {
        return 1
      }

      It "returns failure"
        When run count_node_slots "10.42.0.1" "6379" "node-id-1"
        The status should be failure
        The stderr should include "Failed to get cluster nodes info in count_node_slots"
      End
    End
  End

  Describe "check_cluster_initialized()"
    Context "returns 0 when cluster is initialized"
      get_cluster_info() {
        echo "cluster_state:ok"
        return 0
      }

      setup() {
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="172.0.0.1,172.0.0.2"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns 0 when cluster is initialized"
        When call check_cluster_initialized "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"
        The status should be success
        The output should include "FalkorDB Cluster already initialized"
      End
    End

    Context "returns 1 when cluster is not initialized"
      get_cluster_info() {
        echo "cluster_state:fail"
        return 0
      }

      setup() {
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="172.0.0.1,172.0.0.2"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns 1 when cluster is not initialized"
        When call check_cluster_initialized "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"
        The status should be failure
        The stderr should include "FalkorDB Cluster not initialized"
      End
    End

    Context "when a pod does not answer"
      # an empty reply used to count as initialized, which sent a cluster whose
      # pods were still starting down the scale-out path (#30)
      get_cluster_info() {
        echo ""
        return 0
      }

      It "does not count it as initialized"
        When call check_cluster_initialized "172.0.0.1,172.0.0.2"
        The status should be failure
        The output should not include "already initialized"
        The stderr should include "FalkorDB Cluster not initialized"
      End
    End

    Context "when one pod does not answer and another reports ok"
      get_cluster_info_with_retry() {
        if [ "$1" = "172.0.0.1" ]; then
          return 1
        fi
        echo "cluster_state:ok"
      }

      It "looks past the pod that does not answer"
        When call check_cluster_initialized "172.0.0.1,172.0.0.2"
        The status should be success
        The output should include "FalkorDB Cluster already initialized"
        The stderr should include "Failed to get cluster info of 172.0.0.1"
      End
    End

    Context "returns 1 when cluster_pod_fqdn_list is empty"
      setup() {
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED=""
        export ALL_SHARDS_POD_NAME_LIST_COMBINED=""
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
      }
      After "un_setup"

      It "returns 1 when cluster_pod_fqdn_list is empty"
        When run check_cluster_initialized "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"
        The status should be failure
        The stderr should include "Error: Required environment variable cluster_pod_fqdn_list is not set."
      End
    End
  End

  Describe "build_redis_cluster_create_command()"
    Context "when REDIS_DEFAULT_PASSWORD is not set"
      It "builds FalkorDB cluster create command without password"
        primary_nodes="172.0.0.1:6379 172.0.0.2:6379"

        When call build_redis_cluster_create_command "$primary_nodes"
        The output should eq "redis-cli  --cluster create 172.0.0.1:6379 172.0.0.2:6379 --cluster-yes"
        The stderr should include "initialize cluster command: redis-cli  --cluster create 172.0.0.1:6379 172.0.0.2:6379 --cluster-yes"
      End
    End

    Context "when REDIS_DEFAULT_PASSWORD is set"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After "un_setup"

      It "builds FalkorDB cluster create command with password"
        primary_nodes="172.0.0.1:6379 172.0.0.2:6379"

        When call build_redis_cluster_create_command "$primary_nodes"
        The output should eq "redis-cli  --cluster create 172.0.0.1:6379 172.0.0.2:6379 -a password --cluster-yes"
        The stderr should include "initialize cluster command: redis-cli  --cluster create 172.0.0.1:6379 172.0.0.2:6379 -a ******** --cluster-yes"
      End
    End
  End

  Describe "build_secondary_replicated_command()"
    Context "when REDIS_DEFAULT_PASSWORD is not set"
      It "builds secondary replicated command without password"
        secondary_endpoint_with_port="172.0.0.3:6379"
        mapping_primary_endpoint_with_port="172.0.0.1:6379"
        mapping_primary_cluster_id="node1"

        When call build_secondary_replicated_command "$secondary_endpoint_with_port" "$mapping_primary_endpoint_with_port" "$mapping_primary_cluster_id"
        The output should eq "redis-cli  --cluster add-node 172.0.0.3:6379 172.0.0.1:6379 --cluster-slave --cluster-master-id node1"
        The stderr should include "initialize cluster secondary add-node command: redis-cli  --cluster add-node 172.0.0.3:6379 172.0.0.1:6379 --cluster-slave --cluster-master-id node1"
      End
    End

    Context "when REDIS_DEFAULT_PASSWORD is set"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After "un_setup"

      It "builds secondary replicated command with password"
        secondary_endpoint_with_port="172.0.0.3:6379"
        mapping_primary_endpoint_with_port="172.0.0.1:6379"
        mapping_primary_cluster_id="node1"

        When call build_secondary_replicated_command "$secondary_endpoint_with_port" "$mapping_primary_endpoint_with_port" "$mapping_primary_cluster_id"
        The output should eq "redis-cli  --cluster add-node 172.0.0.3:6379 172.0.0.1:6379 --cluster-slave --cluster-master-id node1 -a password"
        The stderr should include "initialize cluster secondary add-node command: redis-cli  --cluster add-node 172.0.0.3:6379 172.0.0.1:6379 --cluster-slave --cluster-master-id node1 -a ********"
      End
    End
  End

  Describe "build_scale_out_shard_primary_join_command()"
    Context "when REDIS_DEFAULT_PASSWORD is not set"
      It "builds scale out shard primary join command without password"
        scale_out_shard_default_primary_endpoint_with_port="172.0.0.4:6379"
        exist_available_node="172.0.0.2:6379"

        When call build_scale_out_shard_primary_join_command "$scale_out_shard_default_primary_endpoint_with_port" "$exist_available_node"
        The output should eq "redis-cli  --cluster add-node 172.0.0.4:6379 172.0.0.2:6379"
        The stderr should include "scale out shard primary add-node command: redis-cli  --cluster add-node 172.0.0.4:6379 172.0.0.2:6379"
      End
    End

    Context "when REDIS_DEFAULT_PASSWORD is set"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After "un_setup"

      It "builds scale out shard primary join command with password"
        scale_out_shard_default_primary_endpoint_with_port="172.0.0.4:6379"
        exist_available_node="172.0.0.2:6379"

        When call build_scale_out_shard_primary_join_command "$scale_out_shard_default_primary_endpoint_with_port" "$exist_available_node"
        The output should eq "redis-cli  --cluster add-node 172.0.0.4:6379 172.0.0.2:6379 -a password"
        The stderr should include "scale out shard primary add-node command: redis-cli  --cluster add-node 172.0.0.4:6379 172.0.0.2:6379 -a ********"
      End
    End
  End

  Describe "build_reshard_command()"
    Context "when REDIS_DEFAULT_PASSWORD is not set"
      It "builds reshard command without password"
        primary_node_with_port="172.0.0.1:6379"
        mapping_primary_cluster_id="node1"
        slots_per_shard="5461"

        When call build_reshard_command "$primary_node_with_port" "$mapping_primary_cluster_id" "$slots_per_shard"
        The output should eq "redis-cli  --cluster reshard 172.0.0.1:6379 --cluster-from all --cluster-to node1 --cluster-slots 5461 --cluster-yes"
        The stderr should include "scale out shard reshard command: redis-cli  --cluster reshard 172.0.0.1:6379 --cluster-from all --cluster-to node1 --cluster-slots 5461 --cluster-yes"
      End
    End

    Context "when REDIS_DEFAULT_PASSWORD is set"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After "un_setup"

      It "builds reshard command with password"
        primary_node_with_port="172.0.0.1:6379"
        mapping_primary_cluster_id="node1"
        slots_per_shard="5461"

        When call build_reshard_command "$primary_node_with_port" "$mapping_primary_cluster_id" "$slots_per_shard"
        The output should eq "redis-cli  --cluster reshard 172.0.0.1:6379 --cluster-from all --cluster-to node1 --cluster-slots 5461 -a password --cluster-yes"
        The stderr should include "scale out shard reshard command: redis-cli  --cluster reshard 172.0.0.1:6379 --cluster-from all --cluster-to node1 --cluster-slots 5461 -a ******** --cluster-yes"
      End
    End
  End

  Describe "build_rebalance_to_zero_command()"
    Context "when REDIS_DEFAULT_PASSWORD is not set"
      It "builds rebalance to zero command without password"
        node_with_port="172.0.0.1:6379"
        node_cluster_id="node1"

        When call build_rebalance_to_zero_command "$node_with_port" "$node_cluster_id"
        The output should eq "redis-cli  --cluster rebalance 172.0.0.1:6379 --cluster-weight node1=0 --cluster-yes "
        The stderr should include "set current component slot to 0 by rebalance command: redis-cli  --cluster rebalance 172.0.0.1:6379 --cluster-weight node1=0 --cluster-yes"
      End
    End

    Context "when REDIS_DEFAULT_PASSWORD is set"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After "un_setup"

      It "builds rebalance to zero command with password"
        node_with_port="172.0.0.1:6379"
        node_cluster_id="node1"

        When call build_rebalance_to_zero_command "$node_with_port" "$node_cluster_id"
        The output should eq "redis-cli  --cluster rebalance 172.0.0.1:6379 --cluster-weight node1=0 --cluster-yes -a password"
        The stderr should include "set current component slot to 0 by rebalance command: redis-cli  --cluster rebalance 172.0.0.1:6379 --cluster-weight node1=0 --cluster-yes -a ********"
      End
    End
  End

  Describe "build_del_node_command()"
    Context "when REDIS_DEFAULT_PASSWORD is not set"
      setup() {
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset SERVICE_PORT
      }
      After "un_setup"

      It "builds del node command without password"
        available_node="172.0.0.2:6379"
        node_to_del_cluster_id="node1"

        When call build_del_node_command "$available_node" "$node_to_del_cluster_id"
        The output should eq "redis-cli  --cluster del-node 172.0.0.2:6379 node1 -p 6379"
        The stderr should include "del node command: redis-cli  --cluster del-node 172.0.0.2:6379 node1 -p 6379"
      End
    End

    Context "when REDIS_DEFAULT_PASSWORD is set"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
        unset SERVICE_PORT
      }
      After "un_setup"

      It "builds del node command with password"
        available_node="172.0.0.2:6379"
        node_to_del_cluster_id="node1"

        When call build_del_node_command "$available_node" "$node_to_del_cluster_id"
        The output should eq "redis-cli  --cluster del-node 172.0.0.2:6379 node1 -p 6379 -a password"
        The stderr should include "del node command: redis-cli  --cluster del-node 172.0.0.2:6379 node1 -p 6379 -a ********"
      End
    End
  End

  Describe "build_acl_save_command()"
    Context "when REDIS_DEFAULT_PASSWORD is not set"
      setup() {
        export SERVICE_PORT="1000"
      }
      Before "setup"

      un_setup() {
        unset SERVICE_PORT
      }
      It "builds acl save command without password"
        When call build_acl_save_command $SERVICE_PORT
        The output should eq "redis-cli  -h localhost -p 1000 acl save"
        The stderr should include "acl save command: redis-cli  -h localhost -p 1000 acl save"
      End
    End

    Context "when REDIS_DEFAULT_PASSWORD is set"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password"
        export SERVICE_PORT="1000"
      }
      Before "setup"

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
        unset SERVICE_PORT
      }
      After "un_setup"

      It "builds acl save command with password"
        When call build_acl_save_command $SERVICE_PORT
        The output should eq "redis-cli  -h localhost -p 1000 -a password acl save"
        The stderr should include "acl save command: redis-cli  -h localhost -p 1000 -a ******** acl save"
      End
    End
  End
End
