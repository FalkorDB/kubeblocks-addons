# shellcheck shell=bash
# shellcheck disable=SC2034

# validate_shell_type_and_version defined in shellspec/spec_helper.sh used to validate the expected shell type and version this script needs to run.
if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "redis_cluster_manage_spec.sh skip cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

# The unit test needs to rely on the common library functions defined in kblib.
# Therefore, we first dynamically generate the required common library files from the kblib library chart.
common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "FalkorDB Cluster Manage Bash Script Tests"
  # load the scripts to be tested and dependencies
  Include $common_library_file
  Include ../falkordb-cluster-scripts/falkordb-cluster-common.sh
  Include ../falkordb-cluster-scripts/falkordb-cluster-manage.sh

  init() {
    # set ut_mode to true to hack control flow in the script
    ut_mode="true"
  }
  BeforeAll "init"

  redis_config_get() {
    echo "cluster-announce-ip"
    case "$1" in
      *sxj-0*) echo "10.42.0.1" ;;
      *sxj-1*) echo "10.42.0.2" ;;
      *98x-0*) echo "10.42.0.1" ;;
      *98x-1*) echo "10.42.0.2" ;;
      *7hy-0*) echo "10.42.0.3" ;;
      *7hy-1*) echo "10.42.0.4" ;;
      *jwl-0*) echo "10.42.0.5" ;;
      *jwl-1*) echo "10.42.0.6" ;;
      *) echo "$1" ;;
    esac
  }

  cleanup() {
    rm -f $common_library_file;
  }
  AfterAll 'cleanup'

  Describe "init_environment()"
    Context "when KB main provides declared shard variables"
      init_environment_and_print_vars() {
        init_environment
        echo "ALL_SHARDS_POD_NAME_LIST_COMBINED=$ALL_SHARDS_POD_NAME_LIST_COMBINED"
        echo "ALL_SHARDS_POD_FQDN_LIST_COMBINED=$ALL_SHARDS_POD_FQDN_LIST_COMBINED"
        echo "CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE=$CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE"
        echo "CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE=$CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE"
        echo "ALL_SHARDS_COMPONENT_LIST=$ALL_SHARDS_COMPONENT_LIST"
        echo "ALL_SHARDS_UNDELETED_COMPONENT_LIST=$ALL_SHARDS_UNDELETED_COMPONENT_LIST"
      }

      setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="shard-fgt:shard-fgt,shard-2qk:shard-2qk,shard-r7s:shard-r7s"
        export ALL_SHARDS_POD_NAME_LIST=""
        export ALL_SHARDS_POD_NAME_LIST_SHARD_FGT="fdb-cl-debug-shard-fgt-0,fdb-cl-debug-shard-fgt-1"
        export ALL_SHARDS_POD_NAME_LIST_SHARD_2QK="fdb-cl-debug-shard-2qk-0,fdb-cl-debug-shard-2qk-1"
        export ALL_SHARDS_POD_NAME_LIST_SHARD_R7S="fdb-cl-debug-shard-r7s-0,fdb-cl-debug-shard-r7s-1"
        export ALL_SHARDS_POD_FQDN_LIST=""
        export ALL_SHARDS_POD_FQDN_LIST_SHARD_FGT="fdb-cl-debug-shard-fgt-0.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local,fdb-cl-debug-shard-fgt-1.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local"
        export ALL_SHARDS_POD_FQDN_LIST_SHARD_2QK="fdb-cl-debug-shard-2qk-0.fdb-cl-debug-shard-2qk-headless.default.svc.cluster.local,fdb-cl-debug-shard-2qk-1.fdb-cl-debug-shard-2qk-headless.default.svc.cluster.local"
        export ALL_SHARDS_POD_FQDN_LIST_SHARD_R7S="fdb-cl-debug-shard-r7s-0.fdb-cl-debug-shard-r7s-headless.default.svc.cluster.local,fdb-cl-debug-shard-r7s-1.fdb-cl-debug-shard-r7s-headless.default.svc.cluster.local"
        export CURRENT_SHARD_POD_NAME_LIST="fdb-cl-debug-shard-fgt-0,fdb-cl-debug-shard-fgt-1"
        export CURRENT_SHARD_POD_FQDN_LIST="fdb-cl-debug-shard-fgt-0.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local,fdb-cl-debug-shard-fgt-1.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_COMPONENT_SHORT_NAMES
        unset ALL_SHARDS_POD_NAME_LIST
        unset ALL_SHARDS_POD_NAME_LIST_SHARD_FGT
        unset ALL_SHARDS_POD_NAME_LIST_SHARD_2QK
        unset ALL_SHARDS_POD_NAME_LIST_SHARD_R7S
        unset ALL_SHARDS_POD_FQDN_LIST
        unset ALL_SHARDS_POD_FQDN_LIST_SHARD_FGT
        unset ALL_SHARDS_POD_FQDN_LIST_SHARD_2QK
        unset ALL_SHARDS_POD_FQDN_LIST_SHARD_R7S
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "initializes addon-owned topology variables from declared shard variables"
        When call init_environment_and_print_vars
        The status should be success
        The output should include "ALL_SHARDS_POD_NAME_LIST_COMBINED=fdb-cl-debug-shard-2qk-0,fdb-cl-debug-shard-2qk-1,fdb-cl-debug-shard-fgt-0,fdb-cl-debug-shard-fgt-1,fdb-cl-debug-shard-r7s-0,fdb-cl-debug-shard-r7s-1"
        The output should include "ALL_SHARDS_POD_FQDN_LIST_COMBINED=fdb-cl-debug-shard-2qk-0.fdb-cl-debug-shard-2qk-headless.default.svc.cluster.local,fdb-cl-debug-shard-2qk-1.fdb-cl-debug-shard-2qk-headless.default.svc.cluster.local,fdb-cl-debug-shard-fgt-0.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local,fdb-cl-debug-shard-fgt-1.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local,fdb-cl-debug-shard-r7s-0.fdb-cl-debug-shard-r7s-headless.default.svc.cluster.local,fdb-cl-debug-shard-r7s-1.fdb-cl-debug-shard-r7s-headless.default.svc.cluster.local"
        The output should include "CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE=fdb-cl-debug-shard-fgt-0,fdb-cl-debug-shard-fgt-1"
        The output should include "CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE=fdb-cl-debug-shard-fgt-0.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local,fdb-cl-debug-shard-fgt-1.fdb-cl-debug-shard-fgt-headless.default.svc.cluster.local"
        The output should include "ALL_SHARDS_COMPONENT_LIST=shard-fgt,shard-2qk,shard-r7s"
        The output should include "ALL_SHARDS_UNDELETED_COMPONENT_LIST=shard-fgt,shard-2qk,shard-r7s"
      End
    End

    Context "when shardRemove identifies the deleted shard"
      init_environment_and_print_shard_remove_vars() {
        init_environment
        echo "ALL_SHARDS_COMPONENT_LIST=$ALL_SHARDS_COMPONENT_LIST"
        echo "ALL_SHARDS_DELETING_COMPONENT_LIST=$ALL_SHARDS_DELETING_COMPONENT_LIST"
        echo "ALL_SHARDS_UNDELETED_COMPONENT_LIST=$ALL_SHARDS_UNDELETED_COMPONENT_LIST"
      }

      setup() {
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        export KB_REMOVE_SHARD_NAME="98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-sharding-shard-98x"
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="shard-98x:shard-98x,shard-7hy:shard-7hy,shard-jwl:shard-jwl,shard-kpl:shard-kpl"
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-sharding-shard-98x-0,falkordb-sharding-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-sharding-shard-98x-0.falkordb-sharding-shard-98x-headless.default.svc.cluster.local,falkordb-sharding-shard-98x-1.falkordb-sharding-shard-98x-headless.default.svc.cluster.local"
      }
      Before "setup"

      un_setup() {
        unset KB_REMOVE_SHARD_NAME
        unset CURRENT_SHARD_COMPONENT_NAME
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_COMPONENT_SHORT_NAMES
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "derives deleting and undeleted component lists from KB_REMOVE_SHARD_NAME"
        When call init_environment_and_print_shard_remove_vars
        The status should be success
        The output should include "ALL_SHARDS_COMPONENT_LIST=shard-98x,shard-7hy,shard-jwl,shard-kpl"
        The output should include "ALL_SHARDS_DELETING_COMPONENT_LIST=shard-98x"
        The output should include "ALL_SHARDS_UNDELETED_COMPONENT_LIST=shard-7hy,shard-jwl,shard-kpl"
      End
    End

    Context "when the KubeBlocks 1.0 builtin component lists identify the deleted shard"
      init_environment_and_print_builtin_list_vars() {
        init_environment
        echo "ALL_SHARDS_DELETING_COMPONENT_LIST=$ALL_SHARDS_DELETING_COMPONENT_LIST"
        echo "ALL_SHARDS_UNDELETED_COMPONENT_LIST=$ALL_SHARDS_UNDELETED_COMPONENT_LIST"
      }

      setup() {
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset KB_REMOVE_SHARD_NAME
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="shard-98x:shard-98x,shard-7hy:shard-7hy,shard-jwl:shard-jwl"
        export KB_CLUSTER_COMPONENT_DELETING_LIST="shard-98x"
        export KB_CLUSTER_COMPONENT_UNDELETED_LIST="shard-7hy,shard-jwl"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_NAME
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_COMPONENT_SHORT_NAMES
        unset KB_CLUSTER_COMPONENT_DELETING_LIST
        unset KB_CLUSTER_COMPONENT_UNDELETED_LIST
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "adopts the builtin deleting and undeleted lists verbatim"
        When call init_environment_and_print_builtin_list_vars
        The status should be success
        The output should include "ALL_SHARDS_DELETING_COMPONENT_LIST=shard-98x"
        The output should include "ALL_SHARDS_UNDELETED_COMPONENT_LIST=shard-7hy,shard-jwl"
      End
    End

    Context "when the whole cluster is being deleted on KubeBlocks 1.0"
      init_environment_and_print_builtin_list_vars() {
        init_environment
        echo "ALL_SHARDS_DELETING_COMPONENT_LIST=$ALL_SHARDS_DELETING_COMPONENT_LIST"
        echo "ALL_SHARDS_UNDELETED_COMPONENT_LIST=[$ALL_SHARDS_UNDELETED_COMPONENT_LIST]"
      }

      setup() {
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset KB_REMOVE_SHARD_NAME
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="shard-98x:shard-98x,shard-7hy:shard-7hy,shard-jwl:shard-jwl"
        export KB_CLUSTER_COMPONENT_DELETING_LIST="shard-98x,shard-7hy,shard-jwl"
        export KB_CLUSTER_COMPONENT_UNDELETED_LIST=""
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_NAME
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_COMPONENT_SHORT_NAMES
        unset KB_CLUSTER_COMPONENT_DELETING_LIST
        unset KB_CLUSTER_COMPONENT_UNDELETED_LIST
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "keeps the undeleted list empty instead of falling back to every shard"
        When call init_environment_and_print_builtin_list_vars
        The status should be success
        The output should include "ALL_SHARDS_DELETING_COMPONENT_LIST=shard-98x,shard-7hy,shard-jwl"
        The output should include "ALL_SHARDS_UNDELETED_COMPONENT_LIST=[]"
      End
    End
  End

  Describe "detect_scale_in_context()"
    setup() {
      unset KB_REMOVE_SHARD_NAME
      unset ALL_SHARDS_DELETING_COMPONENT_LIST
      unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
      export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
    }
    Before "setup"

    un_setup() {
      unset KB_REMOVE_SHARD_NAME
      unset CURRENT_SHARD_COMPONENT_NAME
      unset CURRENT_SHARD_COMPONENT_SHORT_NAME
      unset ALL_SHARDS_DELETING_COMPONENT_LIST
      unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
    }
    After "un_setup"

    It "drains when the shardRemove hook names the current shard"
      export KB_REMOVE_SHARD_NAME="98x"
      export ALL_SHARDS_DELETING_COMPONENT_LIST="shard-98x"
      export ALL_SHARDS_UNDELETED_COMPONENT_LIST="shard-7hy,shard-jwl"
      When call detect_scale_in_context
      The status should be success
      The output should include "KB_REMOVE_SHARD_NAME"
    End

    It "drains when the builtin lists show the current shard leaving a surviving cluster"
      export ALL_SHARDS_DELETING_COMPONENT_LIST="shard-98x"
      export ALL_SHARDS_UNDELETED_COMPONENT_LIST="shard-7hy,shard-jwl"
      When call detect_scale_in_context
      The status should be success
      The output should include "builtin component deleting/undeleted lists"
    End

    It "skips when nothing survives, which is a whole-cluster delete"
      export ALL_SHARDS_DELETING_COMPONENT_LIST="shard-98x,shard-7hy,shard-jwl"
      export ALL_SHARDS_UNDELETED_COMPONENT_LIST=""
      When call detect_scale_in_context
      The status should be failure
    End

    It "skips when the current shard is both deleting and undeleted, which is a restart"
      export ALL_SHARDS_DELETING_COMPONENT_LIST="shard-98x"
      export ALL_SHARDS_UNDELETED_COMPONENT_LIST="shard-98x,shard-7hy"
      When call detect_scale_in_context
      The status should be failure
    End

    It "skips when neither mechanism reports a scale-in, as on preTerminate from 1.1 onwards"
      export ALL_SHARDS_DELETING_COMPONENT_LIST=""
      export ALL_SHARDS_UNDELETED_COMPONENT_LIST="shard-98x,shard-7hy,shard-jwl"
      When call detect_scale_in_context
      The status should be failure
    End
  End

  Describe "init_other_components_and_pods_info()"
    It "initializes other components and pods info correctly"
      export ALL_SHARDS_COMPONENT_LIST="component1,component2,component3"
      export ALL_SHARDS_DELETING_COMPONENT_LIST="component2"
      export ALL_SHARDS_UNDELETED_COMPONENT_LIST="component1,component3"
      export ALL_SHARDS_POD_FQDN_LIST_COMBINED="component1-0.component1-headless.kb-system.svc.cluster.local,component2-0.component2-headless.kb-system.svc.cluster.local,component3-0.component3-headless.kb-system.svc.cluster.local,component3-1.component3-headless.kb-system.svc.cluster.local"
      export CLUSTER_NAMESPACE="kb-system"
      export CLUSTER_DOMAIN="cluster.local"
      export SERVICE_PORT="6379"

      When call init_other_components_and_pods_info "component1" "$ALL_SHARDS_POD_FQDN_LIST_COMBINED" "$ALL_SHARDS_COMPONENT_LIST" "$ALL_SHARDS_DELETING_COMPONENT_LIST" "$ALL_SHARDS_UNDELETED_COMPONENT_LIST"
      The status should be success
      The output should include "other_components: component2 component3"
      The output should include "other_deleting_components: component2"
      The output should include "other_undeleted_components: component3"
      The output should include "other_undeleted_component_pod_names: component3-0 component3-1"
      The output should include "other_undeleted_component_nodes: component3-0.component3-headless.kb-system.svc.cluster.local:6379 component3-1.component3-headless.kb-system.svc.cluster.local:6379"
    End
  End

  Describe "find_exist_available_node()"
    It "finds an available node from other undeleted components"
      check_slots_covered() { %text
        if [ "$1" = "node1:6379" ]; then
          return 0
        else
          return 1
        fi
      }
      get_cluster_nodes_info() { %text
        echo "node1 10.0.0.1:6379@16379 myself,master - 0 0 1 connected 0-5460"
      }
      export other_undeleted_component_nodes=("node1:6379" "node2:6379")
      export SERVICE_PORT="6379"
      When call find_exist_available_node
      The status should be success
      The output should eq "10.0.0.1:6379"
    End

    It "returns empty string when no available node found"
      check_slots_covered() { return 1; }
      get_cluster_nodes_info() { return 1; }
      export other_undeleted_component_nodes=("node1:6379" "node2:6379")
      export SERVICE_PORT="6379"
      When call find_exist_available_node
      The status should be success
      The output should be blank
    End

    It "skips a node that covers every slot alone in a cluster of its own"
      # node1 is a shard that split off with all 16384 slots; node2 is in the
      # real cluster, which knows every shard
      check_slots_covered() { return 0; }
      check_cluster_knows_other_shards() {
        [ "$1" = "node2" ]
      }
      get_cluster_nodes_info() {
        echo "$1-id 10.0.0.2:6379@16379 myself,master - 0 0 1 connected 0-5460"
      }
      export other_undeleted_component_nodes=("node1:6379" "node2:6379")
      export SERVICE_PORT="6379"
      When call find_exist_available_node
      The status should be success
      The output should eq "10.0.0.2:6379"
    End
  End

  Describe "parse_host_ip_from_built_in_envs()"
    It "parses host IP from an explicit pod mapping"
      export ALL_SHARDS_POD_NAME_LIST_COMBINED="pod1,pod2,pod3"
      export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.0.0.1,10.0.0.2,10.0.0.3"
      When call parse_host_ip_from_built_in_envs "pod2" "$ALL_SHARDS_POD_NAME_LIST_COMBINED" "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"
      The status should be success
      The output should eq "10.0.0.2"
    End

    It "exits with error when pod name not found"
      export ALL_SHARDS_POD_NAME_LIST_COMBINED="pod1,pod2,pod3"
      export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.0.0.1,10.0.0.2,10.0.0.3"
      When call parse_host_ip_from_built_in_envs "pod4" "$ALL_SHARDS_POD_NAME_LIST_COMBINED" "$ALL_SHARDS_POD_FQDN_LIST_COMBINED"
      The status should be failure
      The stderr should include "the given pod name pod4 not found"
    End
  End

  Describe "extract_pod_name_prefix()"
    It "extracts the prefix from the pod name"
      When call extract_pod_name_prefix "component1-0"
      The status should be success
      The output should eq "component1"
    End

    It "extracts the prefix from the pod name"
      When call extract_pod_name_prefix "component1-0-1"
      The status should be success
      The output should eq "component1-0"
    End
  End

  Describe "get_current_comp_nodes_for_scale_in()"
    Context "when cluster nodes info contains only one line"
      get_cluster_nodes_info() {
        cluster_nodes_info="4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287"
        echo "$cluster_nodes_info"
      }
      It "returns early when cluster nodes info contains only one line"
        When call get_current_comp_nodes_for_scale_in "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be success
        The stdout should include "Cluster nodes info contains only one line, returning..."
      End
    End

    Context "when using advertised ports"
      get_cluster_nodes_info() {
        cluster_nodes_info="4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:31000@32000,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287"$'\n'"7381c6dca033cd1b321922508553fab869a29e 10.42.0.228:31001@32001,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc slave 4958e6dca033cd1b321922508553fab869a29d 0 1711958289570 4 connected"
        echo "$cluster_nodes_info"
      }

      setup() {
        export CURRENT_SHARD_ADVERTISED_PORT="falkordb-shard-sxj-0:31000,falkordb-shard-sxj-1:31001"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-sxj"
        export current_comp_primary_node=()
        export current_comp_other_nodes=()
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_ADVERTISED_PORT
        unset CURRENT_SHARD_COMPONENT_NAME
        unset cluster_nodes_info
      }
      After "un_setup"

      It "parses current component nodes correctly when using advertised ports"
        When call get_current_comp_nodes_for_scale_in "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be success
        The variable current_comp_primary_node should equal "10.42.0.227:31000"
        The variable current_comp_other_nodes should equal "10.42.0.228:31001"
        The stdout should include "current_comp_primary_node: 10.42.0.227:31000"
      End
    End

    Context "when not using advertised ports"
      get_cluster_nodes_info() {
        cluster_nodes_info="4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287"$'\n'"7381c6dca033cd1b321922508553fab869a29e 10.42.0.228:6379@16379,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc slave 4958e6dca033cd1b321922508553fab869a29d 0 1711958289570 4 connected"
        echo "$cluster_nodes_info"
      }
      setup() {
        unset CURRENT_SHARD_ADVERTISED_PORT
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-sxj"
        export SERVICE_PORT="6379"
        export current_comp_primary_node=()
        export current_comp_other_nodes=()
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
        unset cluster_nodes_info
      }
      After "un_setup"

      It "parses current component nodes correctly when not using advertised ports"
        When call get_current_comp_nodes_for_scale_in "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be success
        The variable current_comp_primary_node should equal "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379"
        The variable current_comp_other_nodes should equal "falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc:6379"
        The stdout should include "current_comp_primary_node: falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379"
      End
    End

    Context "when another shard's name differs only in its last character"
      # regression for issue 59: removing shard-w95 also selected shard-w92
      get_cluster_nodes_info() {
        printf '%s\n' \
          "a95 10.42.0.1:6379@16379,falkordb-shard-w95-0.falkordb-shard-w95-headless.default.svc master - 0 1 1 connected 0-4095" \
          "b95 10.42.0.2:6379@16379,falkordb-shard-w95-1.falkordb-shard-w95-headless.default.svc slave a95 0 1 1 connected" \
          "a92 10.42.0.3:6379@16379,falkordb-shard-w92-0.falkordb-shard-w92-headless.default.svc master - 0 1 2 connected 4096-8191" \
          "b92 10.42.0.4:6379@16379,falkordb-shard-w92-1.falkordb-shard-w92-headless.default.svc slave a92 0 1 2 connected" \
          "a59 10.42.0.5:6379@16379,falkordb-shard-w9-0.falkordb-shard-w9-headless.default.svc master - 0 1 3 connected 8192-12287" \
          "alx 10.42.0.6:6379@16379,falkordb-shard-lnx-0.falkordb-shard-lnx-headless.default.svc myself,master - 0 1 4 connected 12288-16383"
      }
      setup() {
        unset CURRENT_SHARD_ADVERTISED_PORT
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-w95"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
      }
      After "un_setup"

      It "selects only the nodes of the shard being removed"
        When call get_current_comp_nodes_for_scale_in "falkordb-shard-lnx-0.falkordb-shard-lnx-headless.default.svc" "6379"
        The status should be success
        The variable current_comp_primary_node should equal "falkordb-shard-w95-0.falkordb-shard-w95-headless.default.svc:6379"
        The variable current_comp_other_nodes should equal "falkordb-shard-w95-1.falkordb-shard-w95-headless.default.svc:6379"
        The stdout should not include "falkordb-shard-w92-"
      End

      It "selects instance-template pods of the shard being removed"
        get_cluster_nodes_info() {
          printf '%s\n' \
            "a95 10.42.0.1:6379@16379,falkordb-shard-w95-hot-0.falkordb-shard-w95-headless.default.svc master - 0 1 1 connected 0-4095" \
            "b95 10.42.0.2:6379@16379,falkordb-shard-w95-hot-tier-1.falkordb-shard-w95-headless.default.svc slave a95 0 1 1 connected" \
            "a92 10.42.0.3:6379@16379,falkordb-shard-w92-hot-0.falkordb-shard-w92-headless.default.svc master - 0 1 2 connected 4096-8191" \
            "alx 10.42.0.6:6379@16379,falkordb-shard-lnx-0.falkordb-shard-lnx-headless.default.svc myself,master - 0 1 4 connected 8192-16383"
        }
        When call get_current_comp_nodes_for_scale_in "falkordb-shard-lnx-0.falkordb-shard-lnx-headless.default.svc" "6379"
        The status should be success
        The variable current_comp_primary_node should equal "falkordb-shard-w95-hot-0.falkordb-shard-w95-headless.default.svc:6379"
        The variable current_comp_other_nodes should equal "falkordb-shard-w95-hot-tier-1.falkordb-shard-w95-headless.default.svc:6379"
        The stdout should not include "falkordb-shard-w92-"
      End

      It "does not select a longer shard name when its own name is a prefix"
        CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-w9"
        When call get_current_comp_nodes_for_scale_in "falkordb-shard-lnx-0.falkordb-shard-lnx-headless.default.svc" "6379"
        The status should be success
        The variable current_comp_primary_node should equal "falkordb-shard-w9-0.falkordb-shard-w9-headless.default.svc:6379"
        The stdout should include "current_comp_other_nodes: "
        The stdout should not include "falkordb-shard-w95-"
        The stdout should not include "falkordb-shard-w92-"
      End
    End

    Context "when failed to get cluster nodes info"
      get_cluster_nodes_info() {
        return 1
      }

      It "returns error when failed to get cluster nodes info"
        When call get_current_comp_nodes_for_scale_in "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be failure
        The stderr should include "Failed to get cluster nodes info in get_current_comp_nodes_for_scale_in"
      End
    End
  End

  Describe "init_current_comp_default_nodes_for_scale_out()"
    Context "when using advertised ports"
      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      parse_host_ip_from_built_in_envs() {
        case "$1" in
          "falkordb-shard-sxj-0")
            echo "10.42.0.1"
            ;;
          "falkordb-shard-sxj-1")
            echo "10.42.0.2"
            ;;
        esac
      }

      setup() {
        declare -gA scale_out_shard_default_primary_node
        declare -gA scale_out_shard_default_other_nodes
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local"
        export CURRENT_SHARD_ADVERTISED_PORT="falkordb-shard-sxj-0:31000,falkordb-shard-sxj-1:31001"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset CURRENT_SHARD_ADVERTISED_PORT
      }
      After "un_setup"

      It "initializes default nodes correctly when using advertised ports"
        When call init_current_comp_default_nodes_for_scale_out
        The status should be success
        The variable scale_out_shard_default_primary_node['falkordb-shard-sxj-0'] should equal "10.42.0.1:31000"
        The variable scale_out_shard_default_other_nodes['falkordb-shard-sxj-1'] should equal "10.42.0.2:31001"
      End
    End

    Context "when not using advertised ports"
      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        case "$1" in
          "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local")
            case "$2" in
              "falkordb-shard-sxj-0")
                echo "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local"
                ;;
              "falkordb-shard-sxj-1")
                echo "falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local"
                ;;
            esac
            ;;
        esac
      }

      setup() {
        declare -gA scale_out_shard_default_primary_node
        declare -gA scale_out_shard_default_other_nodes
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset SERVICE_PORT
      }
      After "un_setup"

      It "initializes default nodes correctly when not using advertised ports"
        When call init_current_comp_default_nodes_for_scale_out
        The status should be success
        The variable scale_out_shard_default_primary_node['falkordb-shard-sxj-0'] should equal "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local:6379"
        The variable scale_out_shard_default_other_nodes['falkordb-shard-sxj-1'] should equal "falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local:6379"
      End
    End

    Context "when failed to get ordinal of min lexicographical pod"
      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      extract_obj_ordinal() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
      }
      After "un_setup"

      It "exits with error when failed to get ordinal of min lexicographical pod"
        When run init_current_comp_default_nodes_for_scale_out
        The status should be failure
        The stderr should include "Failed to get the ordinal of the min lexicographical pod falkordb-shard-sxj-0 in init_current_comp_default_nodes_for_scale_out"
      End
    End

    Context "when failed to get host ip of pod"
      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      extract_obj_ordinal() {
        case "$1" in
          "falkordb-shard-sxj-0")
            echo "0"
            ;;
          "falkordb-shard-sxj-1")
            echo "1"
            ;;
        esac
      }

      redis_config_get() {
        echo "cluster-announce-ip"
        echo ""
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local"
        export CURRENT_SHARD_ADVERTISED_PORT="falkordb-shard-sxj-0:31000,falkordb-shard-sxj-1:31001"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset CURRENT_SHARD_ADVERTISED_PORT
      }
      After "un_setup"

      It "exits with error when failed to get host ip of pod"
        When run init_current_comp_default_nodes_for_scale_out
        The status should be failure
        The stderr should include "Failed to get host ip of pod falkordb-shard-sxj-0"
      End
    End

    Context "when advertised port not found for pod"
      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      extract_obj_ordinal() {
        case "$1" in
          "falkordb-shard-sxj-0")
            echo "0"
            ;;
          "falkordb-shard-sxj-1")
            echo "1"
            ;;
        esac
      }

      parse_host_ip_from_built_in_envs() {
        case "$1" in
          "falkordb-shard-sxj-0")
            echo "10.42.0.1"
            ;;
          "falkordb-shard-sxj-1")
            echo "10.42.0.2"
            ;;
        esac
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc.cluster.local,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc.cluster.local"
        export CURRENT_SHARD_ADVERTISED_PORT="falkordb-shard-sxj-0:31000"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset CURRENT_SHARD_ADVERTISED_PORT
      }
      After "un_setup"

      It "exits with error when advertised port not found for pod"
        When run init_current_comp_default_nodes_for_scale_out
        The status should be failure
        The stderr should include "Advertised port not found for pod falkordb-shard-sxj-1"
      End
    End

    Context "when failed to get pod fqdn"
      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      extract_obj_ordinal() {
        case "$1" in
          "falkordb-shard-sxj-0")
            echo "0"
            ;;
          "falkordb-shard-sxj-1")
            echo "1"
            ;;
        esac
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE=""
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset SERVICE_PORT
      }
      After "un_setup"

      It "exits with error when failed to get pod fqdn"
        When run init_current_comp_default_nodes_for_scale_out
        The status should be failure
        The stderr should include "Error: Required environment variable CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE and CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE are not set when initializing current shard default nodes"
      End
    End
  End

  Describe "gen_initialize_redis_cluster_node()"
    Context "when is_primary is true and using advertised ports"
      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
        export ALL_SHARDS_ADVERTISED_PORT="shard-98x@falkordb-shard-98x-redis-advertised-0:32024,falkordb-shard-98x-redis-advertised-1:31318.shard-7hy@falkordb-shard-7hy-redis-advertised-0:32025,falkordb-shard-7hy-redis-advertised-1:31319.shard-jwl@falkordb-shard-jwl-redis-advertised-0:32026,falkordb-shard-jwl-redis-advertised-1:31320"
        declare -gA initialize_redis_cluster_primary_nodes
        declare -gA initialize_redis_cluster_secondary_nodes
        declare -gA initialize_pod_name_to_advertise_host_port_map
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_ADVERTISED_PORT
      }
      After "un_setup"

      It "initializes primary nodes correctly when using advertised ports"
        When call gen_initialize_redis_cluster_node "true"
        The status should be success
        The variable initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"] should equal "10.42.0.1:32024"
        The variable initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"] should equal "10.42.0.3:32025"
        The variable initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"] should equal "10.42.0.5:32026"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-98x-0"] should equal "10.42.0.1:32024"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-7hy-0"] should equal "10.42.0.3:32025"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-jwl-0"] should equal "10.42.0.5:32026"
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-98x-1"] should be blank
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-7hy-1"] should be blank
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-jwl-1"] should be blank
      End
    End

    Context "when is_primary is false and using advertised ports"
      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
        export ALL_SHARDS_ADVERTISED_PORT="shard-98x@falkordb-shard-98x-redis-advertised-0:32024,falkordb-shard-98x-redis-advertised-1:31318.shard-7hy@falkordb-shard-7hy-redis-advertised-0:32025,falkordb-shard-7hy-redis-advertised-1:31319.shard-jwl@falkordb-shard-jwl-redis-advertised-0:32026,falkordb-shard-jwl-redis-advertised-1:31320"
        declare -gA initialize_redis_cluster_primary_nodes
        declare -gA initialize_redis_cluster_secondary_nodes
        declare -gA initialize_pod_name_to_advertise_host_port_map
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_ADVERTISED_PORT
      }
      After "un_setup"

      It "initializes secondary nodes correctly when using advertised ports"
        When call gen_initialize_redis_cluster_node "false"
        The status should be success
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-98x-1"] should equal "10.42.0.2:31318"
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-7hy-1"] should equal "10.42.0.4:31319"
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-jwl-1"] should equal "10.42.0.6:31320"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-98x-1"] should equal "10.42.0.2:31318"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-7hy-1"] should equal "10.42.0.4:31319"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-jwl-1"] should equal "10.42.0.6:31320"
        The variable initialize_redis_cluster_primary_nodes['falkordb-shard-98x-0'] should be blank
        The variable initialize_redis_cluster_primary_nodes['falkordb-shard-7hy-0'] should be blank
        The variable initialize_redis_cluster_primary_nodes['falkordb-shard-jwl-0'] should be blank
      End
    End

    Context "when is_primary is true and not using advertised ports"
      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
        export SERVICE_PORT="6379"
        declare -gA initialize_redis_cluster_primary_nodes
        declare -gA initialize_redis_cluster_secondary_nodes
        declare -gA initialize_pod_name_to_advertise_host_port_map
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "initializes primary nodes correctly when not using advertised ports"
        When call gen_initialize_redis_cluster_node "true"
        The status should be success
        The variable initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"] should equal "falkordb-shard-98x-0.namespace.svc.cluster.local:6379"
        The variable initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"] should equal "falkordb-shard-7hy-0.namespace.svc.cluster.local:6379"
        The variable initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"] should equal "falkordb-shard-jwl-0.namespace.svc.cluster.local:6379"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-98x-0"] should equal "falkordb-shard-98x-0.namespace.svc.cluster.local:6379"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-7hy-0"] should equal "falkordb-shard-7hy-0.namespace.svc.cluster.local:6379"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-jwl-0"] should equal "falkordb-shard-jwl-0.namespace.svc.cluster.local:6379"
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-98x-1"] should be blank
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-7hy-1"] should be blank
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-jwl-1"] should be blank
      End
    End

    Context "when is_primary is false and not using advertised ports"
      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
        export SERVICE_PORT="6379"
        declare -gA initialize_redis_cluster_primary_nodes
        declare -gA initialize_redis_cluster_secondary_nodes
        declare -gA initialize_pod_name_to_advertise_host_port_map
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "initializes secondary nodes correctly when not using advertised ports"
        When call gen_initialize_redis_cluster_node "false"
        The status should be success
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-98x-1"] should equal "falkordb-shard-98x-1.namespace.svc.cluster.local:6379"
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-7hy-1"] should equal "falkordb-shard-7hy-1.namespace.svc.cluster.local:6379"
        The variable initialize_redis_cluster_secondary_nodes["falkordb-shard-jwl-1"] should equal "falkordb-shard-jwl-1.namespace.svc.cluster.local:6379"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-98x-1"] should equal "falkordb-shard-98x-1.namespace.svc.cluster.local:6379"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-7hy-1"] should equal "falkordb-shard-7hy-1.namespace.svc.cluster.local:6379"
        The variable initialize_pod_name_to_advertise_host_port_map["falkordb-shard-jwl-1"] should equal "falkordb-shard-jwl-1.namespace.svc.cluster.local:6379"
        The variable initialize_redis_cluster_primary_nodes['falkordb-shard-98x-0'] should be blank
        The variable initialize_redis_cluster_primary_nodes['falkordb-shard-7hy-0'] should be blank
        The variable initialize_redis_cluster_primary_nodes['falkordb-shard-jwl-0'] should be blank
      End
    End

    Context "when failed to get ordinal of min lexicographical pod"
      extract_obj_ordinal() {
        return 1
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
      }
      After "un_setup"

      It "returns error when failed to get ordinal of min lexicographical pod"
        When call gen_initialize_redis_cluster_node "true"
        The status should be failure
        The error should include "Failed to get the ordinal of the min lexicographical pod falkordb-shard-7hy-0 in gen_initialize_redis_cluster_node"
      End
    End

    Context "when failed to get host ip of pod"
      redis_config_get() {
        echo "cluster-announce-ip"
        echo ""
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
        export ALL_SHARDS_ADVERTISED_PORT="shard-98x@falkordb-shard-98x-redis-advertised-0:32024,redis-shar
d-98x-redis-advertised-1:31318.shard-7hy@falkordb-shard-7hy-redis-advertised-0:32025,falkordb-shard-7hy-redis-advertised-1:31319.shard-jwl@falkordb-shard-jwl-redis-advertised-0:32026,falkordb-shard-jwl-redis-advertised-1:31320"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_ADVERTISED_PORT
      }
      After "un_setup"

      It "exits with error when failed to get host ip of pod"
        When run gen_initialize_redis_cluster_node "true"
        The status should be failure
        The stderr should include "Failed to get host IP for pod: falkordb-shard-98x-0"
      End
    End

    Context "when failed to get all shard pod fqdns"
      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED=""
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns error when failed to get all shard pod fqdns"
        When call gen_initialize_redis_cluster_node "true"
        The status should be failure
        The error should include "Error: Required environment variable ALL_SHARDS_POD_NAME_LIST_COMBINED and ALL_SHARDS_POD_FQDN_LIST_COMBINED are not set when generating redis cluster nodes"
      End
    End

  End

  Describe "gen_initialize_redis_cluster_primary_node()"
    It "calls gen_initialize_redis_cluster_node with 'true'"
      gen_initialize_redis_cluster_node() {
        [ "$1" = "true" ]
      }
      When call gen_initialize_redis_cluster_primary_node
      The status should be success
    End
  End

  Describe "gen_initialize_redis_cluster_secondary_nodes()"
    It "calls gen_initialize_redis_cluster_node with 'false'"
      gen_initialize_redis_cluster_node() {
        [ "$1" = "false" ]
      }
      When call gen_initialize_redis_cluster_secondary_nodes
      The status should be success
    End
  End

  Describe "initialize_redis_cluster()"
    Context "when ALL_SHARDS_POD_NAME_LIST_COMBINED or ALL_SHARDS_POD_FQDN_LIST_COMBINED is empty"
      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED=""
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED=""
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
      }
      After "un_setup"

      It "exits with error when ALL_SHARDS_POD_NAME_LIST_COMBINED or ALL_SHARDS_POD_FQDN_LIST_COMBINED is empty"
        When run initialize_redis_cluster
        The status should be failure
        The stderr should include "Error: Required environment variable ALL_SHARDS_POD_NAME_LIST_COMBINED and ALL_SHARDS_POD_FQDN_LIST_COMBINED are not set when initializing redis cluster"
      End
    End

    Context "when failed to get primary nodes or primary nodes count is less than 3"
      gen_initialize_redis_cluster_primary_node() {
        declare -gA initialize_redis_cluster_primary_nodes
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
      }
      After "un_setup"

      It "exits with error when failed to get primary nodes or primary nodes count is less than 3"
        When run initialize_redis_cluster
        The status should be failure
        The stderr should include "Failed to get primary nodes or the primary nodes count is less than 3"
      End
    End

    Context "when failed to create falkordb cluster when initializing"
      gen_initialize_redis_cluster_primary_node() {
        declare -gA initialize_redis_cluster_primary_nodes
        initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"]="10.42.0.1:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"]="10.42.0.3:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"]="10.42.0.5:6379"
      }

      check_initialize_nodes_ready() {
        return 0
      }

      create_redis_cluster() {
        return 1
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
      }
      After "un_setup"

      It "exits with error when failed to create falkordb cluster when initializing"
        When run initialize_redis_cluster
        The status should be failure
        The stderr should include "Failed to create falkordb cluster when initializing"
      End
    End

    Context "when failed to check slots covered"
      gen_initialize_redis_cluster_primary_node() {
        declare -gA initialize_redis_cluster_primary_nodes
        initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"]="10.42.0.1:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"]="10.42.0.3:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"]="10.42.0.5:6379"
      }

      check_initialize_nodes_ready() {
        return 0
      }

      create_redis_cluster() {
        return 0
      }

      check_slots_covered() {
        return 1
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "exits with error when failed to check slots covered"
        When run initialize_redis_cluster
        The status should be failure
        The stderr should include "Failed to create falkordb cluster when checking slots covered"
        The stdout should include "FalkorDB cluster initialized primary nodes successfully, cluster nodes: 10.42.0.5:6379 10.42.0.3:6379 10.42.0.1:6379"
      End
    End

    Context "when no secondary nodes to initialize"
      gen_initialize_redis_cluster_primary_node() {
        declare -gA initialize_redis_cluster_primary_nodes
        initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"]="10.42.0.1:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"]="10.42.0.3:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"]="10.42.0.5:6379"
      }

      check_initialize_nodes_ready() {
        return 0
      }

      create_redis_cluster() {
        return 0
      }

      check_slots_covered() {
        return 0
      }

      gen_initialize_redis_cluster_secondary_nodes() {
        declare -gA initialize_redis_cluster_secondary_nodes
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns when no secondary nodes to initialize"
        When run initialize_redis_cluster
        The status should be success
        The output should include "No secondary nodes to initialize"
      End
    End

    Context "when failed to find the mapping primary node for secondary node"
      gen_initialize_redis_cluster_primary_node() {
        declare -gA initialize_redis_cluster_primary_nodes
        initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"]="10.42.0.1:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"]="10.42.0.3:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"]="10.42.0.5:6379"
      }

      check_initialize_nodes_ready() {
        return 0
      }

      create_redis_cluster() {
        return 0
      }

      check_slots_covered() {
        return 0
      }

      gen_initialize_redis_cluster_secondary_nodes() {
        declare -gA initialize_redis_cluster_secondary_nodes
        initialize_redis_cluster_secondary_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      declare -gA initialize_pod_name_to_advertise_host_port_map
      initialize_pod_name_to_advertise_host_port_map=()

      It "exits with error when failed to find the mapping primary node for secondary node"
        When run initialize_redis_cluster
        The status should be failure
        The stderr should include "Failed to find the mapping primary node for secondary node: falkordb-shard-98x-1"
        The stdout should include "FalkorDB cluster initialized primary nodes successfully, cluster nodes: 10.42.0.5:6379 10.42.0.3:6379 10.42.0.1:6379"
        The stdout should include "FalkorDB cluster check primary nodes slots covered successfully"
      End
    End

    Context "when failed to get the cluster id from cluster nodes of the mapping primary node"
      gen_initialize_redis_cluster_primary_node() {
        declare -gA initialize_redis_cluster_primary_nodes
        initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"]="10.42.0.1:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"]="10.42.0.3:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"]="10.42.0.5:6379"
      }

      check_initialize_nodes_ready() {
        return 0
      }

      create_redis_cluster() {
        return 0
      }

      check_slots_covered() {
        return 0
      }

      gen_initialize_redis_cluster_secondary_nodes() {
        declare -gA initialize_redis_cluster_secondary_nodes
        initialize_redis_cluster_secondary_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      declare -gA initialize_pod_name_to_advertise_host_port_map
      initialize_pod_name_to_advertise_host_port_map["falkordb-shard-98x-0"]="10.42.0.1:6379"

      get_cluster_id() {
        echo ""
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "exits with error when failed to get the cluster id from cluster nodes of the mapping primary node"
        When run initialize_redis_cluster
        The status should be failure
        The stderr should include "Failed to get the cluster id from cluster nodes of the mapping primary node: 10.42.0.1:6379"
        The stdout should include "mapping_primary_fqdn: 10.42.0.1, mapping_primary_endpoint_with_port: 10.42.0.1:6379, mapping_primary_cluster_id: "
      End
    End

    Context "when failed to initialize the secondary node"
      gen_initialize_redis_cluster_primary_node() {
        declare -gA initialize_redis_cluster_primary_nodes
        initialize_redis_cluster_primary_nodes["falkordb-shard-98x-0"]="10.42.0.1:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-7hy-0"]="10.42.0.3:6379"
        initialize_redis_cluster_primary_nodes["falkordb-shard-jwl-0"]="10.42.0.5:6379"
      }

      check_initialize_nodes_ready() {
        return 0
      }

      create_redis_cluster() {
        return 0
      }

      check_slots_covered() {
        return 0
      }

      gen_initialize_redis_cluster_secondary_nodes() {
        declare -gA initialize_redis_cluster_secondary_nodes
        initialize_redis_cluster_secondary_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      declare -gA initialize_pod_name_to_advertise_host_port_map
      initialize_pod_name_to_advertise_host_port_map["falkordb-shard-98x-0"]="10.42.0.1:6379"

      get_cluster_id() {
        echo "cluster_id_123"
      }

      secondary_replicated_to_primary() {
        return 1
      }

      setup() {
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset SERVICE_PORT
      }
      After "un_setup"

      It "exits with error when failed to initialize the secondary node"
        When run initialize_redis_cluster
        The status should be failure
        The stderr should include "Failed to initialize the secondary node falkordb-shard-98x-1, secondary replicated output:"
        The stdout should include "mapping_primary_fqdn: 10.42.0.1, mapping_primary_endpoint_with_port: 10.42.0.1:6379, mapping_primary_cluster_id: cluster_id_123"
      End
    End
  End

  Describe "fix_unstable_cluster_and_defer()"
    Context "when the cluster slots are already covered"
      check_slots_covered() {
        return 0
      }

      fix_cluster_slots() {
        echo "fix_cluster_slots should not be called"
        return 0
      }

      It "returns success without running cluster fix"
        When call fix_unstable_cluster_and_defer "10.42.0.1:6379"
        The status should be success
        The output should equal ""
      End
    End

    Context "when the node is not in a cluster with every other shard"
      # a node that has not joined the cluster yet: --cluster fix would hand it
      # every slot and leave it serving a cluster of its own
      check_slots_covered() {
        return 1
      }

      check_cluster_knows_other_shards() {
        return 1
      }

      fix_cluster_slots() {
        echo "fix_cluster_slots should not be called"
        return 0
      }

      It "defers without running cluster fix"
        When call fix_unstable_cluster_and_defer "10.42.0.1:6379"
        The status should be failure
        The stdout should not include "fix_cluster_slots should not be called"
        The stderr should include "is not in a cluster with every other shard; not running cluster fix"
      End
    End

    Context "when the cluster is unstable and the fix succeeds"
      check_slots_covered() {
        return 1
      }

      check_cluster_knows_other_shards() {
        return 0
      }

      fix_cluster_slots() {
        echo "fixing $1 on port $2"
        return 0
      }

      It "runs cluster fix and still defers the lifecycle action"
        When call fix_unstable_cluster_and_defer "10.42.0.1:6379"
        The status should be failure
        The stdout should include "fixing 10.42.0.1:6379 on port 6379"
        The stderr should include "FalkorDB Cluster is not stable; run cluster fix and defer lifecycle action for retry."
        The stderr should include "FalkorDB Cluster fix completed"
      End
    End

    Context "when the cluster is unstable and the fix fails"
      check_slots_covered() {
        return 1
      }

      check_cluster_knows_other_shards() {
        return 0
      }

      fix_cluster_slots() {
        return 1
      }

      It "defers the lifecycle action for an operator-visible retry"
        When call fix_unstable_cluster_and_defer "10.42.0.1:6379"
        The status should be failure
        The stderr should include "FalkorDB Cluster fix failed; defer current lifecycle action for operator-visible retry."
      End
    End
  End

  Describe "check_cluster_knows_other_shards()"
    setup() {
      other_undeleted_components=("falkordb-shard-7hy" "falkordb-shard-xgz")
      other_undeleted_component_pod_names=("falkordb-shard-7hy-0" "falkordb-shard-7hy-1" "falkordb-shard-xgz-0" "falkordb-shard-xgz-1")
      other_undeleted_component_nodes=("7hy-0:6379" "7hy-1:6379" "xgz-0:6379" "xgz-1:6379")
    }
    Before "setup"

    # xgz serves every slot in a cluster of its own, as in #30
    get_cluster_info() {
      case "$1" in
        xgz-*) printf "cluster_state:ok\ncluster_known_nodes:2\ncluster_slots_assigned:16384\n" ;;
        *) printf "cluster_state:ok\ncluster_known_nodes:4\ncluster_slots_assigned:16384\n" ;;
      esac
    }

    Context "when every other shard is in the cluster"
      get_cluster_nodes_info() {
        echo "id1 10.42.0.1:6379@16379,falkordb-shard-98x-0.falkordb-shard-98x-headless myself,master - 0 0 1 connected 0-5460"
        echo "id2 10.42.0.2:6379@16379,falkordb-shard-7hy-0.falkordb-shard-7hy-headless master - 0 0 2 connected 5461-10922"
        echo "id3 10.42.0.3:6379@16379,falkordb-shard-xgz-1.falkordb-shard-xgz-headless master - 0 0 3 connected 10923-16383"
      }

      It "succeeds"
        When call check_cluster_knows_other_shards "10.42.0.1" "6379"
        The status should be success
      End
    End

    Context "when a shard formed a cluster of its own"
      # the layout of the restored deployment in #30: two shards in one cluster,
      # the third alone with every slot
      get_cluster_nodes_info() {
        echo "id1 10.42.0.1:6379@16379,falkordb-shard-98x-0.falkordb-shard-98x-headless myself,master - 0 0 1 connected 0-5460"
        echo "id2 10.42.0.2:6379@16379,falkordb-shard-7hy-0.falkordb-shard-7hy-headless master - 0 0 3 connected 5461-16383"
      }

      It "names the missing shard"
        When call check_cluster_knows_other_shards "10.42.0.1" "6379"
        The status should be failure
        The stderr should include "does not know the shards: falkordb-shard-xgz"
        The stderr should not include "falkordb-shard-7hy"
      End
    End

    Context "when a shard has not joined any cluster yet"
      # a shard created alongside the current one: empty nodes that know only
      # themselves, which join by themselves and hold nothing to lose
      get_cluster_info() {
        case "$1" in
          xgz-*) printf "cluster_state:fail\ncluster_known_nodes:1\ncluster_slots_assigned:0\n" ;;
          *) printf "cluster_state:ok\ncluster_known_nodes:4\ncluster_slots_assigned:16384\n" ;;
        esac
      }
      get_cluster_nodes_info() {
        echo "id1 10.42.0.1:6379@16379,falkordb-shard-98x-0.falkordb-shard-98x-headless myself,master - 0 0 1 connected 0-8191"
        echo "id2 10.42.0.2:6379@16379,falkordb-shard-7hy-0.falkordb-shard-7hy-headless master - 0 0 2 connected 8192-16383"
      }

      It "does not wait for it, and keeps its note off stdout"
        When call check_cluster_knows_other_shards "10.42.0.1" "6379"
        The status should be success
        The stdout should equal ""
        The stderr should include "shard falkordb-shard-xgz has not joined any cluster yet"
      End
    End

    Context "when the node is alone and every other shard has joined nothing"
      # skipping unjoined shards must not let a lone node pass as a formed
      # cluster: --cluster fix would hand it every slot
      get_cluster_info() {
        printf "cluster_state:fail\ncluster_known_nodes:1\ncluster_slots_assigned:0\n"
      }
      get_cluster_nodes_info() {
        echo "id1 10.42.0.1:6379@16379,falkordb-shard-98x-0.falkordb-shard-98x-headless myself,master - 0 0 0 connected"
      }

      It "fails"
        When call check_cluster_knows_other_shards "falkordb-shard-98x-0.falkordb-shard-98x-headless" "6379"
        The status should be failure
        The stderr should include "has no live member of any other shard"
      End
    End

    Context "when a shard's only entry has a broken link"
      get_cluster_nodes_info() {
        echo "id1 10.42.0.1:6379@16379,falkordb-shard-98x-0.falkordb-shard-98x-headless myself,master - 0 0 1 connected 0-5460"
        echo "id2 10.42.0.2:6379@16379,falkordb-shard-7hy-0.falkordb-shard-7hy-headless master - 0 0 2 connected 5461-10922"
        echo "id3 10.42.0.3:6379@16379,falkordb-shard-xgz-0.falkordb-shard-xgz-headless master - 0 0 3 disconnected 10923-16383"
      }

      It "does not count it"
        When call check_cluster_knows_other_shards "10.42.0.1" "6379"
        The status should be failure
        The stderr should include "does not know the shards: falkordb-shard-xgz"
      End
    End

    Context "when a shard has no pod listed"
      setup_no_pods() {
        other_undeleted_components=("falkordb-shard-7hy" "falkordb-shard-xgz" "falkordb-shard-new")
      }
      Before "setup_no_pods"

      get_cluster_nodes_info() {
        echo "id1 10.42.0.1:6379@16379,falkordb-shard-98x-0.falkordb-shard-98x-headless myself,master - 0 0 1 connected 0-5460"
        echo "id2 10.42.0.2:6379@16379,falkordb-shard-7hy-0.falkordb-shard-7hy-headless master - 0 0 2 connected 5461-10922"
        echo "id3 10.42.0.3:6379@16379,falkordb-shard-xgz-0.falkordb-shard-xgz-headless master - 0 0 3 connected 10923-16383"
      }

      It "counts it as missing"
        When call check_cluster_knows_other_shards "10.42.0.1" "6379"
        The status should be failure
        The stderr should include "does not know the shards: falkordb-shard-new"
      End
    End

    Context "when the cluster only has a failed entry of a shard"
      # what the rest of the cluster keeps of a shard whose node left for a
      # cluster of its own: its old node ID, in fail state
      get_cluster_nodes_info() {
        echo "id1 10.42.0.1:6379@16379,falkordb-shard-98x-0.falkordb-shard-98x-headless myself,master - 0 0 1 connected 0-5460"
        echo "id2 10.42.0.2:6379@16379,falkordb-shard-7hy-0.falkordb-shard-7hy-headless master - 0 0 2 connected 5461-10922"
        echo "id3 :0@0,falkordb-shard-xgz-0.falkordb-shard-xgz-headless master,fail,noaddr - 0 0 3 disconnected 10923-16383"
      }

      It "does not count it"
        When call check_cluster_knows_other_shards "10.42.0.1" "6379"
        The status should be failure
        The stderr should include "does not know the shards: falkordb-shard-xgz"
      End
    End
  End

  Describe "find_formed_cluster_node()"
    setup() {
      other_undeleted_component_nodes=("new-0.headless:6379" "old-0.headless:6379")
    }
    Before "setup"

    Context "when the first node has not joined anything"
      check_cluster_knows_other_shards() {
        [ "$1" = "old-0.headless" ]
      }

      It "picks the node that is in a cluster with every shard"
        When call find_formed_cluster_node
        The status should be success
        The output should equal "old-0.headless:6379"
      End
    End

    Context "when no node is in a cluster with every shard"
      check_cluster_knows_other_shards() {
        return 1
      }

      It "fails"
        When call find_formed_cluster_node
        The status should be failure
        The output should equal ""
      End
    End
  End

  Describe "scale_out_redis_cluster_shard()"

    # the target of the stability check; find_formed_cluster_node has its own cases
    find_formed_cluster_node() {
      echo "${other_undeleted_component_nodes[0]}"
    }
    Context "when the current shard primary serves a cluster without the other shards"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
      }

      fix_unstable_cluster_and_defer() {
        return 0
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      # a shard alone in its own cluster covers every slot by itself
      check_slots_covered() {
        return 0
      }

      check_cluster_knows_other_shards() {
        return 1
      }

      count_node_slots() {
        echo "16384"
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.h,falkordb-shard-98x-1.h,falkordb-shard-7hy-0.h,falkordb-shard-7hy-1.h"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-98x-0.h,falkordb-shard-98x-1.h"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
      }
      After "un_setup"

      It "fails instead of reporting the shard scaled out"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The stdout should not include "already scaled out"
        The stderr should include "the shards formed separate clusters"
      End
    End

    # the self-heal pre-check and slot accounting are covered by their own Describe
    # blocks; stub them here so each Context exercises only its own scenario.
    fix_unstable_cluster_and_defer() {
      return 0
    }

    count_node_slots() {
      echo "0"
    }

    Context "when required environment variables are not set"
      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME=""
        export ALL_SHARDS_POD_NAME_LIST_COMBINED=""
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED=""
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE=""
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE=""
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
      }
      After "un_setup"

      It "returns error when required environment variables are not set"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The error should include "Error: Required environment variable CURRENT_SHARD_COMPONENT_SHORT_NAME, ALL_SHARDS_POD_NAME_LIST_COMBINED, ALL_SHARDS_POD_FQDN_LIST_COMBINED, CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE and CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE are not set when scale out redis cluster shard"
      End
    End

    Context "when failed to initialize the default primary and secondary nodes for scale out"
      init_current_comp_default_nodes_for_scale_out() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "returns error when failed to initialize the default primary and secondary nodes for scale out"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The error should include "Failed to initialize the default primary and secondary nodes for scale out"
        The stdout should include "skip the pod falkordb-shard-98x-1 as it belongs the component shard-98x"
      End
    End

    Context "when failed to generate primary nodes when scaling out"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node=()
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "returns error when failed to generate primary nodes when scaling out"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The error should include "Failed to generate primary nodes when scaling out"
        The stdout should include "FalkorDB cluster scale out shard default primary and secondary nodes successfully"
      End
    End

    Context "when the current component shard is already scaled out"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 0
      }

      check_cluster_knows_other_shards() {
        return 0
      }

      check_current_shard_other_nodes_are_joined() {
        return 0
      }

      # one shard of two pods: its share is every slot
      count_node_slots() {
        echo "16384"
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns success when the current component shard is already scaled out"
        When call scale_out_redis_cluster_shard
        The status should be success
        The output should include "The current component shard is already scaled out, no need to scale out again."
      End
    End

    Context "when the current component shard has joined but owns no slots"
      # a retry after an interrupted reshard: every slot is covered by the other
      # shards and this shard's nodes are all met, but its primary serves nothing
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
        declare -gA scale_out_shard_default_other_nodes
        scale_out_shard_default_other_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 0
      }

      check_cluster_knows_other_shards() {
        return 0
      }

      check_current_shard_other_nodes_are_joined() {
        return 0
      }

      find_exist_available_node() {
        echo "10.42.0.3:6379"
      }

      check_secondary_replicated_to_primary() {
        return 0
      }

      scale_out_shard_reshard() {
        echo "resharding $3 slots to $2"
        return 0
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
      }
      After "un_setup"

      It "reshards its share of slots instead of reporting it scaled out"
        When call scale_out_redis_cluster_shard
        The status should be success
        The stdout should include "The current component shard has joined the cluster but owns 0 of its 8192 slots, continue to reshard."
        The stdout should not include "The current component shard is already scaled out"
        The stdout should include "resharding 8192 slots to cluster_id_123"
        The stdout should include "FalkorDB cluster scale out shard reshard successfully"
      End
    End

    Context "when the current component shard owns only part of its share"
      # a retry after a reshard interrupted part way: the primary owns some slots,
      # but fewer than its share
      count_node_slots() {
        echo "100"
      }

      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
        declare -gA scale_out_shard_default_other_nodes
        scale_out_shard_default_other_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 0
      }

      check_cluster_knows_other_shards() {
        return 0
      }

      check_current_shard_other_nodes_are_joined() {
        return 0
      }

      find_exist_available_node() {
        echo "10.42.0.3:6379"
      }

      check_secondary_replicated_to_primary() {
        return 0
      }

      scale_out_shard_reshard() {
        echo "resharding $3 slots to $2"
        return 0
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
      }
      After "un_setup"

      It "reshards the rest of its share instead of reporting it scaled out"
        When call scale_out_redis_cluster_shard
        The status should be success
        The stdout should include "The current component shard has joined the cluster but owns 100 of its 8192 slots, continue to reshard."
        The stdout should not include "The current component shard is already scaled out"
        The stdout should include "resharding 8092 slots to cluster_id_123"
        The stdout should include "FalkorDB cluster scale out shard reshard successfully"
      End
    End

    Context "when no exist available node found or cluster status is not ok"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 1
      }

      find_exist_available_node() {
        echo ""
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns error when no exist available node found or cluster status is not ok"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The error should include "No exist available node found or cluster status is not ok"
        The stdout should include "FalkorDB cluster scale out shard default primary and secondary nodes successfully"
      End
    End

    Context "when failed to scale out shard primary node"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 1
      }

      find_exist_available_node() {
        echo "10.42.0.2:6379"
      }

      scale_out_shard_primary_join_cluster() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns error when failed to scale out shard primary node"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The error should include "Failed to scale out shard primary node falkordb-shard-98x-0"
        The stdout should include "FalkorDB cluster scale out shard default primary and secondary nodes successfully"
      End
    End

    Context "when failed to scale out shard secondary node"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
        declare -gA scale_out_shard_default_other_nodes
        scale_out_shard_default_other_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 1
      }

      find_exist_available_node() {
        echo "10.42.0.3:6379"
      }

      scale_out_shard_primary_join_cluster() {
        return 0
      }

      secondary_replicated_to_primary() {
        return 1
      }

      check_secondary_replicated_to_primary_with_retry() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns error when failed to scale out shard secondary node"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The error should include "Failed to scale out shard secondary node falkordb-shard-98x-1"
        The stdout should include "FalkorDB cluster scale out shard primary node falkordb-shard-98x-0 successfully"
        The stdout should include "primary_node_with_port: 10.42.0.1:6379, primary_node_fqdn: 10.42.0.1, mapping_primary_cluster_id: cluster_id_123"
      End
    End

    Context "when secondary add-node fails but topology already converged"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
        declare -gA scale_out_shard_default_other_nodes
        scale_out_shard_default_other_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 1
      }

      find_exist_available_node() {
        echo "10.42.0.3:6379"
      }

      scale_out_shard_primary_join_cluster() {
        return 0
      }

      check_secondary_replicated_to_primary() {
        return 1
      }

      secondary_replicated_to_primary() {
        return 1
      }

      check_secondary_replicated_to_primary_with_retry() {
        [ "$1" = "10.42.0.1" ] && [ "$2" = "6379" ] && [ "$3" = "falkordb-shard-98x-1" ] && [ "$4" = "cluster_id_123" ]
      }

      scale_out_shard_reshard() {
        return 0
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset CURRENT_SHARD_COMPONENT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns success and continues scale out"
        When call scale_out_redis_cluster_shard
        The status should be success
        The output should include "Secondary node falkordb-shard-98x-1 already replicated to primary after add-node retry, treat as success"
        The output should include "FalkorDB cluster scale out shard reshard successfully"
      End
    End

    Context "when failed to scale out shard reshard"
      init_current_comp_default_nodes_for_scale_out() {
        declare -gA scale_out_shard_default_primary_node
        scale_out_shard_default_primary_node["falkordb-shard-98x-0"]="10.42.0.1:6379"
        declare -gA scale_out_shard_default_other_nodes
        scale_out_shard_default_other_nodes["falkordb-shard-98x-1"]="10.42.0.2:6379"
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      check_slots_covered() {
        return 1
      }

      find_exist_available_node() {
        echo "10.42.0.3:6379"
      }

      scale_out_shard_primary_join_cluster() {
        return 0
      }

      secondary_replicated_to_primary() {
        return 0
      }

      scale_out_shard_reshard() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
      }
      After "un_setup"

      It "returns error when failed to scale out shard reshard"
        When call scale_out_redis_cluster_shard
        The status should be failure
        The error should include "Failed to scale out shard reshard"
        The stdout should include "FalkorDB cluster scale out shard secondary node falkordb-shard-98x-1 successfully"
      End
    End
  End

  Describe "scale_in_redis_cluster_shard()"

    # the target of the stability check; find_formed_cluster_node has its own cases
    find_formed_cluster_node() {
      echo "${other_undeleted_component_nodes[0]}"
    }
    # the self-heal pre-check is covered by its own Describe block; stub it here so
    # each Context exercises only its own scenario.
    fix_unstable_cluster_and_defer() {
      return 0
    }

    Context "when required environment variables are not set"
      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME=""
        export ALL_SHARDS_POD_NAME_LIST_COMBINED=""
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED=""
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE=""
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE=""
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
      }
      After "un_setup"

      It "returns 1 when required environment variables are not set"
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "Error: Required environment variable CURRENT_SHARD_COMPONENT_SHORT_NAME, ALL_SHARDS_POD_NAME_LIST_COMBINED, ALL_SHARDS_POD_FQDN_LIST_COMBINED, CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE and CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE are not set when scale in redis cluster shard"
      End
    End

    Context "when the number of shards in the cluster is less than 3 after scaling down"
      find_exist_available_node() {
        echo "falkordb-shard-98x-0.namespace.svc.cluster.local:6379"
      }

      get_current_comp_nodes_for_scale_in() {
        current_comp_primary_node=("falkordb-shard-98x-0.namespace.svc.cluster.local:6379")
        current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-0.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-1.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-jwl-0.falkordb-shard-jwl-headless.kb-system.svc.cluster.local"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl"
        export CLUSTER_NAMESPACE="kb-system"
        export CLUSTER_DOMAIN="cluster.local"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "returns 1 when the number of shards in the cluster is less than 3 after scaling down"
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "The number of shards in the cluster is less than 3 after scaling in, please check."
        The stdout should include "other_undeleted_component_nodes: falkordb-shard-7hy-0.falkordb-shard-7hy-headless.kb-system.svc.cluster.local:6379 falkordb-shard-7hy-1.falkordb-shard-7hy-headless.kb-system.svc.cluster.local:6379 falkordb-shard-jwl-0.falkordb-shard-jwl-headless.kb-system.svc.cluster.local:6379"
      End
    End

    Context "when scaling in redis cluster shard successfully"
      find_exist_available_node() {
        echo "falkordb-shard-98x-0.namespace.svc.cluster.local:6379"
      }

      get_current_comp_nodes_for_scale_in() {
        current_comp_primary_node=("falkordb-shard-98x-0.namespace.svc.cluster.local:6379")
        current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      scale_in_shard_rebalance_to_zero() {
        return 0
      }

      scale_in_shard_del_node() {
        return 0
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1,falkordb-shard-kpl-0,falkordb-shard-kpl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-0.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-1.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-jwl-0.falkordb-shard-jwl-headless.kb-system.svc.cluster.local,falkordb-shard-jwl-1.falkordb-shard-jwl-headless.kb-system.svc.cluster.local,falkordb-shard-kpl-0.falkordb-shard-kpl-headless.kb-system.svc.cluster.local,falkordb-shard-kpl-1.falkordb-shard-kpl-headless.kb-system.svc.cluster.local"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "returns 0 when scaling in redis cluster shard successfully"
        When call scale_in_redis_cluster_shard
        The status should be success
        The output should include "FalkorDB cluster scale in shard rebalance to zero successfully"
        The output should include "FalkorDB cluster scale in shard delete node falkordb-shard-98x-0.namespace.svc.cluster.local:6379 successfully"
        The output should include "FalkorDB cluster scale in shard delete node falkordb-shard-98x-1.namespace.svc.cluster.local:6379 successfully"
      End
    End

    Context "when more nodes are selected than the shard has pods"
      find_exist_available_node() {
        echo "falkordb-shard-7hy-0.namespace.svc.cluster.local:6379"
      }

      get_current_comp_nodes_for_scale_in() {
        current_comp_primary_node=("falkordb-shard-98x-0.namespace.svc.cluster.local:6379" "falkordb-shard-98y-0.namespace.svc.cluster.local:6379")
        current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
      }

      scale_in_shard_rebalance_to_zero() {
        echo "rebalance called"
        return 0
      }

      scale_in_shard_del_node() {
        echo "del-node called"
        return 0
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1,falkordb-shard-kpl-0,falkordb-shard-kpl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-0.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-1.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-jwl-0.falkordb-shard-jwl-headless.kb-system.svc.cluster.local,falkordb-shard-jwl-1.falkordb-shard-jwl-headless.kb-system.svc.cluster.local,falkordb-shard-kpl-0.falkordb-shard-kpl-headless.kb-system.svc.cluster.local,falkordb-shard-kpl-1.falkordb-shard-kpl-headless.kb-system.svc.cluster.local"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset CURRENT_SHARD_COMPONENT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "refuses to drain without rebalancing or deleting any node"
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "Selected 3 cluster nodes (2 primary) to drain but shard falkordb-shard-98x has 2 pods"
        The output should not include "rebalance called"
        The output should not include "del-node called"
      End

      # A retry after an earlier attempt deleted some of the shard's nodes. The
      # view is what the available node lists; each pod reports its own id.
      resume_view=""
      get_cluster_nodes_info() {
        printf '%s\n' "$resume_view"
      }
      get_cluster_id() {
        case "$1" in
          falkordb-shard-98x-0.*) echo "id-98x-0" ;;
          falkordb-shard-98x-1.*) echo "id-98x-1" ;;
          *) return 1 ;;
        esac
      }
      get_pod_service_port_by_network_mode() {
        echo "6379"
      }
      scale_in_shard_del_node() {
        echo "del-node called for $2"
        return 0
      }

      It "finishes when every node of the shard has already left"
        get_current_comp_nodes_for_scale_in() {
          current_comp_primary_node=()
          current_comp_other_nodes=()
        }
        resume_view="id-7hy-0 10.0.0.1:6379@16379,falkordb-shard-7hy-0.x myself,master - 0 1 1 connected 0-16383"
        When call scale_in_redis_cluster_shard
        The status should be success
        The output should include "falkordb-shard-98x-0 (id-98x-0) has already left the cluster"
        The output should include "falkordb-shard-98x-1 (id-98x-1) has already left the cluster"
        The output should not include "rebalance called"
        The output should not include "del-node called"
      End

      It "deletes the slotless node an earlier attempt left behind"
        get_current_comp_nodes_for_scale_in() {
          current_comp_primary_node=()
          current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
        }
        resume_view="id-7hy-0 10.0.0.1:6379@16379,falkordb-shard-7hy-0.x myself,master - 0 1 1 connected 0-16383
id-98x-1 10.0.0.9:6379@16379,falkordb-shard-98x-1.x slave id-98x-0 0 1 1 connected"
        When call scale_in_redis_cluster_shard
        The status should be success
        The output should include "falkordb-shard-98x-0 (id-98x-0) has already left the cluster"
        The output should include "del-node called for id-98x-1"
        The output should not include "del-node called for id-98x-0"
        The output should not include "rebalance called"
      End

      It "refuses when a node of the shard that was not selected still owns slots"
        get_current_comp_nodes_for_scale_in() {
          current_comp_primary_node=()
          current_comp_other_nodes=()
        }
        resume_view="id-7hy-0 10.0.0.1:6379@16379,falkordb-shard-7hy-0.x myself,master - 0 1 1 connected 0-12287
id-98x-0 10.0.0.8:6379@16379,falkordb-shard-98x-0-unmatched.x master - 0 1 2 connected 12288-16383"
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "falkordb-shard-98x-0 (id-98x-0) still owns or is moving slots"
        The output should not include "rebalance called"
        The output should not include "del-node called"
      End

      It "refuses when the cluster nodes view is empty"
        get_current_comp_nodes_for_scale_in() {
          current_comp_primary_node=()
          current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
        }
        resume_view=""
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "does not list the node itself; refusing to resume scale in"
        The output should not include "has already left the cluster"
        The output should not include "del-node called"
      End

      It "refuses when a pod of the shard cannot report its node id"
        get_current_comp_nodes_for_scale_in() {
          current_comp_primary_node=()
          current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
        }
        get_cluster_id() {
          return 1
        }
        resume_view="id-7hy-0 10.0.0.1:6379@16379,falkordb-shard-7hy-0.x myself,master - 0 1 1 connected 0-16383"
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "Cannot read the node id of falkordb-shard-98x-0"
        The output should not include "del-node called"
      End
    End

    Context "when failed to rebalance the cluster for the current component when scaling in"
      find_exist_available_node() {
        echo "falkordb-shard-98x-0.namespace.svc.cluster.local:6379"
      }

      get_current_comp_nodes_for_scale_in() {
        current_comp_primary_node=("falkordb-shard-98x-0.namespace.svc.cluster.local:6379")
        current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      scale_in_shard_rebalance_to_zero() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1,falkordb-shard-kpl-0,falkordb-shard-kpl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-0.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-7hy-1.falkordb-shard-7hy-headless.kb-system.svc.cluster.local,falkordb-shard-jwl-0.falkordb-shard-jwl-headless.kb-system.svc.cluster.local,falkordb-shard-jwl-1.falkordb-shard-jwl-headless.kb-system.svc.cluster.local,falkordb-shard-kpl-0.falkordb-shard-kpl-headless.kb-system.svc.cluster.local,falkordb-shard-kpl-1.falkordb-shard-kpl-headless.kb-system.svc.cluster.local"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="falkordb-shard-98x-0.falkordb-shard-98x-headless.kb-system.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.kb-system.svc.cluster.local"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export CLUSTER_NAMESPACE="kb-system"
        export CLUSTER_DOMAIN="cluster.local"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "returns 1 when failed to rebalance the cluster for the current component when scaling in"
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "Failed to rebalance the cluster for the current component when scaling in"
        The stdout should include "other_undeleted_component_nodes: falkordb-shard-7hy-0.falkordb-shard-7hy-headless.kb-system.svc.cluster.local:6379 falkordb-shard-7hy-1.falkordb-shard-7hy-headless.kb-system.svc.cluster.local:6379 falkordb-shard-jwl-0.falkordb-shard-jwl-headless.kb-system.svc.cluster.local:6379 falkordb-shard-jwl-1.falkordb-shard-jwl-headless.kb-system.svc.cluster.local:6379 falkordb-shard-kpl-0.falkordb-shard-kpl-headless.kb-system.svc.cluster.local:6379 falkordb-shard-kpl-1.falkordb-shard-kpl-headless.kb-system.svc.cluster.local:6379"
      End
    End

    Context "when failed to delete the node from the cluster when scaling in"
      find_exist_available_node() {
        echo "falkordb-shard-98x-0.namespace.svc.cluster.local:6379"
      }

      get_current_comp_nodes_for_scale_in() {
        current_comp_primary_node=("falkordb-shard-98x-0.namespace.svc.cluster.local:6379")
        current_comp_other_nodes=("falkordb-shard-98x-1.namespace.svc.cluster.local:6379")
      }

      get_cluster_id() {
        echo "cluster_id_123"
      }

      scale_in_shard_rebalance_to_zero() {
        return 0
      }

      scale_in_shard_del_node() {
        return 1
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1,falkordb-shard-kpl-0,falkordb-shard-kpl-1"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="10.42.0.1,10.42.0.2,10.42.0.3,10.42.0.4,10.42.0.5,10.42.0.6,10.42.0.7,10.42.0.8"
        export CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE="falkordb-shard-98x-0,falkordb-shard-98x-1"
        export CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE="10.42.0.1,10.42.0.2"
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="172.42.0.1,172.42.0.2,172.42.0.3,172.42.0.4,172.42.0.5,172.42.0.6,172.42.0.7,172.42.0.8"
        export ALL_SHARDS_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export ALL_SHARDS_DELETING_COMPONENT_LIST=""
        export ALL_SHARDS_UNDELETED_COMPONENT_LIST="falkordb-shard-98x,falkordb-shard-7hy,falkordb-shard-jwl,falkordb-shard-kpl"
        export SERVICE_PORT="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset CURRENT_SHARD_POD_NAME_LIST_EFFECTIVE
        unset CURRENT_SHARD_POD_FQDN_LIST_EFFECTIVE
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_COMPONENT_LIST
        unset ALL_SHARDS_DELETING_COMPONENT_LIST
        unset ALL_SHARDS_UNDELETED_COMPONENT_LIST
      }
      After "un_setup"

      It "returns 1 when failed to delete the node from the cluster when scaling in"
        When call scale_in_redis_cluster_shard
        The status should be failure
        The error should include "Failed to delete the node falkordb-shard-98x-0.namespace.svc.cluster.local:6379 from the cluster when scaling in"
        The stdout should include "FalkorDB cluster scale in shard rebalance to zero successfully"
      End
    End
  End

  Describe "initialize_or_scale_out_redis_cluster()"
    Context "when required environment variables are not set"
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

      It "exits with status 1 when required environment variables are not set"
        When run initialize_or_scale_out_redis_cluster
        The status should be failure
        The stderr should include "Error: Required environment variable ALL_SHARDS_POD_FQDN_LIST_COMBINED and ALL_SHARDS_POD_NAME_LIST_COMBINED and SERVICE_PORT is not set."
      End
    End

    Context "when FalkorDB Cluster is not initialized"
      get_all_shards_pod_fqdns() {
        echo "falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
      }

      check_cluster_initialized() {
        return 1
      }

      initialize_redis_cluster() {
        return 0
      }

      populate_pod_ip_name_list() {
        return 0
      }

      setup() {
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="172.42.0.1,172.42.0.2,172.42.0.3,172.42.0.4,172.42.0.5,172.42.0.6"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
      }
      After "un_setup"

      It "initializes FalkorDB Cluster successfully"
        When run initialize_or_scale_out_redis_cluster
        The status should be success
        The output should include "FalkorDB Cluster not initialized, initializing..."
        The output should include "FalkorDB Cluster initialized successfully"
      End
    End

    Context "when FalkorDB Cluster is already initialized"
      get_all_shards_pod_fqdns() {
        echo "falkordb-shard-98x-0.namespace.svc.cluster.local,falkordb-shard-98x-1.namespace.svc.cluster.local,falkordb-shard-7hy-0.namespace.svc.cluster.local,falkordb-shard-7hy-1.namespace.svc.cluster.local,falkordb-shard-jwl-0.namespace.svc.cluster.local,falkordb-shard-jwl-1.namespace.svc.cluster.local"
      }

      check_cluster_initialized() {
        return 0
      }

      scale_out_redis_cluster_shard() {
        return 0
      }

      sync_acl_for_redis_cluster_shard() {
        return 0
      }

      populate_pod_ip_name_list() {
        return 0
      }

      setup() {
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="172.42.0.1,172.42.0.2,172.42.0.3,172.42.0.4,172.42.0.5,172.42.0.6"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
      }
      After "un_setup"

      It "scales out FalkorDB Cluster shard successfully"
        When run initialize_or_scale_out_redis_cluster
        The status should be success
        The output should include "FalkorDB Cluster already initialized, scaling out the shard..."
        The output should include "FalkorDB Cluster scale out shard successfully"
      End
    End

    Context "when failed to initialize FalkorDB Cluster"
      check_cluster_initialized() {
        return 1
      }

      initialize_redis_cluster() {
        return 1
      }

      setup() {
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="172.42.0.1,172.42.0.2,172.42.0.3,172.42.0.4,172.42.0.5,172.42.0.6"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
      }
      After "un_setup"

      It "exits with status 1 when failed to initialize FalkorDB Cluster"
        When run initialize_or_scale_out_redis_cluster
        The status should be failure
        The stderr should include "Failed to initialize FalkorDB Cluster"
        The stdout should include "FalkorDB Cluster not initialized, initializing.."
      End
    End

    Context "when failed to scale out FalkorDB Cluster shard"
      check_cluster_initialized() {
        return 0
      }

      scale_out_redis_cluster_shard() {
        return 1
      }

      # ACL sync now fails closed when no pod is a trusted source, so stub it
      # to reach the scale-out failure under test.
      sync_acl_for_redis_cluster_shard() {
        return 0
      }

      setup() {
        export ALL_SHARDS_POD_FQDN_LIST_COMBINED="172.42.0.1,172.42.0.2,172.42.0.3,172.42.0.4,172.42.0.5,172.42.0.6"
        export ALL_SHARDS_POD_NAME_LIST_COMBINED="falkordb-shard-98x-0,falkordb-shard-98x-1,falkordb-shard-7hy-0,falkordb-shard-7hy-1,falkordb-shard-jwl-0,falkordb-shard-jwl-1"
      }
      Before "setup"

      un_setup() {
        unset ALL_SHARDS_POD_FQDN_LIST_COMBINED
        unset ALL_SHARDS_POD_NAME_LIST_COMBINED
      }
      After "un_setup"

      It "exits with status 1 when failed to scale out FalkorDB Cluster shard"
        When run initialize_or_scale_out_redis_cluster
        The status should be failure
        The stderr should include "Failed to scale out FalkorDB Cluster shard"
        The stdout should include "FalkorDB Cluster already initialized, scaling out the shard..."
      End
    End
  End

  Describe "sync_acl_for_redis_cluster_shard()"
    # Only a pod that reports cluster_state "ok" and answers ACL LIST is a
    # trusted ACL source; anything else must fail closed rather than let a
    # scaled-out shard start without the cluster's ACL users.
    get_pod_service_port_by_network_mode() {
      echo "6379"
    }

    setup() {
      export ALL_SHARDS_POD_FQDN_LIST_COMBINED="falkordb-shard-98x-0.ns.svc,falkordb-shard-7hy-0.ns.svc"
      export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-jwl-0.ns.svc"
      export SERVICE_PORT="6379"
      export REDIS_DEFAULT_PASSWORD=""
    }
    Before "setup"

    un_setup() {
      unset ALL_SHARDS_POD_FQDN_LIST_COMBINED CURRENT_SHARD_POD_FQDN_LIST SERVICE_PORT REDIS_DEFAULT_PASSWORD
    }
    After "un_setup"

    Context "when reachable pods never report cluster_state ok"
      get_cluster_info_with_retry() {
        case "$1" in
          *98x-0*) printf 'cluster_state:fail\n' ;;
          *) echo "" ;;
        esac
        return 0
      }
      redis-cli() {
        echo "ACL CALL $*" >&2
        printf 'user default on nopass ~* +@all\n'
      }

      It "fails closed without reading ACLs from an untrusted pod"
        When run sync_acl_for_redis_cluster_shard
        The status should be failure
        The stdout should include "Sync ACL rules for redis cluster shard..."
        The stderr should include "Failed to get ACL LIST from other shard pods"
        The stderr should not include "ACL CALL"
      End
    End

    Context "when the source pod is ok but ACL LIST fails"
      get_cluster_info_with_retry() {
        printf 'cluster_state:ok\n'
        return 0
      }
      redis-cli() {
        case "$*" in
          *"ACL LIST"*) return 1 ;;
          *) echo "unexpected $*" >&2 ;;
        esac
      }

      It "does not treat a failed ACL LIST as no rules"
        When run sync_acl_for_redis_cluster_shard
        The status should be failure
        The stdout should include "Sync ACL rules for redis cluster shard..."
        The stderr should include "Failed to get ACL LIST from other shard pods"
        The stderr should not include "No ACL rules found"
        The stderr should not include "unexpected"
      End
    End

    Context "when an ok pod answers ACL LIST with an error reply"
      get_cluster_info_with_retry() {
        printf 'cluster_state:ok\n'
        return 0
      }
      # redis-cli exits 0 on an error reply unless run with -e
      redis-cli() {
        case "$*" in
          *"ACL LIST"*) echo "NOPERM User default has no permissions to run the 'acl|list' command" ;;
          *) echo "unexpected $*" >&2 ;;
        esac
      }

      It "does not take the error reply as the ACL list"
        When run sync_acl_for_redis_cluster_shard
        The status should be failure
        The stdout should include "Sync ACL rules for redis cluster shard..."
        The stderr should include "Failed to get ACL LIST from other shard pods"
        The stderr should not include "unexpected"
      End
    End

    Context "when the first ok pod fails ACL LIST and the next one succeeds"
      get_cluster_info_with_retry() {
        printf 'cluster_state:ok\n'
        return 0
      }
      redis-cli() {
        case "$*" in
          *"-h falkordb-shard-98x-0.ns.svc"*"ACL LIST"*) return 1 ;;
          *"-h falkordb-shard-7hy-0.ns.svc"*"ACL LIST"*) printf 'user default on nopass ~* +@all\nuser appuser on >secret ~* +@all\n' ;;
          *) echo "CALL $*" ;;
        esac
      }

      It "falls through to the next pod and syncs its rules"
        When run sync_acl_for_redis_cluster_shard
        The status should be success
        The stdout should include "Sync ACL rules for redis cluster shard..."
        The stderr should include "CALL -p 6379 -h falkordb-shard-jwl-0.ns.svc ACL SETUSER appuser on >secret ~* +@all"
        The stderr should include "CALL -p 6379 -h falkordb-shard-jwl-0.ns.svc ACL save"
        The stderr should not include "Failed to get ACL LIST"
      End
    End

    Context "when an ok pod returns ACL rules"
      get_cluster_info_with_retry() {
        case "$1" in
          *98x-0*) echo "" ;;
          *) printf 'cluster_state:ok\n' ;;
        esac
        return 0
      }
      redis-cli() {
        case "$*" in
          *"-h falkordb-shard-7hy-0.ns.svc"*"ACL LIST"*) printf 'user default on nopass ~* +@all\nuser appuser on >secret ~* +@all\n' ;;
          *"ACL LIST"*) echo "ACL LIST from wrong pod $*" >&2; return 1 ;;
          *) echo "CALL $*" ;;
        esac
      }

      It "skips the unknown-state pod and syncs non-default users to the shard"
        When run sync_acl_for_redis_cluster_shard
        The status should be success
        The stdout should include "Sync ACL rules for redis cluster shard..."
        The stderr should include "CALL -p 6379 -h falkordb-shard-jwl-0.ns.svc ACL SETUSER appuser on >secret ~* +@all"
        The stderr should include "CALL -p 6379 -h falkordb-shard-jwl-0.ns.svc ACL save"
        The stderr should not include "SETUSER default"
        The stderr should not include "wrong pod"
      End
    End
  End

  Describe "populate_pod_ip_name_list()"
    Context "when successfully resolves all pod FQDNs to IPs"
      get_all_shards_pod_fqdns() { %text
        echo "falkordb-shard-0.falkordb-headless.default.svc.cluster.local,falkordb-shard-1.falkordb-headless.default.svc.cluster.local,falkordb-shard-2.falkordb-headless.default.svc.cluster.local"
      }

      getent() { %text
        local cmd="$1"
        local fqdn="$2"
        if [ "$cmd" = "hosts" ]; then
          case "$fqdn" in
            "falkordb-shard-0.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.1 falkordb-shard-0.falkordb-headless.default.svc.cluster.local"
              ;;
            "falkordb-shard-1.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.2 falkordb-shard-1.falkordb-headless.default.svc.cluster.local"
              ;;
            "falkordb-shard-2.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.3 falkordb-shard-2.falkordb-headless.default.svc.cluster.local"
              ;;
          esac
        fi
      }

      setup() {
        unset KB_CLUSTER_POD_IP_LIST
        unset KB_CLUSTER_POD_NAME_LIST
      }
      Before "setup"

      It "exports comma-separated lists of pod IPs and names"
        When call populate_pod_ip_name_list
        The status should be success
        The variable KB_CLUSTER_POD_IP_LIST should equal "10.0.0.1,10.0.0.2,10.0.0.3"
        The variable KB_CLUSTER_POD_NAME_LIST should equal "falkordb-shard-0,falkordb-shard-1,falkordb-shard-2"
      End
    End

    Context "when some pod FQDNs cannot be resolved"
      get_all_shards_pod_fqdns() { %text
        echo "falkordb-shard-0.falkordb-headless.default.svc.cluster.local,falkordb-shard-1.falkordb-headless.default.svc.cluster.local,falkordb-shard-2.falkordb-headless.default.svc.cluster.local"
      }

      getent() { %text
        local cmd="$1"
        local fqdn="$2"
        if [ "$cmd" = "hosts" ]; then
          case "$fqdn" in
            "falkordb-shard-0.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.1 falkordb-shard-0.falkordb-headless.default.svc.cluster.local"
              ;;
            "falkordb-shard-1.falkordb-headless.default.svc.cluster.local")
              return 1
              ;;
            "falkordb-shard-2.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.3 falkordb-shard-2.falkordb-headless.default.svc.cluster.local"
              ;;
          esac
        fi
      }

      setup() {
        unset KB_CLUSTER_POD_IP_LIST
        unset KB_CLUSTER_POD_NAME_LIST
      }
      Before "setup"

      It "skips unresolvable pods and exports only resolved ones"
        When call populate_pod_ip_name_list
        The status should be success
        The variable KB_CLUSTER_POD_IP_LIST should equal "10.0.0.1,10.0.0.3"
        The variable KB_CLUSTER_POD_NAME_LIST should equal "falkordb-shard-0,falkordb-shard-2"
        The stderr should include "Warning: Failed to resolve IP for pod FQDN"
      End
    End

    Context "when get_all_shards_pod_fqdns fails"
      get_all_shards_pod_fqdns() { %text
        return 1
      }

      setup() {
        unset KB_CLUSTER_POD_IP_LIST
        unset KB_CLUSTER_POD_NAME_LIST
      }
      Before "setup"

      It "returns error status when unable to get FQDNs"
        When call populate_pod_ip_name_list
        The status should be failure
        The stderr should include "Error: Failed to get all shard pod FQDNs"
      End
    End

    Context "when no pod FQDNs are returned"
      get_all_shards_pod_fqdns() { %text
        echo ""
      }

      setup() {
        unset KB_CLUSTER_POD_IP_LIST
        unset KB_CLUSTER_POD_NAME_LIST
      }
      Before "setup"

      It "returns error status when FQDN list is empty"
        When call populate_pod_ip_name_list
        The status should be failure
        The stderr should include "Error: Failed to get all shard pod FQDNs"
      End
    End

    Context "when getent returns empty address"
      get_all_shards_pod_fqdns() { %text
        echo "falkordb-shard-0.falkordb-headless.default.svc.cluster.local,falkordb-shard-1.falkordb-headless.default.svc.cluster.local"
      }

      getent() { %text
        local cmd="$1"
        local fqdn="$2"
        if [ "$cmd" = "hosts" ]; then
          case "$fqdn" in
            "falkordb-shard-0.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.1 falkordb-shard-0.falkordb-headless.default.svc.cluster.local"
              ;;
            "falkordb-shard-1.falkordb-headless.default.svc.cluster.local")
              echo ""
              ;;
          esac
        fi
      }

      setup() {
        unset KB_CLUSTER_POD_IP_LIST
        unset KB_CLUSTER_POD_NAME_LIST
      }
      Before "setup"

      It "skips pods with empty address and exports only valid IPs"
        When call populate_pod_ip_name_list
        The status should be success
        The variable KB_CLUSTER_POD_IP_LIST should equal "10.0.0.1"
        The variable KB_CLUSTER_POD_NAME_LIST should equal "falkordb-shard-0"
        The stderr should include "Warning: Failed to resolve IP for pod FQDN"
      End
    End

    Context "when CURRENT_SHARD_COMPONENT_NAME is set"
      get_all_shards_pod_fqdns() { %text
        echo "falkordb-shard-0.falkordb-headless.default.svc.cluster.local,falkordb-shard-1.falkordb-headless.default.svc.cluster.local,falkordb-shard-98x-0.falkordb-shard-98x-headless.default.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.default.svc.cluster.local"
      }

      getent() { %text
        local cmd="$1"
        local fqdn="$2"
        if [ "$cmd" = "hosts" ]; then
          case "$fqdn" in
            "falkordb-shard-0.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.1 falkordb-shard-0.falkordb-headless.default.svc.cluster.local"
              ;;
            "falkordb-shard-1.falkordb-headless.default.svc.cluster.local")
              echo "10.0.0.2 falkordb-shard-1.falkordb-headless.default.svc.cluster.local"
              ;;
            "falkordb-shard-98x-0.falkordb-shard-98x-headless.default.svc.cluster.local")
              echo "10.0.0.3 falkordb-shard-98x-0.falkordb-shard-98x-headless.default.svc.cluster.local"
              ;;
            "falkordb-shard-98x-1.falkordb-shard-98x-headless.default.svc.cluster.local")
              echo "10.0.0.4 falkordb-shard-98x-1.falkordb-shard-98x-headless.default.svc.cluster.local"
              ;;
          esac
        fi
      }

      setup() {
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-98x"
        export CURRENT_SHARD_COMPONENT_SHORT_NAME="shard-98x"
        export ALL_SHARDS_POD_FQDN_LIST_SHARD_98X="falkordb-shard-98x-0.falkordb-shard-98x-headless.default.svc.cluster.local,falkordb-shard-98x-1.falkordb-shard-98x-headless.default.svc.cluster.local"
        unset KB_CLUSTER_POD_IP_LIST
        unset KB_CLUSTER_POD_NAME_LIST
        unset KB_CLUSTER_COMPONENT_POD_NAME_LIST
        unset KB_CLUSTER_COMPONENT_POD_HOST_IP_LIST
      }
      Before "setup"

      cleanup() {
        unset CURRENT_SHARD_COMPONENT_NAME
        unset CURRENT_SHARD_COMPONENT_SHORT_NAME
        unset ALL_SHARDS_POD_FQDN_LIST_SHARD_98X
      }
      After "cleanup"

      It "exports component-specific pod lists when CURRENT_SHARD_COMPONENT_NAME is set"
        When call populate_pod_ip_name_list
        The status should be success
        The variable KB_CLUSTER_POD_IP_LIST should equal "10.0.0.1,10.0.0.2,10.0.0.3,10.0.0.4"
        The variable KB_CLUSTER_POD_NAME_LIST should equal "falkordb-shard-0,falkordb-shard-1,falkordb-shard-98x-0,falkordb-shard-98x-1"
        The variable KB_CLUSTER_COMPONENT_POD_NAME_LIST should equal "falkordb-shard-98x-0,falkordb-shard-98x-1"
        The variable KB_CLUSTER_COMPONENT_POD_HOST_IP_LIST should equal "10.0.0.3,10.0.0.4"
      End
    End
  End
End
