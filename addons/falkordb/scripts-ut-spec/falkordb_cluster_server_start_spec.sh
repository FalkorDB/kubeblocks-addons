# shellcheck shell=bash
# shellcheck disable=SC2034

# validate_shell_type_and_version defined in shellspec/spec_helper.sh used to validate the expected shell type and version this script needs to run.
if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "redis_cluster_server_start_spec.sh skip cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

# The unit test needs to rely on the common library functions defined in kblib.
# Therefore, we first dynamically generate the required common library files from the kblib library chart.
common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "FalkorDB Cluster Server Start Bash Script Tests"
  # load the scripts to be tested and dependencies
  Include $common_library_file
  Include ../falkordb-cluster-scripts/falkordb-cluster-common.sh
  Include ../falkordb-cluster-scripts/falkordb-cluster-server-start.sh

  init() {
    # override name of redis related file defined in redis-start.sh because default conf /etc/redis/redis.conf does not exist
    redis_real_conf="./redis.conf"
    redis_extra_conf="./redis-extra.conf"
    redis_acl_file="./users.acl"
    redis_acl_file_bak="./users.acl.bak"
    # set ut_mode to true to hack control flow in the script
    ut_mode="true"
  }

  BeforeAll "init"

  cleanup() {
    rm -f $redis_real_conf;
    rm -f $redis_extra_conf;
    rm -f $redis_acl_file;
    rm -f $common_library_file;
  }
  AfterAll 'cleanup'

  clear_announce_override() {
    unset ANNOUNCE_HOSTNAME_OVERRIDE
  }

  Describe "falkordb_server_binary()"
    bin_dir="./falkordb-server-bin"

    server_bin_setup() {
      saved_path="$PATH"
      mkdir -p "$bin_dir"
      printf '#!/bin/sh\n' > "$bin_dir/valkey-server"
      chmod +x "$bin_dir/valkey-server"
    }
    Before 'server_bin_setup'

    server_bin_un_setup() {
      PATH="$saved_path"
      rm -rf "$bin_dir"
      unset FALKORDB_SERVER
    }
    After 'server_bin_un_setup'

    It "runs valkey-server on an image that names it"
      export FALKORDB_SERVER="valkey"
      PATH="$bin_dir:$PATH"
      When call falkordb_server_binary
      The stdout should eq "valkey-server"
    End

    It "runs redis-server on an image that names no server"
      PATH="$bin_dir:$PATH"
      When call falkordb_server_binary
      The stdout should eq "redis-server"
    End

    It "runs redis-server when the image names valkey but has no valkey-server"
      export FALKORDB_SERVER="valkey"
      PATH="/nonexistent"
      When call falkordb_server_binary
      The stdout should eq "redis-server"
    End
  End

  Describe "load_redis_template_conf()"
    setup() {
      echo "" > $redis_extra_conf
    }
    Before 'setup'
    It "appends include directive to redis.conf"
      When call load_redis_template_conf
      The contents of file "$redis_real_conf" should include "include /etc/conf/redis.conf"
      The contents of file "$redis_real_conf" should include "include $redis_extra_conf"
    End

    It "drops what an earlier start or a CONFIG REWRITE left in redis.conf"
      # a container restart keeps the emptyDir that holds redis.conf
      printf '%s\n' "include /etc/conf/redis.conf" "loadmodule /var/lib/falkordb/bin/falkordb.so" "replicaof old-primary 6379" > $redis_real_conf
      When call load_redis_template_conf
      The line 1 of contents of file "$redis_real_conf" should eq "include /etc/conf/redis.conf"
      The line 2 of contents of file "$redis_real_conf" should eq "include $redis_extra_conf"
      The lines of contents of file "$redis_real_conf" should eq 2
    End
  End

  Describe "build_redis_default_accounts()"
    Context 'when all environment variables exist'
      setup() {
        echo "" > $redis_real_conf
        echo "" > $redis_extra_conf
        echo "" > $redis_acl_file
        export REDIS_REPL_PASSWORD="repl_password"
        export REDIS_DEFAULT_PASSWORD="default_password"
      }
      Before 'setup'

      un_setup() {
        unset REDIS_REPL_PASSWORD
        unset REDIS_DEFAULT_PASSWORD
      }
      After 'un_setup'

      It "builds default accounts correctly when all password envs are set"
        When call build_redis_default_accounts
        The status should be success
        The stdout should include "build redis default accounts succeeded!"
        The contents of file "$redis_real_conf" should include "masteruser $REDIS_REPL_USER"
        The contents of file "$redis_real_conf" should include "masterauth $REDIS_REPL_PASSWORD"
        The contents of file "$redis_real_conf" should include "protected-mode yes"
        The contents of file "$redis_real_conf" should include "aclfile /data/users.acl"
        The contents of file "$redis_acl_file" should include "user $REDIS_REPL_USER on +psync +replconf +ping >$REDIS_REPL_PASSWORD"
        The contents of file "$redis_acl_file" should include "user default on >$REDIS_DEFAULT_PASSWORD ~* &* +@all"
      End
    End

    Context 'when default password environment variables exist'
      setup() {
        echo "" > $redis_real_conf
        echo "" > $redis_extra_conf
        echo "" > $redis_acl_file
        export REDIS_DEFAULT_PASSWORD="default_password"
      }
      Before 'setup'

      un_setup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After 'un_setup'

      It "builds default accounts correctly when only default password env is set"
        When call build_redis_default_accounts
        The status should be success
        The stdout should include "build redis default accounts succeeded!"
        The contents of file "$redis_real_conf" should include "protected-mode yes"
        The contents of file "$redis_real_conf" should include "aclfile /data/users.acl"
        The contents of file "$redis_acl_file" should include "user default on >$REDIS_DEFAULT_PASSWORD ~* &* +@all"
      End
    End

    Context 'when all environment variables are not exist'
      setup() {
        echo "" > $redis_real_conf
        echo "" > $redis_extra_conf
        echo "" > $redis_acl_file
      }
      Before 'setup'

      It "disables protected mode when no password env is set"
        When call build_redis_default_accounts
        The status should be success
        The stdout should include "build redis default accounts succeeded!"
        The contents of file "$redis_real_conf" should include "protected-mode no"
      End
    End
  End

  Describe "build_announce_ip_and_port()"
    After "clear_announce_override"
    It "builds announce ip and port correctly when advertised svc is enabled"
      redis_announce_host_value="172.0.0.1"
      redis_announce_port_value="31000"
      When call build_announce_ip_and_port
      The contents of file "$redis_real_conf" should include "replica-announce-port $redis_announce_port_value"
      The contents of file "$redis_real_conf" should include "replica-announce-ip $redis_announce_host_value"
      The stdout should include "redis use advertised svc $redis_announce_host_value:$redis_announce_port_value to announce"
    End

    It "builds announce ip and port correctly when advertised svc is not enabled"
      unset redis_announce_host_value
      unset redis_announce_port_value
      export CURRENT_POD_NAME="redis-redis-0"
      export CURRENT_SHARD_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      When call build_announce_ip_and_port
      The contents of file "$redis_real_conf" should include "replica-announce-ip redis-redis-0.redis-redis.default.svc.cluster.local"
      The stdout should include "redis use kb pod fqdn redis-redis-0.redis-redis.default.svc.cluster.local to announce"
    End

    It "uses override hostname for replica announce when provided"
      unset redis_announce_host_value
      unset redis_announce_port_value
      export CURRENT_POD_NAME="redis-redis-0"
      export CURRENT_SHARD_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      export ANNOUNCE_HOSTNAME_OVERRIDE="external.redis.example.com"
      When call build_announce_ip_and_port
      The contents of file "$redis_real_conf" should include "replica-announce-ip $ANNOUNCE_HOSTNAME_OVERRIDE"
      The stdout should include "announce hostname override is set, using $ANNOUNCE_HOSTNAME_OVERRIDE for replica announce"
    End

    It "exits with error when failed to get current pod fqdn"
      unset redis_announce_host_value
      unset redis_announce_port_value
      export CURRENT_POD_NAME="redis-redis-2"
      export CURRENT_SHARD_POD_FQDN_LIST="redis-redis-0.redis-redis.default,redis-redis-1.redis-redis.default"
      When run build_announce_ip_and_port
      The status should be failure
      The stdout should include "Error: Failed to get current pod: redis-redis-2 fqdn from current shard pod fqdn list: redis-redis-0.redis-redis.default,redis-redis-1.redis-redis.default. Exiting."
    End
  End

  Describe "build_cluster_announce_info()"
    After "clear_announce_override"
    It "builds cluster announce info correctly when advertised svc is enabled"
      redis_announce_host_value="172.0.0.1"
      redis_announce_port_value="31000"
      redis_announce_bus_port_value="31000"
      export CURRENT_POD_NAME="redis-redis-0"
      export CURRENT_SHARD_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      When call build_cluster_announce_info
      The contents of file "$redis_real_conf" should include "cluster-announce-port $redis_announce_port_value"
      The contents of file "$redis_real_conf" should include "cluster-announce-ip $redis_announce_host_value"
      The contents of file "$redis_real_conf" should include "cluster-announce-bus-port $redis_announce_bus_port_value"
      The contents of file "$redis_real_conf" should include "cluster-announce-hostname redis-redis-0.redis-redis.default.svc.cluster.local"
      The contents of file "$redis_real_conf" should include "cluster-preferred-endpoint-type ip"
      The stdout should include "redis cluster use advertised svc $redis_announce_host_value:$redis_announce_port_value@$redis_announce_bus_port_value to announce"

    End

    It "builds cluster announce info correctly when advertised svc is not enabled"
      unset redis_announce_host_value
      unset redis_announce_port_value
      unset redis_announce_bus_port_value
      export CURRENT_POD_IP="172.0.0.5"
      export CURRENT_POD_NAME="redis-redis-0"
      export CURRENT_SHARD_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      When call build_cluster_announce_info
      The contents of file "$redis_real_conf" should include "cluster-announce-ip $CURRENT_POD_IP"
      The contents of file "$redis_real_conf" should include "cluster-announce-hostname redis-redis-0.redis-redis.default.svc.cluster.local"
      The contents of file "$redis_real_conf" should include "cluster-preferred-endpoint-type hostname"
      The stdout should include "redis cluster use pod fqdn redis-redis-0.redis-redis.default.svc.cluster.local to announce"
    End

    It "uses override hostname for cluster announce when provided"
      unset redis_announce_host_value
      unset redis_announce_port_value
      unset redis_announce_bus_port_value
      export CURRENT_POD_IP="172.0.0.6"
      export CURRENT_POD_NAME="redis-redis-0"
      export CURRENT_SHARD_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      export ANNOUNCE_HOSTNAME_OVERRIDE="external.redis.cluster.example.com"
      When call build_cluster_announce_info
      The contents of file "$redis_real_conf" should include "cluster-announce-hostname $ANNOUNCE_HOSTNAME_OVERRIDE"
      The contents of file "$redis_real_conf" should include "cluster-announce-ip $CURRENT_POD_IP"
      The stdout should include "announce hostname override is set, using $ANNOUNCE_HOSTNAME_OVERRIDE for cluster announce"
    End

    It "expands \$(POD_NAME) so each cluster node announces a hostname of its own"
      unset redis_announce_host_value
      unset redis_announce_port_value
      unset redis_announce_bus_port_value
      export CURRENT_POD_IP="172.0.0.6"
      export CURRENT_POD_NAME="redis-redis-1"
      export CURRENT_SHARD_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      export ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).redis.example.com'
      When call build_cluster_announce_info
      The contents of file "$redis_real_conf" should include "cluster-announce-hostname redis-redis-1.redis.example.com"
      The contents of file "$redis_real_conf" should not include 'POD_NAME'
      The stdout should include "announce hostname override is set, using redis-redis-1.redis.example.com for cluster announce"
    End
  End

  Describe "build_redis_cluster_service_port()"
    It "builds redis service port correctly when SERVICE_PORT env is set"
      export SERVICE_PORT="6380"
      export CLUSTER_BUS_PORT="16380"
      When call build_redis_cluster_service_port
      The contents of file "$redis_real_conf" should include "port $SERVICE_PORT"
      The contents of file "$redis_real_conf" should include "cluster-port $CLUSTER_BUS_PORT"
    End

    It "builds redis service port with default value when SERVICE_PORT env is not set"
      unset SERVICE_PORT
      unset CLUSTER_BUS_PORT
      When call build_redis_cluster_service_port
      The contents of file "$redis_real_conf" should include "port 6379"
      The contents of file "$redis_real_conf" should include "cluster-port 16379"
    End
  End

  Describe "build_redis_tls_config()"
    cleanup_tls_env() {
      unset TLS_ENABLED
      unset TLS_MOUNT_PATH
    }
    AfterEach 'cleanup_tls_env'

    It "writes nothing when TLS is disabled"
      TLS_ENABLED="false"
      When call build_redis_tls_config
      The contents of file "$redis_real_conf" should not include "tls-cert-file"
    End

    It "writes the full TLS config when TLS is enabled"
      TLS_ENABLED="true"
      TLS_MOUNT_PATH="/etc/pki/tls"
      When call build_redis_tls_config
      The contents of file "$redis_real_conf" should include "tls-cert-file /etc/pki/tls/tls.crt"
      The contents of file "$redis_real_conf" should include "tls-key-file /etc/pki/tls/tls.key"
      The contents of file "$redis_real_conf" should include "tls-ca-cert-file /etc/pki/tls/ca.crt"
      The contents of file "$redis_real_conf" should include "tls-auth-clients no"
      The contents of file "$redis_real_conf" should include "tls-replication yes"
      # the cluster bus must also be encrypted, otherwise nodes cannot gossip over TLS
      The contents of file "$redis_real_conf" should include "tls-cluster yes"
      The contents of file "$redis_real_conf" should include "port 0"
    End

    It "falls back to the default TLS mount path when TLS_MOUNT_PATH is unset"
      TLS_ENABLED="true"
      unset TLS_MOUNT_PATH
      When call build_redis_tls_config
      The contents of file "$redis_real_conf" should include "tls-cert-file /etc/pki/tls/tls.crt"
    End
  End

  Describe "rebuild_redis_acl_file()"
    It "rebuilds redis acl file by removing specific user lines"
      echo "user default on >default_password" > $redis_acl_file
      echo "user repl_user on >repl_password" >> $redis_acl_file
      echo "user sentinel_user on >sentinel_password" >> $redis_acl_file
      export REDIS_REPL_USER="repl_user"
      export REDIS_SENTINEL_USER="sentinel_user"
      When call rebuild_redis_acl_file
      The status should be success
      The contents of file "$redis_acl_file" should not include "user default on"
      The contents of file "$redis_acl_file" should not include "user repl_user on"
      The contents of file "$redis_acl_file" should not include "user sentinel_user on"
    End

    It "creates an empty redis acl file if it does not exist"
      rm -f $redis_acl_file
      When call rebuild_redis_acl_file
      The path "$redis_acl_file" should be exist
      The contents of file "$redis_acl_file" should eq ""
    End
  End

  Describe "add_extra_falkordb_user_account()"
    Context 'when both username and password are provided'
      setup() {
        echo "" > $redis_acl_file
        export FALKORDB_EXTRA_USER_USERNAME="extra_user"
        export FALKORDB_EXTRA_USER_PASSWORD="extra_password"
        export FALKORDB_EXTRA_USER_ACL="~* +@all"
      }
      Before 'setup'

      un_setup() {
        unset FALKORDB_EXTRA_USER_USERNAME
        unset FALKORDB_EXTRA_USER_PASSWORD
        unset FALKORDB_EXTRA_USER_ACL
      }
      After 'un_setup'

      It "adds extra user to acl file with custom ACL rules"
        When call add_extra_falkordb_user_account
        The status should be success
        The stdout should include "Adding extra FalkorDB user extra_user to ACL file."
        The contents of file "$redis_acl_file" should include "user extra_user on >extra_password ~* +@all"
      End
    End

    Context 'when username and password are provided but ACL is not'
      setup() {
        echo "" > $redis_acl_file
        export FALKORDB_EXTRA_USER_USERNAME="extra_user"
        export FALKORDB_EXTRA_USER_PASSWORD="extra_password"
        unset FALKORDB_EXTRA_USER_ACL
      }
      Before 'setup'

      un_setup() {
        unset FALKORDB_EXTRA_USER_USERNAME
        unset FALKORDB_EXTRA_USER_PASSWORD
      }
      After 'un_setup'

      It "adds extra user with default ACL rules when ACL env is not set"
        When call add_extra_falkordb_user_account
        The status should be success
        The stdout should include "Adding extra FalkorDB user extra_user to ACL file."
        The contents of file "$redis_acl_file" should include "user extra_user on >extra_password ~* +@all"
      End
    End

    Context 'when username or password is not provided'
      setup() {
        echo "" > $redis_acl_file
        unset FALKORDB_EXTRA_USER_USERNAME
        unset FALKORDB_EXTRA_USER_PASSWORD
      }
      Before 'setup'

      It "skips adding extra user when username is missing"
        When call add_extra_falkordb_user_account
        The status should be success
        The stdout should include "No extra FalkorDB user configured, skipping."
        The contents of file "$redis_acl_file" should eq ""
      End
    End

    Context 'when password is missing but username is provided'
      setup() {
        echo "" > $redis_acl_file
        export FALKORDB_EXTRA_USER_USERNAME="extra_user"
        unset FALKORDB_EXTRA_USER_PASSWORD
      }
      Before 'setup'

      un_setup() {
        unset FALKORDB_EXTRA_USER_USERNAME
      }
      After 'un_setup'

      It "skips adding extra user when password is missing"
        When call add_extra_falkordb_user_account
        The status should be success
        The stdout should include "No extra FalkorDB user configured, skipping."
        The contents of file "$redis_acl_file" should eq ""
      End
    End
  End

  Describe "parse_redis_cluster_shard_announce_addr()"
    Context "when both CURRENT_SHARD_ADVERTISED_PORT and CURRENT_SHARD_ADVERTISED_BUS_PORT are set"
      setup() {
        export CURRENT_POD_HOST_IP="172.0.0.1"
        export CURRENT_POD_NAME="redis-redis-0"
        export CURRENT_SHARD_ADVERTISED_PORT="redis-redis-0:31000,redis-redis-1:31001"
        export CURRENT_SHARD_ADVERTISED_BUS_PORT="redis-redis-0:31888,redis-redis-1:31889"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_POD_HOST_IP
        unset CURRENT_POD_NAME
        unset CURRENT_SHARD_ADVERTISED_PORT
        unset CURRENT_SHARD_ADVERTISED_BUS_PORT
      }
      After "un_setup"

      It "parses advertised service correctly"
        When call parse_redis_cluster_shard_announce_addr
        The variable redis_announce_port_value should equal "31000"
        The variable redis_announce_bus_port_value should equal "31888"
        The variable redis_announce_host_value should equal "172.0.0.1"
      End
    End

    Context "when CURRENT_SHARD_ADVERTISED_PORT or CURRENT_SHARD_ADVERTISED_BUS_PORT is not set"
      setup() {
        unset CURRENT_POD_HOST_IP
        unset CURRENT_POD_NAME
        unset CURRENT_SHARD_ADVERTISED_PORT
        unset CURRENT_SHARD_ADVERTISED_BUS_PORT
      }
      Before "setup"

      It "ignores parsing when CURRENT_SHARD_ADVERTISED_PORT and CURRENT_SHARD_ADVERTISED_BUS_PORT are not set"
        When call parse_redis_cluster_shard_announce_addr
        The stdout should include "Environment variable CURRENT_SHARD_ADVERTISED_PORT and CURRENT_SHARD_ADVERTISED_BUS_PORT not found. Ignoring."
      End
    End

    Context "when CURRENT_SHARD_ADVERTISED_BUS_PORT is invalid"
      setup() {
        export CURRENT_POD_HOST_IP="172.0.0.1"
        export CURRENT_POD_NAME="redis-redis-1"
        export CURRENT_SHARD_ADVERTISED_PORT="redis-redis-0:31000,redis-redis-1:31001"
        export CURRENT_SHARD_ADVERTISED_BUS_PORT="redis-redis-0:31888,redis-redis-1"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_POD_HOST_IP
        unset CURRENT_POD_NAME
        unset CURRENT_SHARD_ADVERTISED_PORT
        unset CURRENT_SHARD_ADVERTISED_BUS_PORT
      }
      After "un_setup"

      It "exits with error when CURRENT_SHARD_ADVERTISED_BUS_PORT is invalid"
        When run parse_redis_cluster_shard_announce_addr
        The status should be failure
        The stdout should include "Exiting due to error in CURRENT_SHARD_ADVERTISED_BUS_PORT."
      End
    End
  End

  Describe "get_current_comp_nodes_for_scale_out_replica()"
    Context "when cluster nodes info contains only one line"
      get_cluster_nodes_info() {
        cluster_nodes_info="4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287"
        echo "$cluster_nodes_info"
      }
      It "returns early when cluster nodes info contains only one line"
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="falkordb-shard-sxj,falkordb-shard-abc,falkordb-shard-def"
        When call get_current_comp_nodes_for_scale_out_replica "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The stdout should include "Cluster nodes info contains less than"
        The stdout should include "nodes, returning..."
      End
    End

    # A secondary that met the cluster but never became a replica is a second master
    # of its shard, serving no slots, and CLUSTER NODES lists nodes in no fixed order.
    Context "when the shard has a master that serves no slots"
      get_cluster_nodes_info() {
        echo "7381c6dca033cd1b321922508553fab869a29e 10.42.0.228:6379@16379,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected"
        echo "4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-5460"
        echo "8492e6dca033cd1b321922508553fab869a29f 10.42.0.229:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc master - 0 1711958289570 5 connected 5461-16383"
      }

      setup() {
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="falkordb-shard-sxj,falkordb-shard-abc"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-sxj"
        current_comp_primary_node=()
        current_comp_other_nodes=()
        other_comp_primary_nodes=()
      }
      Before "setup"

      It "puts the master that serves the shard's slots first, even when it is listed second"
        When call get_current_comp_nodes_for_scale_out_replica "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be success
        The stdout should include "current_comp_primary_node: 10.42.0.227#falkordb-shard-sxj-0"
        The variable 'current_comp_primary_node[0]' should equal "10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379"
        The variable 'current_comp_primary_node[1]' should equal "10.42.0.228#falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc:6379@16379"
      End
    End

    # A master that is only importing or migrating a slot does not own it, and one the
    # node cannot reach is not the primary to rejoin.
    Context "when the shard's other master only imports a slot or cannot be reached"
      setup() {
        export ALL_SHARDS_COMPONENT_SHORT_NAMES="falkordb-shard-sxj,falkordb-shard-abc"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-sxj"
        current_comp_primary_node=()
        current_comp_other_nodes=()
        other_comp_primary_nodes=()
      }
      Before "setup"

      It "does not count an importing marker as a slot"
        get_cluster_nodes_info() {
          echo "7381c6dca033cd1b321922508553fab869a29e 10.42.0.228:6379@16379,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected [93-<-4958e6dca033cd1b321922508553fab869a29d]"
          echo "4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-5460"
          echo "8492e6dca033cd1b321922508553fab869a29f 10.42.0.229:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc master - 0 1711958289570 5 connected 5461-16383"
        }
        When call get_current_comp_nodes_for_scale_out_replica "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be success
        The stdout should include "current_comp_primary_node: 10.42.0.227#falkordb-shard-sxj-0"
      End

      It "does not put a disconnected master first, even though it serves slots"
        get_cluster_nodes_info() {
          echo "4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-5460"
          echo "7381c6dca033cd1b321922508553fab869a29e 10.42.0.228:6379@16379,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 6 disconnected 5461-5470"
          echo "8492e6dca033cd1b321922508553fab869a29f 10.42.0.229:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc master - 0 1711958289570 5 connected 5471-16383"
        }
        When call get_current_comp_nodes_for_scale_out_replica "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be success
        The variable 'current_comp_primary_node[0]' should equal "10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379"
        The stdout should include "current_comp_primary_node: 10.42.0.227#falkordb-shard-sxj-0"
      End
    End

    Context "when using advertised ports"
      get_cluster_nodes_info() {
        cluster_nodes_info="4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:31000@32000,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287"$'\n'"7381c6dca033cd1b321922508553fab869a29e 10.42.0.228:31001@32001,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc slave 4958e6dca033cd1b321922508553fab869a29d 0 1711958289570 4 connected"$'\n'"8492e6dca033cd1b321922508553fab869a29f 10.42.0.229:32222@32223,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc master - 0 1711958289570 5 connected 1365-2729 6827-8191 12288-13652"
        echo "$cluster_nodes_info"
      }

      setup() {
        export CURRENT_SHARD_ADVERTISED_PORT="falkordb-shard-sxj-0:31000,falkordb-shard-sxj-1:31001"
        export CURRENT_SHARD_ADVERTISED_BUS_PORT="falkordb-shard-sxj-0:32000,falkordb-shard-sxj-1:32001"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-sxj"
        export current_comp_primary_node=()
        export current_comp_other_nodes=()
        export other_comp_primary_nodes=()
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_ADVERTISED_PORT
        unset CURRENT_SHARD_ADVERTISED_BUS_PORT
        unset cluster_nodes_info
      }
      After "un_setup"

      It "parses current component nodes correctly when using advertised ports"
        When call get_current_comp_nodes_for_scale_out_replica "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The status should be success
        The variable current_comp_primary_node should equal "10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#10.42.0.227:31000@32000"
        The variable current_comp_other_nodes should equal "10.42.0.228#falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc#10.42.0.228:31001@32001"
        The variable other_comp_primary_nodes should equal "10.42.0.229#falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc#10.42.0.229:32222@32223"
        The stdout should include "other_comp_other_nodes: "
      End
    End

    Context "when not using advertised ports"
      get_cluster_nodes_info() {
        cluster_nodes_info="4958e6dca033cd1b321922508553fab869a29d 10.42.0.227:6379@16379,falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc master - 0 1711958289570 4 connected 0-1364 5461-6826 10923-12287"$'\n'"7381c6dca033cd1b321922508553fab869a29e 10.42.0.228:6379@16379,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc slave 4958e6dca033cd1b321922508553fab869a29d 0 1711958289570 4 connected"$'\n'"8492e6dca033cd1b321922508553fab869a29f 10.42.0.229:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc master - 0 1711958289570 5 connected 1365-2729 6827-8191 12288-13652"
        echo "$cluster_nodes_info"
      }
      setup() {
        unset CURRENT_SHARD_ADVERTISED_PORT
        unset CURRENT_SHARD_ADVERTISED_BUS_PORT
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-sxj"
        export SERVICE_PORT="6379"
        export current_comp_primary_node=()
        export current_comp_other_nodes=()
        export other_comp_primary_nodes=()
        export other_comp_other_nodes=()
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_COMPONENT_NAME
        unset SERVICE_PORT
        unset cluster_nodes_info
      }
      After "un_setup"

      It "parses current component nodes correctly when not using advertised ports"
        When call get_current_comp_nodes_for_scale_out_replica "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc" "6379"
        The variable current_comp_primary_node should equal "10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379"
        The variable current_comp_other_nodes should equal "10.42.0.228#falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc:6379@16379"
        The variable other_comp_primary_nodes should equal "10.42.0.229#falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc#falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc:6379@16379"
        The stdout should include "other_comp_other_nodes: "
      End
    End
  End

  Describe "check_and_meet_other_primary_nodes()"
    Context "when other_comp_primary_nodes is empty"
      setup() {
        other_comp_primary_nodes=()
        retry_times=1
        retry_delay_second=1
      }
      Before "setup"

      un_setup() {
        unset other_comp_primary_nodes
        unset retry_times
        unset retry_delay_second
      }
      After "un_setup"

      It "skips checking and correcting other primary nodes"
        When call check_and_meet_other_primary_nodes "primary-node" "6379"
        The status should be success
        The stdout should include "other_comp_primary_nodes is empty, skip check_and_meet_other_primary_nodes"
      End
    End

    Context "when send cluster meet command fails"
      get_cluster_announce_ip() {
        echo "172.0.0.2"
      }

      setup() {
        other_comp_primary_nodes=("172.0.0.1#falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc:6379@16379")
        retry_times=1
        retry_delay_second=1
        export service_port="6379"
      }
      Before "setup"

      un_setup() {
        unset other_comp_primary_nodes
        unset retry_times
        unset retry_delay_second
        unset service_port
      }
      After "un_setup"

      send_cluster_meet() {
        echo "Error"
        return 1
      }

      shutdown_redis_server() {
        echo "shutdown redis cluster server"
        return 0
      }

      It "exits with error when send cluster meet command fails"
        When run check_and_meet_other_primary_nodes "primary-node" "6379"
        The status should be failure
        The stdout should include "shutdown redis cluster server"
        The stderr should include "Failed to meet the node 172.0.0.2:6379 in check_and_meet_other_primary_nodes after retry"
      End
    End
  End

  Describe "meet_known_peer_by_fqdn()"
    get_pod_service_port_by_network_mode() {
      echo "6379"
    }

    Context "when the peer is not reachable yet"
      get_cluster_nodes_info() {
        echo "Failed to execute the get cluster nodes info command" >&2
        echo ""
      }

      It "reports the peer as pending without probe noise on stderr"
        When call meet_known_peer_by_fqdn "falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc" "aaa"
        The status should equal 1
        The stdout should include "peer falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc is not reachable yet"
        The stderr should equal ""
      End
    End

    Context "when the peer announces a new address"
      get_cluster_nodes_info() {
        echo "aaa 10.42.0.99:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc myself,master - 0 0 1 connected 0-5460"
        echo "bbb 10.42.0.12:6379@16379,falkordb-shard-xyz-0.falkordb-shard-xyz-headless.default.svc master,fail? - 0 0 2 connected 5461-10922"
      }

      send_cluster_meet() {
        echo "meet from $1:$2 to $3 $4 $5"
        return 0
      }

      setup() {
        service_port="6379"
      }
      Before "setup"

      It "meets the peer at the address from its own myself entry"
        When call meet_known_peer_by_fqdn "falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc" "aaa"
        The status should be success
        The stdout should include "meet from 127.0.0.1:6379 to 10.42.0.99 6379 16379"
        The stdout should not include "10.42.0.12"
      End
    End

    Context "when the pod was recreated with a new node ID"
      get_cluster_nodes_info() {
        echo "zzz 10.42.0.99:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc myself,master - 0 0 0 connected"
      }

      send_cluster_meet() {
        echo "unexpected meet"
        return 0
      }

      It "leaves the new incarnation alone"
        When call meet_known_peer_by_fqdn "falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc" "aaa"
        The status should equal 2
        The stdout should include "runs node zzz instead of the known aaa"
        The stdout should not include "unexpected meet"
      End
    End

    Context "when the meet fails"
      get_cluster_nodes_info() {
        echo "aaa 10.42.0.99:31000@31888,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc myself,master - 0 0 1 connected"
      }

      send_cluster_meet() {
        echo "meet to $3 $4 $5"
        return 1
      }

      It "reports the peer as pending"
        When call meet_known_peer_by_fqdn "falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc" "aaa"
        The status should equal 1
        The stdout should include "meet to 10.42.0.99 31000 31888"
      End
    End
  End

  Describe "rejoin_known_peers_by_fqdn()"
    setup() {
      export CURRENT_POD_NAME="falkordb-shard-abc-0"
      export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc,falkordb-shard-abc-1.falkordb-shard-abc-headless.default.svc"
      export ALL_SHARDS_POD_FQDN_LIST_SHARD_ABC="falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc,falkordb-shard-abc-1.falkordb-shard-abc-headless.default.svc"
      export ALL_SHARDS_POD_FQDN_LIST_SHARD_XYZ="falkordb-shard-xyz-0.falkordb-shard-xyz-headless.default.svc,falkordb-shard-xyz-1.falkordb-shard-xyz-headless.default.svc"
      service_port="6379"
      rejoin_peer_max_attempts=3
      rm -f ./met_peers
    }
    Before "setup"

    un_setup() {
      unset CURRENT_POD_NAME
      unset CURRENT_SHARD_POD_FQDN_LIST
      unset ALL_SHARDS_POD_FQDN_LIST_SHARD_ABC
      unset ALL_SHARDS_POD_FQDN_LIST_SHARD_XYZ
      unset ANNOUNCE_HOSTNAME_OVERRIDE
      rejoin_peer_max_attempts=12
      rm -f ./met_peers
    }
    After "un_setup"

    Context "when the local node does not know any peer"
      get_cluster_nodes_info() {
        echo "aaa :6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc myself,master - 0 0 0 connected"
      }

      meet_known_peer_by_fqdn() {
        echo "unexpected meet $1"
        return 0
      }

      It "skips the rejoin"
        When call rejoin_known_peers_by_fqdn
        The status should be success
        The stdout should include "local node does not know any peer, skip rejoin known peers"
        The stdout should not include "unexpected meet"
      End
    End

    Context "when every pod restarted with stale peer addresses"
      # the local nodes.conf still records the pre-restart pod IPs; xyz-1 was never part of the cluster
      get_cluster_nodes_info() {
        echo "aaa 10.42.0.99:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc myself,master - 0 0 1 connected 0-8191"
        echo "bbb 10.42.0.11:6379@16379,falkordb-shard-abc-1.falkordb-shard-abc-headless.default.svc slave aaa 0 0 1 connected"
        echo "ccc 10.42.0.12:6379@16379,falkordb-shard-xyz-0.falkordb-shard-xyz-headless.default.svc master - 0 0 2 connected 8192-16383"
      }

      # every peer comes up on the second attempt
      meet_known_peer_by_fqdn() {
        echo "attempt meet $1 as $2"
        if grep -qxF "$1" ./met_peers 2>/dev/null; then
          echo "met $1"
          return 0
        fi
        echo "$1" >> ./met_peers
        return 1
      }

      It "waits for and meets only the known peers with their known node IDs"
        When call rejoin_known_peers_by_fqdn
        The status should be success
        The stdout should include "attempt meet falkordb-shard-abc-1.falkordb-shard-abc-headless.default.svc as bbb"
        The stdout should include "attempt meet falkordb-shard-xyz-0.falkordb-shard-xyz-headless.default.svc as ccc"
        The stdout should include "met falkordb-shard-abc-1.falkordb-shard-abc-headless.default.svc"
        The stdout should include "met falkordb-shard-xyz-0.falkordb-shard-xyz-headless.default.svc"
        The stdout should not include "attempt meet falkordb-shard-abc-0."
        The stdout should not include "attempt meet falkordb-shard-xyz-1."
        The stdout should include "all reachable known peers have been met"
      End
    End

    Context "when a known pod was recreated"
      get_cluster_nodes_info() {
        echo "aaa 10.42.0.99:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc myself,master - 0 0 1 connected 0-16383"
        echo "bbb 10.42.0.11:6379@16379,falkordb-shard-abc-1.falkordb-shard-abc-headless.default.svc slave aaa 0 0 1 connected"
      }

      meet_known_peer_by_fqdn() {
        echo "attempt meet $1"
        return 2
      }

      It "does not retry it"
        When call rejoin_known_peers_by_fqdn
        The status should be success
        The lines of stdout should equal 2
        The stdout should include "all reachable known peers have been met"
      End
    End

    Context "when the announce hostname is overridden"
      get_cluster_nodes_info() {
        echo "aaa 10.42.0.99:6379@16379,falkordb-shard-abc-0.db.example.com myself,master - 0 0 1 connected 0-16383"
        echo "bbb 10.42.0.11:6379@16379,falkordb-shard-abc-1.db.example.com slave aaa 0 0 1 connected"
      }

      meet_known_peer_by_fqdn() {
        echo "met $1 as $2"
        return 0
      }

      It "matches peers by their overridden hostname"
        export ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).db.example.com'
        When call rejoin_known_peers_by_fqdn
        The status should be success
        The stdout should include "met falkordb-shard-abc-1.falkordb-shard-abc-headless.default.svc as bbb"
        The stdout should not include "met falkordb-shard-xyz"
      End
    End

    Context "when a known peer never comes back"
      get_cluster_nodes_info() {
        echo "aaa 10.42.0.99:6379@16379,falkordb-shard-abc-0.falkordb-shard-abc-headless.default.svc myself,master - 0 0 1 connected 0-16383"
        echo "ccc 10.42.0.12:6379@16379,falkordb-shard-xyz-0.falkordb-shard-xyz-headless.default.svc master - 0 0 2 connected"
      }

      meet_known_peer_by_fqdn() {
        echo "attempt meet $1"
        return 1
      }

      It "stops waiting after the bounded number of attempts"
        When call rejoin_known_peers_by_fqdn
        The status should be success
        The lines of stdout should equal 4
        The stdout should include "stopped waiting for known peers: falkordb-shard-xyz-0.falkordb-shard-xyz-headless.default.svc ccc"
      End
    End
  End

  Describe "scale_redis_cluster_replica()"
    rejoin_known_peers_by_fqdn() {
      echo "rejoin known peers by fqdn"
    }

    # a clean node that only knows itself: add-node runs
    repair_partially_joined_secondary() {
      return 2
    }

    # the local node is a replica of the intended primary: nothing to repair
    local_node_role_is_settled() {
      return 0
    }

    Context "when redis server is not ready"
      check_redis_server_ready_with_retry() {
        return 1
      }

      It "exits when redis server is not ready"
        When run scale_redis_cluster_replica
        The status should be failure
        The stderr should include "FalkorDB server is not ready, exit scale out replica..."
      End
    End

    Context "when current pod is already in the cluster"
      check_redis_server_ready_with_retry() {
        return 0
      }

      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      check_node_in_cluster_with_retry() {
        return 0
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_POD_NAME="falkordb-shard-sxj-0"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_POD_NAME
      }
      After "un_setup"

      It "exits when current pod is already in the cluster"
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should include "Node falkordb-shard-sxj-0 is already in the cluster, skipping scale out replica..."
      End
    End

    Context "when current pod is primary node"
      check_redis_server_ready_with_retry() {
        return 0
      }

      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      check_node_in_cluster_with_retry() {
        return 0
      }

      check_and_meet_other_primary_nodes() {
        true
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_POD_NAME="falkordb-shard-sxj-0"
        export CURRENT_SHARD_COMPONENT_NAME="falkordb-shard-sxj"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_POD_NAME
        unset CURRENT_SHARD_COMPONENT_NAME
      }
      After "un_setup"

      It "checks and corrects other primary nodes when current pod is primary node"
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should include "Current pod falkordb-shard-sxj-0 is primary node, check and correct other primary nodes..."
      End
    End

    Context "when current pod is not in the cluster"
      check_redis_server_ready_with_retry() {
        return 0
      }

      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      check_node_in_cluster_with_retry() {
        return 1
      }

      get_cluster_id_with_retry() {
        echo "4958e6dca033cd1b321922508553fab869a29d"
      }

      forget_stale_nodes_for_pod() {
        return 0
      }

      secondary_replicated_to_primary() {
        echo "OK"
        return 0
      }

      check_node_in_cluster() {
        return 0
      }

      get_cluster_announce_ip_with_retry() {
        echo "10.42.0.227"
      }

      send_cluster_meet_with_retry() {
        return 0
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
        export service_port="6379"
        ut_mode="true"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset CURRENT_POD_NAME
        unset service_port
        unset ut_mode
      }
      After "un_setup"

      It "scales out replica successfully"
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should include "Node falkordb-shard-sxj-1 is successfully added to the cluster."
      End
    End

    Context "when current pod was recreated and a stale fail entry exists"
      check_redis_server_ready_with_retry() {
        return 0
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "$2.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      get_cluster_id_with_retry() {
        if [ "$1" = "127.0.0.1" ]; then
          echo "new-node-id"
        else
          echo "primary-cluster-id"
        fi
      }

      check_node_in_cluster_with_retry() {
        echo "membership check with node id: $4"
        # the stale fail entry of the previous incarnation must not satisfy the check
        return 1
      }

      forget_stale_nodes_for_pod() {
        echo "forget_stale_nodes_for_pod called with pod: $3, current node id: $4"
        return 0
      }

      secondary_replicated_to_primary() {
        echo "OK"
        return 0
      }

      scale_out_replica_send_meet() {
        return 0
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
        export service_port="6379"
        ut_mode="true"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset CURRENT_POD_NAME
        unset service_port
      }
      After "un_setup"

      It "forgets the stale entry and rejoins the cluster as replica"
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should include "membership check with node id: new-node-id"
        The stdout should include "forget_stale_nodes_for_pod called with pod: falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc, current node id: new-node-id"
        The stdout should include "All primary nodes have been successfully met"
      End
    End

    Context "when getting the cluster topology"
      check_redis_server_ready_with_retry() {
        return 0
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "$2.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        echo "queried cluster view of: $1"
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        export CURRENT_POD_NAME="falkordb-shard-sxj-0"
        export service_port="6379"
        ut_mode="true"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset CURRENT_POD_NAME
        unset service_port
      }
      After "un_setup"

      It "prefers the cluster view of other pods over its own"
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should include "queried cluster view of: falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        The stdout should not include "queried cluster view of: falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc"
        The stdout should include "current_comp_primary_node is empty, skip scale out replica"
      End

      rejoin_precedes_topology_lookup() {
        local rejoin_line lookup_line
        rejoin_line=$(echo "$rejoin_precedes_topology_lookup" | grep -n "rejoin known peers by fqdn" | head -1 | cut -d: -f1)
        lookup_line=$(echo "$rejoin_precedes_topology_lookup" | grep -n "queried cluster view of" | head -1 | cut -d: -f1)
        [ -n "$rejoin_line" ] && [ -n "$lookup_line" ] && [ "$rejoin_line" -lt "$lookup_line" ]
      }

      It "re-meets the known peers before looking up the topology"
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should satisfy rejoin_precedes_topology_lookup
      End
    End

    Context "when failed to get cluster id of primary node"
      check_redis_server_ready_with_retry() {
        return 0
      }

      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      check_node_in_cluster_with_retry() {
        return 1
      }

      get_cluster_id_with_retry() {
        return 1
      }

      shutdown_redis_server() {
        true
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
        export service_port="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset CURRENT_POD_NAME
        unset service_port
      }
      After "un_setup"

      It "exits with error when failed to get cluster id of primary node"
        When run scale_redis_cluster_replica
        The status should be failure
        The stdout should include "FalkorDB server is ready, continue to scale out replica"
        The stderr should include "Failed to get the cluster id of the primary node falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379"
      End

      It "keeps a node that is a replica already running, so it can be promoted by hand"
        local_node_is_replica() { return 0; }
        shutdown_redis_server() { echo "shutdown called"; }
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should include "can not be reached, keep falkordb-shard-sxj-1 running as its replica"
        The stdout should not include "shutdown called"
      End

      It "still shuts down a rebuilt instance that can not reach the primary"
        local_node_is_replica() { return 0; }
        is_rebuild_instance() { return 0; }
        shutdown_redis_server() { echo "shutdown called"; }
        When run scale_redis_cluster_replica
        The status should be failure
        The stdout should include "shutdown called"
        The stderr should include "Failed to get the cluster id of the primary node"
      End
    End

    Context "when failed to add current node as replica"
      check_redis_server_ready_with_retry() {
        return 0
      }

      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      check_node_in_cluster_with_retry() {
        return 1
      }

      get_cluster_id_with_retry() {
        echo "4958e6dca033cd1b321922508553fab869a29d"
      }

      forget_stale_nodes_for_pod() {
        return 0
      }

      secondary_replicated_to_primary() {
        echo "Error"
        return 1
      }

      shutdown_redis_server() {
        true
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
        export service_port="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset CURRENT_POD_NAME
        unset service_port
      }
      After "un_setup"

      It "exits with error when failed to add current node as replica"
        When run scale_redis_cluster_replica
        The status should be failure
        The stdout should include "FalkorDB server is ready, continue to scale out replica"
        The stderr should include "Failed to add the node falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc to the cluster in scale_redis_cluster_replica"
      End
    End

    Context "when success to meet primary node"
      check_redis_server_ready_with_retry() {
        return 0
      }

      min_lexicographical_order_pod() {
        echo "falkordb-shard-sxj-0"
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      check_node_in_cluster_with_retry() {
        return 1
      }

      get_cluster_id_with_retry() {
        echo "4958e6dca033cd1b321922508553fab869a29d"
      }

      forget_stale_nodes_for_pod() {
        return 0
      }

      secondary_replicated_to_primary() {
        echo "OK"
        return 0
      }

      check_node_in_cluster() {
        return 1
      }

      get_cluster_announce_ip_with_retry() {
        echo "10.42.0.227"
      }

      scale_out_replica_send_meet() {
        return 0
      }

      shutdown_redis_server() {
        true
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
        export service_port="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset CURRENT_POD_NAME
        unset service_port
      }
      After "un_setup"

      It "when success to meet primary node"
        When run scale_redis_cluster_replica
        The status should be success
        The stdout should include "FalkorDB server is ready, continue to scale out replica"
      End
    End

    Context "when a previous join attempt left the node half joined"
      check_redis_server_ready_with_retry() {
        return 0
      }

      get_target_pod_fqdn_from_pod_fqdn_vars() {
        echo "$2.falkordb-shard-sxj-headless.default.svc"
      }

      get_current_comp_nodes_for_scale_out_replica() {
        current_comp_primary_node+=("10.42.0.227#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc#falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc:6379@16379")
      }

      check_node_in_cluster_with_retry() {
        return 1
      }

      get_cluster_id_with_retry() {
        echo "primary-cluster-id"
      }

      forget_stale_nodes_for_pod() {
        return 0
      }

      setup() {
        export CURRENT_SHARD_POD_NAME_LIST="falkordb-shard-sxj-0,falkordb-shard-sxj-1"
        export CURRENT_SHARD_POD_FQDN_LIST="falkordb-shard-sxj-0.falkordb-shard-sxj-headless.default.svc,falkordb-shard-sxj-1.falkordb-shard-sxj-headless.default.svc"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
        export service_port="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_SHARD_POD_NAME_LIST
        unset CURRENT_SHARD_POD_FQDN_LIST
        unset CURRENT_POD_NAME
        unset service_port
      }
      After "un_setup"

      Context "and the primary lists it as a master that serves no slots"
        # it met the cluster but never became a replica: the membership check alone
        # would report it joined and leave the shard with two masters
        check_node_in_cluster_with_retry() {
          return 0
        }

        local_node_role_is_settled() {
          return 1
        }

        check_and_meet_current_primary_node() {
          echo "early exit should not be taken"
        }

        repair_partially_joined_secondary() {
          echo "repairing towards $1"
          return 0
        }

        scale_out_replica_send_meet() {
          return 0
        }

        It "repairs it into a replica instead of exiting early"
          When run scale_redis_cluster_replica
          The status should be success
          The stdout should not include "early exit should not be taken"
          The stdout should include "is in the cluster but not a replica of"
          The stdout should include "repairing towards primary-cluster-id"
          The stdout should include "All primary nodes have been successfully met"
        End
      End

      Context "and its own view of the cluster can not be read"
        check_node_in_cluster_with_retry() {
          return 0
        }

        local_node_role_is_settled() {
          return 2
        }

        check_and_meet_current_primary_node() {
          echo "early exit should not be taken"
        }

        repair_partially_joined_secondary() {
          echo "repairing towards $1"
          return 0
        }

        scale_out_replica_send_meet() {
          return 0
        }

        It "verifies the role through the join path instead of exiting early"
          When run scale_redis_cluster_replica
          The status should be success
          The stdout should not include "early exit should not be taken"
          The stderr should include "Failed to read the local cluster view"
          The stdout should include "repairing towards primary-cluster-id"
        End
      End

      Context "and the repair makes it replicate the primary"
        repair_partially_joined_secondary() {
          return 0
        }

        secondary_replicated_to_primary() {
          echo "add-node should not be called"
          return 1
        }

        scale_out_replica_send_meet() {
          return 0
        }

        It "skips add-node and finishes the join"
          When run scale_redis_cluster_replica
          The status should be success
          The stdout should not include "add-node should not be called"
          The stdout should include "All primary nodes have been successfully met"
        End
      End

      Context "and the node holds data that a reset would drop"
        repair_partially_joined_secondary() {
          return 1
        }

        shutdown_redis_server() {
          echo "shutdown"
        }

        It "shuts the server down without running add-node"
          When run scale_redis_cluster_replica
          The status should be failure
          The stdout should include "shutdown"
          The stderr should include "can not join the primary"
        End
      End

      Context "and add-node still reports the node is not empty"
        secondary_replicated_to_primary() {
          echo "[ERR] Node falkordb-shard-sxj-1:6379 is not empty. Either the node already knows other nodes"
          return 1
        }

        check_secondary_replicated_to_primary_with_retry() {
          return 1
        }

        shutdown_redis_server() {
          echo "shutdown"
        }

        It "reports the add-node error instead of an empty message"
          When run scale_redis_cluster_replica
          The status should be failure
          The stdout should include "shutdown"
          The stderr should include "Error message: [ERR] Node falkordb-shard-sxj-1:6379 is not empty"
        End
      End

      Context "and add-node reports not empty but the node already replicates the primary"
        secondary_replicated_to_primary() {
          echo "[ERR] Node falkordb-shard-sxj-1:6379 is not empty."
          return 1
        }

        check_secondary_replicated_to_primary_with_retry() {
          return 0
        }

        scale_out_replica_send_meet() {
          return 0
        }

        It "continues the join"
          When run scale_redis_cluster_replica
          The status should be success
          The stdout should include "already replicates the primary"
          The stdout should include "All primary nodes have been successfully met"
        End
      End
    End
  End

  Describe "local_node_is_replica()"
    It "is a replica when its own view says so"
      get_cluster_nodes_info() {
        echo "aaa 10.0.0.2:6379@16379,shard-abc-0 master,fail - 0 0 1 disconnected 0-5460"
        echo "bbb 10.0.0.3:6379@16379,shard-abc-1 myself,slave aaa 0 0 1 connected"
      }
      When call local_node_is_replica
      The status should be success
    End

    It "is not a replica as a master"
      get_cluster_nodes_info() {
        echo "bbb 10.0.0.3:6379@16379,shard-abc-1 myself,master - 0 0 0 connected"
        echo "ccc 10.0.0.4:6379@16379,shard-abc-2 slave aaa 0 0 1 connected"
      }
      When call local_node_is_replica
      The status should be failure
    End

    It "is not a replica when its view can not be read"
      get_cluster_nodes_info() { return 1; }
      When call local_node_is_replica
      The status should be failure
    End
  End

  Describe "local_node_role_is_settled()"
    Context "when the node is a replica of the intended primary"
      get_cluster_nodes_info() {
        echo "primary-id 10.42.0.1:6379@16379,falkordb-shard-sxj-0 master - 0 0 1 connected 0-16383"
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,slave primary-id 0 0 1 connected"
      }

      It "succeeds"
        When call local_node_role_is_settled "primary-id"
        The status should equal 0
      End
    End

    Context "when the node is a master serving slots"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 1 connected 0-5460"
      }

      It "succeeds, it is not a secondary to repair"
        When call local_node_role_is_settled "primary-id"
        The status should equal 0
      End
    End

    Context "when the node is a master serving no slots"
      get_cluster_nodes_info() {
        echo "primary-id 10.42.0.1:6379@16379,falkordb-shard-sxj-0 master - 0 0 1 connected 0-16383"
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 0 connected"
      }

      It "asks for a repair"
        When call local_node_role_is_settled "primary-id"
        The status should equal 1
      End
    End

    Context "when the node is a replica of another shard's primary"
      setup() {
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
      }
      Before "setup"
      get_cluster_nodes_info() {
        echo "other-id 10.42.0.9:6379@16379,falkordb-shard-old-0 master - 0 0 1 connected 0-16383"
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,slave other-id 0 0 1 connected"
      }

      It "asks for a repair"
        When call local_node_role_is_settled "primary-id"
        The status should equal 1
      End
    End

    Context "when the node follows a live primary of its own shard other than the given one"
      # the given primary came from another pod's view, which can lag behind a
      # failover inside the shard; the replica already follows the new primary
      setup() {
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
      }
      Before "setup"
      get_cluster_nodes_info() {
        echo "new-primary-id 10.42.0.3:6379@16379,falkordb-shard-sxj-2.falkordb-shard-sxj-headless master - 0 0 4 connected 0-16383"
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1.falkordb-shard-sxj-headless myself,slave new-primary-id 0 0 4 connected"
      }

      It "leaves it alone"
        When call local_node_role_is_settled "old-primary-id"
        The status should equal 0
      End
    End

    Context "when the node follows a primary of its own shard that is not live"
      # each case breaks exactly one condition, so removing any one exclusion
      # makes its case fail
      setup() {
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
      }
      Before "setup"
      get_cluster_nodes_info() {
        echo "old-id 10.42.0.3:6379@16379,falkordb-shard-sxj-2.falkordb-shard-sxj-headless $followed_flags - 0 0 4 $followed_link 0-16383"
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1.falkordb-shard-sxj-headless myself,slave old-id 0 0 4 connected"
      }

      Parameters
        "master,fail"      connected
        "master,noaddr"    connected
        "master,handshake" connected
        "master"           disconnected
      End

      It "asks for a repair when the primary is $1 and $2"
        followed_flags="$1"
        followed_link="$2"
        When call local_node_role_is_settled "primary-id"
        The status should equal 1
      End
    End

    Context "when the local view can not be read"
      # get_cluster_nodes_info prints nothing when redis-cli fails
      get_cluster_nodes_info() {
        echo ""
      }

      It "reports it as unknown"
        When call local_node_role_is_settled "primary-id"
        The status should equal 2
      End
    End

    Context "when the primary's node ID is unknown"
      It "reports it as unknown"
        When call local_node_role_is_settled ""
        The status should equal 2
      End
    End
  End

  Describe "repair_partially_joined_secondary()"
    setup() {
      export service_port="6379"
      redis_calls_file="./redis_calls.log"
      : > "$redis_calls_file"
    }
    Before "setup"

    un_setup() {
      unset service_port
      rm -f "$redis_calls_file"
    }
    After "un_setup"

    # records every local command; DBSIZE answers $dbsize_reply
    run_local_redis_command() {
      echo "$*" >> "$redis_calls_file"
      case "$*" in
        dbsize) echo "${dbsize_reply:-0}" ;;
        "cluster replicate"*) [ -z "$replicate_fails" ] && echo "OK" || { echo "ERR replicate failed"; return 1; } ;;
        *) echo "OK" ;;
      esac
    }

    Context "when the node only knows itself"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 0 connected"
      }

      It "lets add-node run"
        When call repair_partially_joined_secondary "primary-id"
        The status should equal 2
        The contents of file "./redis_calls.log" should equal ""
      End
    End

    Context "when the node already replicates the primary"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,slave primary-id 0 0 1 connected"
        echo "primary-id 10.42.0.1:6379@16379,falkordb-shard-sxj-0 master - 0 0 1 connected 0-16383"
      }

      It "reports it joined"
        When call repair_partially_joined_secondary "primary-id"
        The status should equal 0
        The stdout should include "already replicates the primary primary-id"
        The contents of file "./redis_calls.log" should equal ""
      End
    End

    Context "when the node knows the primary but is still an empty master"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 0 connected"
        echo "primary-id 10.42.0.1:6379@16379,falkordb-shard-sxj-0 master - 0 0 1 connected 0-16383"
      }

      It "replicates the primary directly"
        When call repair_partially_joined_secondary "primary-id"
        The status should equal 0
        The stdout should include "replicated it directly"
        The contents of file "./redis_calls.log" should equal "cluster replicate primary-id"
      End
    End

    Context "when the node knows the primary but CLUSTER REPLICATE fails"
      replicate_fails="1"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 0 connected"
        echo "primary-id 10.42.0.1:6379@16379,falkordb-shard-sxj-0 master - 0 0 1 connected 0-16383"
      }

      Context "and it holds no keys"
        It "resets it so add-node can run"
          When call repair_partially_joined_secondary "primary-id"
          The status should equal 2
          The stderr should include "CLUSTER REPLICATE primary-id failed"
          The stdout should include "reset the stale cluster state"
          The contents of file "./redis_calls.log" should include "cluster reset soft"
        End
      End

      Context "and it is a master holding keys"
        dbsize_reply="5"

        It "refuses to reset it"
          When call repair_partially_joined_secondary "primary-id"
          The status should equal 1
          The stdout should be present
          The stderr should include "master holding keys (dbsize: 5)"
          The contents of file "./redis_calls.log" should not include "reset"
        End
      End
    End

    Context "when the node knows another cluster and holds no keys"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 0 connected"
        echo "stale-id 10.42.0.9:6379@16379,falkordb-shard-old-0 master - 0 0 1 connected 0-16383"
      }

      It "resets it so add-node can run"
        When call repair_partially_joined_secondary "primary-id"
        The status should equal 2
        The stdout should include "reset the stale cluster state"
        The contents of file "./redis_calls.log" should include "cluster reset soft"
      End
    End

    Context "when the node is a master holding keys"
      dbsize_reply="12"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 0 connected"
        echo "stale-id 10.42.0.9:6379@16379,falkordb-shard-old-0 master - 0 0 1 connected 0-16383"
      }

      It "refuses to reset it"
        When call repair_partially_joined_secondary "primary-id"
        The status should equal 1
        The stdout should be present
        The stderr should include "master holding keys (dbsize: 12)"
        The contents of file "./redis_calls.log" should not include "reset"
      End
    End

    Context "when the node replicates a stale primary"
      dbsize_reply="12"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,slave stale-id 0 0 1 connected"
        echo "stale-id 10.42.0.9:6379@16379,falkordb-shard-old-0 master - 0 0 1 connected 0-16383"
      }

      It "resets it, since a replica's keys are a copy"
        When call repair_partially_joined_secondary "primary-id"
        The status should equal 2
        The stdout should include "reset the stale cluster state"
        The contents of file "./redis_calls.log" should include "cluster reset soft"
      End
    End

    Context "when the node owns slots"
      get_cluster_nodes_info() {
        echo "self-id 10.42.0.2:6379@16379,falkordb-shard-sxj-1 myself,master - 0 0 1 connected 0-5460"
        echo "other-id 10.42.0.9:6379@16379,falkordb-shard-old-0 master - 0 0 2 connected 5461-16383"
      }

      It "refuses to reset it"
        When call repair_partially_joined_secondary "primary-id"
        The status should equal 1
        The stdout should be present
        The stderr should include "owns slots"
        The contents of file "./redis_calls.log" should equal ""
      End
    End
  End

  Describe "scale_out_replica_send_meet()"
    Context "when node is already in cluster"
      check_node_in_cluster() {
        return 0
      }

      It "returns success when node is already in cluster"
        When call scale_out_replica_send_meet "127.0.0.1" "6379" "16379" "falkordb-shard-sxj-1"
        The status should be success
        The stdout should include "Node $CURRENT_POD_NAME is successfully added to the cluster."
      End
    End

    Context "when meet command succeeds"
      check_node_in_cluster() {
        return 1
      }

      get_cluster_announce_ip_with_retry() {
        echo "10.42.0.227"
      }

      send_cluster_meet_with_retry() {
        return 0
      }

      setup() {
        export service_port="6379"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
      }
      Before "setup"

      un_setup() {
        unset service_port
        unset CURRENT_POD_NAME
      }
      After "un_setup"

      It "returns success when meet command succeeds"
        When call scale_out_replica_send_meet "127.0.0.1" "6379" "16379" "falkordb-shard-sxj-1"
        The status should be success
        The stdout should include "scale out replica meet the node 10.42.0.227 successfully..."
      End
    End

    Context "when meet command fails"
      check_node_in_cluster() {
        return 1
      }

      get_cluster_announce_ip_with_retry() {
        echo "10.42.0.227"
      }

      send_cluster_meet_with_retry() {
        return 1
      }

      setup() {
        export service_port="6379"
        export CURRENT_POD_NAME="falkordb-shard-sxj-1"
      }
      Before "setup"

      un_setup() {
        unset service_port
        unset CURRENT_POD_NAME
      }
      After "un_setup"

      It "returns failure when meet command fails"
        When call scale_out_replica_send_meet "127.0.0.1" "6379" "16379" "falkordb-shard-sxj-1"
        The status should be failure
        The stderr should include "Failed to meet the node 127.0.0.1 in scale_redis_cluster_replica, shutdown redis server"
      End
    End
  End

  Describe "build_redis_server_start_cmd()"
    module_dir="./falkordb-cluster-module"

    module_setup() {
      mkdir -p "$module_dir"
      touch "$module_dir/falkordb.so"
    }
    Before 'module_setup'

    module_un_setup() {
      rm -rf "$module_dir"
      unset FALKORDB_ARGS
      unset FALKORDB_REDIS_MIGRATION
      unset FALKORDB_EXTRA_MODULES_ARGS
    }
    After 'module_un_setup'

    It "appends the extra module args when FALKORDB_EXTRA_MODULES_ARGS is set"
      export FALKORDB_ARGS="THREAD_COUNT 4"
      export FALKORDB_EXTRA_MODULES_ARGS="CACHE_SIZE 50"
      When call build_redis_server_start_cmd "$module_dir"
      The status should be success
      The stdout should include "--loadmodule $module_dir/falkordb.so THREAD_COUNT 4 CACHE_SIZE 50"
    End

    It "passes no extra module args when FALKORDB_EXTRA_MODULES_ARGS is unset"
      export FALKORDB_ARGS="THREAD_COUNT 4"
      When call build_redis_server_start_cmd "$module_dir"
      The status should be success
      The stdout should include "--loadmodule $module_dir/falkordb.so THREAD_COUNT 4"
      The stdout should not include "''"
    End

    It "starts without the module when falkordb.so is not present"
      rm -f "$module_dir/falkordb.so"
      When call build_redis_server_start_cmd "$module_dir"
      The status should be success
      The stdout should eq "redis-server /etc/redis/redis.conf --cluster-replica-no-failover yes"
    End

    It "starts the server unable to stand for election, ahead of the module args"
      export FALKORDB_ARGS="THREAD_COUNT 4"
      When call build_redis_server_start_cmd "$module_dir"
      The status should be success
      The stdout should start with "redis-server /etc/redis/redis.conf --cluster-replica-no-failover yes --loadmodule "
    End

    It "relaxes the RDB version check for a migration from Redis, on Valkey only"
      redis_server_process_name="valkey-server"
      export FALKORDB_REDIS_MIGRATION=1
      When call build_redis_server_start_cmd "$module_dir"
      The stdout should start with "valkey-server /etc/redis/redis.conf --cluster-replica-no-failover yes --rdb-version-check relaxed --loadmodule"
    End

    It "ignores FALKORDB_REDIS_MIGRATION on Redis"
      redis_server_process_name="redis-server"
      export FALKORDB_REDIS_MIGRATION=1
      When call build_redis_server_start_cmd "$module_dir"
      The stdout should not include "rdb-version-check"
    End
  End

  Describe "configured_replica_no_failover()"
    conf_setup() {
      saved_template_conf="$redis_template_conf"
      redis_template_conf="./redis-template.conf"
      rm -f $redis_real_conf $redis_extra_conf $redis_template_conf
    }
    conf_cleanup() {
      rm -f $redis_real_conf $redis_extra_conf $redis_template_conf
      redis_template_conf="$saved_template_conf"
    }
    Before 'conf_setup'
    After 'conf_cleanup'

    It "reads the template that redis.conf includes"
      echo "cluster-replica-no-failover yes" > $redis_template_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
    End

    Describe "with a value redis reads as yes"
      Parameters
        'cluster-replica-no-failover "yes"'
        "cluster-replica-no-failover 'yes'"
        'cluster-replica-no-failover YES'
        'Cluster-Replica-No-Failover yes'
        'cluster-slave-no-failover yes'
      '"cluster-replica-no-failover" yes'
      End
      It "reads a yes written as: $1"
        printf '%s\r\n' "$1" > $redis_template_conf
        load_redis_template_conf
        When call configured_replica_no_failover
        The stdout should eq "yes"
      End
    End

    It "follows an include inside an included file, and a glob"
      mkdir -p ./nested-conf.d
      echo "cluster-replica-no-failover yes" > ./nested-conf.d/10-guard.conf
      echo "include ./nested-conf.d/*.conf" > $redis_extra_conf
      echo "cluster-replica-no-failover no" > $redis_template_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf ./nested-conf.d
    End

    It "reads the files a glob matches in alphabetical order, whatever order they are listed in"
      mkdir -p ./nested-conf.d
      echo "cluster-replica-no-failover no" > ./nested-conf.d/10-no.conf
      echo "cluster-replica-no-failover yes" > ./nested-conf.d/20-yes.conf
      echo "include ./nested-conf.d/*.conf" > $redis_extra_conf
      load_redis_template_conf
      compgen() { printf '%s\n' ./nested-conf.d/20-yes.conf ./nested-conf.d/10-no.conf; }
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf ./nested-conf.d
    End

    It "looks a relative include up in the directory a dir directive before it names"
      mkdir -p "./nested data/sub"
      echo "cluster-replica-no-failover yes" > "./nested data/sub/guard.conf"
      printf 'dir "./nested data"\ndir sub\ninclude ./guard.conf\n' > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf "./nested data"
    End

    It "does not look a relative include up in a directory named after it"
      mkdir -p ./nested-data
      echo "cluster-replica-no-failover yes" > ./nested-data/guard.conf
      printf 'include ./guard.conf\ndir ./nested-data\n' > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "no"
      rm -rf ./nested-data
    End

    It "follows an include of a file named like an option of echo"
      mkdir -p ./nested-conf.d
      echo "cluster-replica-no-failover yes" > ./nested-conf.d/-n
      printf 'dir ./nested-conf.d\ninclude -n\n' > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf ./nested-conf.d
    End

    It "lets a line after an include override the included file"
      mkdir -p ./nested-conf.d
      echo "cluster-replica-no-failover yes" > ./nested-conf.d/10-guard.conf
      printf 'include "./nested-conf.d/10-guard.conf"\ncluster-replica-no-failover no\n' > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "no"
      rm -rf ./nested-conf.d
    End

    It "follows a quoted include whose path holds spaces"
      mkdir -p "./nested conf.d"
      echo "cluster-replica-no-failover yes" > "./nested conf.d/10 guard.conf"
      printf '  include   "./nested conf.d/*.conf"  \r\n' > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf "./nested conf.d"
    End

    It "follows an include whose directive name is quoted"
      mkdir -p ./nested-conf.d
      echo "cluster-replica-no-failover yes" > ./nested-conf.d/10-guard.conf
      printf '"include" ./nested-conf.d/10-guard.conf\n' > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf ./nested-conf.d
    End

    It "reads on past an include that matches no file"
      printf 'include ./no-such-dir/*.conf\ncluster-replica-no-failover yes\n' > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
    End

    It "follows includes however deep they go"
      mkdir -p ./nested-conf.d
      for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
        echo "include ./nested-conf.d/$((i + 1)).conf" > ./nested-conf.d/$i.conf
      done
      echo "cluster-replica-no-failover yes" > ./nested-conf.d/13.conf
      echo "include ./nested-conf.d/1.conf" > $redis_template_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf ./nested-conf.d
    End

    It "reads a file again when two files include it"
      mkdir -p ./nested-conf.d
      echo "cluster-replica-no-failover yes" > ./nested-conf.d/shared.conf
      printf 'include ./nested-conf.d/shared.conf\ncluster-replica-no-failover no\n' > $redis_template_conf
      echo "include ./nested-conf.d/shared.conf" > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
      rm -rf ./nested-conf.d
    End

    It "stops on files that include each other"
      echo "include $redis_extra_conf" > $redis_template_conf
      printf 'cluster-replica-no-failover yes\ninclude %s\n' "$redis_template_conf" > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
    End

    It "lets the extra config override the template"
      echo "cluster-replica-no-failover yes" > $redis_template_conf
      echo "cluster-replica-no-failover no" > $redis_extra_conf
      load_redis_template_conf
      When call configured_replica_no_failover
      The stdout should eq "no"
    End

    It "lets a line appended to redis.conf override the included files"
      echo "cluster-replica-no-failover no" > $redis_template_conf
      load_redis_template_conf
      echo "cluster-replica-no-failover yes" >> $redis_real_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
    End

    It "is no when redis.conf does not set it"
      echo "cluster-node-timeout 30000" > $redis_real_conf
      When call configured_replica_no_failover
      The stdout should eq "no"
    End

    It "is no when there is no redis.conf"
      rm -f $redis_real_conf
      When call configured_replica_no_failover
      The stdout should eq "no"
    End

    It "takes the last value in redis.conf"
      printf 'cluster-replica-no-failover no\ncluster-replica-no-failover yes\n' > $redis_real_conf
      When call configured_replica_no_failover
      The stdout should eq "yes"
    End
  End

  Describe "local_node_in_sync()"
    replica_info() {
      printf 'role:slave\r\nmaster_host:10.0.0.1\r\nmaster_port:6379\r\nmaster_link_status:%s\r\nslave_repl_offset:%s\r\nmaster_replid:%s\r\n' "$1" "$2" "${3:-idA}"
    }
    primary_info() { printf 'role:master\r\nmaster_replid:%s\r\nmaster_repl_offset:%s\r\n' "${2:-idA}" "$1"; }
    After 'rm -f ./primary_asked ./local_reads'

    It "is not in sync while the replica's link to its primary is down"
      run_local_redis_command() { replica_info down 500; }
      run_redis_command() { primary_info 100; }
      When call local_node_in_sync
      The status should be failure
    End

    It "is in sync once the replica has reached the offset of its primary"
      run_local_redis_command() { replica_info up 500; }
      run_redis_command() { echo "$1:$2" > ./primary_asked; primary_info 500; }
      When call local_node_in_sync
      The status should be success
      The contents of file ./primary_asked should eq "10.0.0.1:6379"
    End

    It "asks a primary with an IPv6 address at its whole address"
      run_local_redis_command() {
        printf 'role:slave\r\nmaster_host:fd00::1:2\r\nmaster_port:6379\r\nmaster_link_status:up\r\nslave_repl_offset:500\r\nmaster_replid:idA\r\n'
      }
      run_redis_command() { echo "$1 $2" > ./primary_asked; primary_info 500; }
      When call local_node_in_sync
      The status should be success
      The contents of file ./primary_asked should eq "fd00::1:2 6379"
    End

    It "is not in sync while the link is up and the replica stays behind its primary"
      run_local_redis_command() { echo read >> ./local_reads; replica_info up 400; }
      run_redis_command() { primary_info 500; }
      When call local_node_in_sync
      The status should be failure
      # the first read, then one for each check against the sample
      The lines of contents of file ./local_reads should eq 4
    End

    It "is in sync when the replica reaches the sample on a later check"
      run_local_redis_command() {
        echo read >> ./local_reads
        if [ "$(wc -l < ./local_reads)" -ge 3 ]; then replica_info up 500; else replica_info up 400; fi
      }
      run_redis_command() { primary_info 500; }
      When call local_node_in_sync
      The status should be success
    End

    It "takes a new sample of the primary on every call"
      run_local_redis_command() { replica_info up 400; }
      run_redis_command() { echo asked >> ./primary_asked; primary_info 500; }
      check_twice() { local_node_in_sync; local_node_in_sync; }
      When call check_twice
      The status should be failure
      The lines of contents of file ./primary_asked should eq 2
    End

    It "is not in sync on another replication id than its primary, whatever the offset"
      run_local_redis_command() { replica_info up 900 idOld; }
      run_redis_command() { primary_info 500 idNew; }
      When call local_node_in_sync
      The status should be failure
    End

    It "is not in sync when the link drops while it is checked"
      run_local_redis_command() {
        echo read >> ./local_reads
        if [ "$(wc -l < ./local_reads)" -ge 2 ]; then replica_info down 500; else replica_info up 500; fi
      }
      run_redis_command() { primary_info 500; }
      When call local_node_in_sync
      The status should be failure
    End

    It "is not in sync when the primary can not be asked for its offset"
      run_local_redis_command() { replica_info up 500; }
      run_redis_command() { return 1; }
      When call local_node_in_sync
      The status should be failure
    End

    It "is not in sync as a master that serves no slots"
      run_local_redis_command() { printf 'role:master\r\nconnected_slaves:0\r\n'; }
      get_cluster_nodes_info() {
        echo "aaa 10.0.0.2:6379@16379,shard-abc-1 myself,master - 0 0 0 connected"
      }
      When call local_node_in_sync
      The status should be failure
    End

    It "is not in sync as a master that only has slots being imported"
      run_local_redis_command() { printf 'role:master\r\nconnected_slaves:0\r\n'; }
      get_cluster_nodes_info() {
        echo "aaa 10.0.0.2:6379@16379,shard-abc-1 myself,master - 0 0 0 connected [93-<-bbb] [77->-ccc]"
      }
      When call local_node_in_sync
      The status should be failure
    End

    It "is not in sync when the replication info can not be read, whatever it printed"
      run_local_redis_command() { replica_info up 500; return 1; }
      run_redis_command() { primary_info 100; }
      When call local_node_in_sync
      The status should be failure
    End

    It "is in sync as a master that serves slots"
      run_local_redis_command() { printf 'role:master\r\nconnected_slaves:1\r\n'; }
      get_cluster_nodes_info() {
        echo "bbb 10.0.0.3:6379@16379,shard-abc-1 slave aaa 0 0 1 connected"
        echo "aaa 10.0.0.2:6379@16379,shard-abc-0 myself,master - 0 0 1 connected 0-5460"
      }
      When call local_node_in_sync
      The status should be success
    End

    It "is not in sync when the server does not answer"
      run_local_redis_command() { echo "LOADING Redis is loading the dataset in memory"; return 1; }
      When call local_node_in_sync
      The status should be failure
    End

    It "is not in sync when the cluster view can not be read"
      run_local_redis_command() { printf 'role:master\r\n'; }
      get_cluster_nodes_info() { return 1; }
      When call local_node_in_sync
      The status should be failure
    End
  End

  Describe "allow_failover_if_in_sync()"
    setup() {
      CURRENT_POD_NAME="shard-abc-1"
      echo "cluster-node-timeout 30000" > $redis_real_conf
      rm -f ./config_set_calls
    }
    Before 'setup'
    After 'rm -f $redis_real_conf ./config_set_calls'

    run_local_redis_command() {
      echo "$*" >> ./config_set_calls
      echo "OK"
    }

    It "uses the value read before the server started, not what redis.conf says by now"
      desired_replica_no_failover="no"
      echo "cluster-replica-no-failover yes" > $redis_real_conf
      local_node_in_sync() { return 0; }
      When call allow_failover_if_in_sync
      The status should be success
      The stdout should include "set cluster-replica-no-failover no"
      The contents of file ./config_set_calls should eq "config set cluster-replica-no-failover no"
    End

    It "leaves the guard on while the node is not in sync"
      local_node_in_sync() { return 1; }
      When call allow_failover_if_in_sync
      The status should be failure
      The path ./config_set_calls should not be exist
    End

    It "sets the configured value once the node is in sync"
      local_node_in_sync() { return 0; }
      When call allow_failover_if_in_sync
      The status should be success
      The stdout should include "set cluster-replica-no-failover no"
      The contents of file ./config_set_calls should eq "config set cluster-replica-no-failover no"
    End

    It "keeps a configured yes without waiting for the node"
      echo "cluster-replica-no-failover yes" >> $redis_real_conf
      local_node_in_sync() { return 1; }
      When call allow_failover_if_in_sync
      The status should be success
      The stdout should include "configured as yes"
      The path ./config_set_calls should not be exist
    End

    It "waits again when the value can not be set"
      local_node_in_sync() { return 0; }
      run_local_redis_command() { echo "ERR not now"; return 1; }
      When call allow_failover_if_in_sync
      The status should be failure
      The stdout should include "Failed to set cluster-replica-no-failover no: ERR not now"
    End
  End

  Describe "allow_failover_once_in_sync()"
    Before 'CURRENT_POD_NAME="shard-abc-1"; rm -f ./poll_count'
    After 'rm -f ./poll_count'

    It "polls until the node is in sync"
      allow_failover_if_in_sync() {
        echo x >> ./poll_count
        [ "$(grep -c x ./poll_count)" -ge 3 ]
      }
      When call allow_failover_once_in_sync
      The status should be success
      The stdout should include "can not be promoted automatically until it is in sync"
      The contents of file ./poll_count should eq "x
x
x"
    End
  End

  Describe "join_shard_then_allow_failover()"
    It "lifts the guard after the node joined its shard"
      scale_redis_cluster_replica() { echo "joined"; exit 0; }
      allow_failover_once_in_sync() { echo "lifted"; }
      When call join_shard_then_allow_failover
      The status should be success
      The line 1 of stdout should eq "joined"
      The line 2 of stdout should eq "lifted"
    End

    It "still waits for the node to be in sync when the join gave up"
      # the join stops waiting for a server that is still loading its data, and leaves it running
      scale_redis_cluster_replica() { echo "FalkorDB server is not ready"; exit 1; }
      allow_failover_once_in_sync() { echo "lifted"; }
      When call join_shard_then_allow_failover
      The status should be success
      The line 1 of stdout should eq "FalkorDB server is not ready"
      The line 2 of stdout should include "ended with status 1"
      The line 3 of stdout should eq "lifted"
    End
  End

  Describe "start_redis_server()"
    # Stand-in for util-linux `script -q -f -e -c <cmd> /dev/null`, which runs
    # <cmd> and exits with its status (the host's script may be BSD-flavoured).
    script() {
      while [ $# -gt 0 ]; do
        if [ "$1" = "-c" ]; then eval "$2"; return $?; fi
        shift
      done
    }

    It "exits with the server's non-zero status when the server crashes"
      build_redis_server_start_cmd() { echo "sh -c 'echo crashed; exit 139'"; }
      When call start_redis_server
      The status should eq 139
      The stdout should include "[falkordb] crashed"
      The stdout should include "falkordb server exited with status 139"
    End

    It "exits successfully when the server shuts down cleanly"
      build_redis_server_start_cmd() { echo "sh -c 'echo bye; exit 0'"; }
      When call start_redis_server
      The status should be success
      The stdout should include "[falkordb] bye"
    End

    It "prints the crash report one clean, tagged line at a time"
      # A pty hands back "\r\n" line endings, and "\r\r\n" for the INFO section
      # of a crash report, which already uses "\r\n".
      build_redis_server_start_cmd() {
        echo "sh -c \"printf '1:M 13 Oct 2026 10:00:00.000 # Redis crashed by signal: 11\\r\\n# Server\\r\\r\\n\\r\\n'; exit 139\""
      }
      When call start_redis_server
      The status should eq 139
      The line 2 of stdout should eq "[falkordb] # Redis crashed by signal: 11"
      The line 3 of stdout should eq "[falkordb] # Server"
      The line 4 of stdout should eq "[falkordb] "
      The stdout should not include "$(printf '\r')"
    End

    It "exits with the server's status and tags its lines when script is unavailable"
      command() {
        if [ "$1" = "-v" ] && [ "$2" = "script" ]; then return 1; fi
        builtin command "$@"
      }
      build_redis_server_start_cmd() { echo "sh -c 'echo 1:M 13 Oct 2026 10:00:00.000 crashed; exit 139'"; }
      When call start_redis_server
      The status should eq 139
      The line 2 of stdout should eq "[falkordb] crashed"
      The stdout should include "falkordb server exited with status 139"
    End

    It "passes SIGTERM on to the server and exits with its status once it stops"
      # The server shuts down when it gets the signal; stand in for the /proc
      # lookup, which needs Linux, by signalling the launcher directly.
      forward_signal_to_redis_server() { kill -"$1" "$redis_server_launcher_pid"; }
      build_redis_server_start_cmd() {
        echo "sh -c 'trap \"echo shutting down; exit 0\" TERM; echo ready; while :; do sleep 0.1; done'"
      }
      send_term_when_ready() {
        start_redis_server &
        local starter=$!
        sleep 1
        kill -TERM "$starter"
        wait "$starter"
      }
      When call send_term_when_ready
      The status should be success
      The stdout should include "[falkordb] shutting down"
      The stdout should include "falkordb server exited with status 0"
    End

    It "keeps a signal that comes before the server runs and passes it on once it does"
      # the trap's lookup finds no server yet, so it keeps the signal; the loop
      # then finds the server and passes it on. The stub counts its calls in a
      # file because the test reads the count afterwards
      forward_calls_file="./forward-calls"
      echo 0 > "$forward_calls_file"
      # stand in for the /proc lookup, which needs Linux
      redis_server_pids() { echo "$redis_server_launcher_pid"; }
      forward_signal_to_redis_server() {
        local calls=$(( $(cat "$forward_calls_file") + 1 ))
        echo "$calls" > "$forward_calls_file"
        [ "$calls" -ge 2 ] || return 1
        kill -"$1" "$redis_server_launcher_pid"
      }
      build_redis_server_start_cmd() {
        echo "sh -c 'trap \"echo shutting down; exit 0\" TERM; echo ready; while :; do sleep 0.1; done'"
      }
      send_term_when_ready() {
        start_redis_server &
        local starter=$!
        sleep 1
        kill -TERM "$starter"
        wait "$starter"
        local status=$?
        rm -f "$forward_calls_file"
        return $status
      }
      When call send_term_when_ready
      The status should be success
      The stdout should include "falkordb server is not running yet, passing SIGTERM on once it is"
      The stdout should include "[falkordb] shutting down"
    End
  End

  Describe "forward_signal_to_redis_server()"
    setup() {
      proc_root="./fake-proc"
      redis_server_launcher_pid="100"
      # 100 is `script`, 101 the server it runs on a pty, 102 a server that is
      # not ours, 103 the log sed
      mkdir -p "$proc_root"/{100,101,102,103}
      echo "script" > "$proc_root/100/comm"; echo "100 (script) S 1 100" > "$proc_root/100/stat"
      echo "redis-server" > "$proc_root/101/comm"; echo "101 (redis-server) S 100 101" > "$proc_root/101/stat"
      echo "redis-server" > "$proc_root/102/comm"; echo "102 (redis-server) S 7 102" > "$proc_root/102/stat"
      echo "sed" > "$proc_root/103/comm"; echo "103 (sed) S 100 103" > "$proc_root/103/stat"
    }
    cleanup_fake_proc() {
      rm -rf "$proc_root"
      proc_root="/proc"
    }
    Before 'setup'
    After 'cleanup_fake_proc'
    kill() { echo "kill $*"; }

    It "signals only the server the launcher started"
      When call forward_signal_to_redis_server TERM
      The status should be success
      The stdout should include "kill -TERM 101"
      The stdout should not include "kill -TERM 102"
      The stdout should not include "kill -TERM 103"
    End

    It "signals the launcher itself when it exec'd the server"
      redis_server_launcher_pid="102"
      When call forward_signal_to_redis_server TERM
      The stdout should include "kill -TERM 102"
      The stdout should not include "kill -TERM 101"
    End

    It "fails when the launcher started no server"
      redis_server_launcher_pid="999"
      When call forward_signal_to_redis_server TERM
      The status should be failure
      The stdout should eq ""
    End

    It "fails before the server is launched"
      redis_server_launcher_pid=""
      When call forward_signal_to_redis_server TERM
      The status should be failure
    End
  End
End
