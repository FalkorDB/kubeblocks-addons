# shellcheck shell=bash
# shellcheck disable=SC2034

# we need bash 4 or higher to run this script in some cases
should_skip_when_shell_type_and_version_invalid() {
  # validate_shell_type_and_version defined in shellspec/spec_helper.sh used to validate the expected shell type and version this script needs to run.
  if validate_shell_type_and_version "bash" 4 &>/dev/null; then
    # should not skip
    return 1
  fi
  echo "falkordb_start_spec.sh skip case because dependency bash version 4 or higher is not installed."
  return 0
}

source ./utils.sh

# The scripts read these at Include time; the examples expect the defaults, so a
# value set in the runner's environment must not reach them.
unset SENTINEL_QUORUM SENTINEL_DOWN_AFTER_MILLISECONDS SENTINEL_FAILOVER_TIMEOUT SENTINEL_PARALLEL_SYNCS

# The unit test needs to rely on the common library functions defined in kblib.
# Therefore, we first dynamically generate the required common library files from the kblib library chart.
common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "FalkorDB Start Bash Script Tests"
  # load the scripts to be tested and dependencies
  Include ../scripts/falkordb-start.sh
  Include $common_library_file

  init() {
    # override name of redis related file defined in falkordb-start.sh because default conf /etc/redis/redis.conf does not exist
    redis_real_conf="./redis.conf"
    redis_extra_conf="./redis-extra.conf"
    redis_acl_file="./users.acl"
    redis_acl_file_bak="./users.acl.bak"
    redis_data_dir="./falkordb-data"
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

  Describe "extract_obj_ordinal()"
    It "extracts ordinal from object name correctly"
      When call extract_obj_ordinal "pod-name-2"
      The status should be success
      The stdout should eq "2"
      The stderr should eq ""
    End

    It "extracts ordinal from object name with different format"
      When call extract_obj_ordinal "3"
      The stdout should eq "3"
      The stderr should eq ""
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
        export REDIS_SENTINEL_PASSWORD="sentinel_password"
        export REDIS_DEFAULT_PASSWORD="default_password"
      }
      Before 'setup'

      un_setup() {
        unset REDIS_REPL_PASSWORD
        unset REDIS_SENTINEL_PASSWORD
        unset REDIS_DEFAULT_PASSWORD
      }
      After 'un_setup'

      It "builds default accounts correctly when all password envs are set"
        When call build_redis_default_accounts
        The status should be success
        The stdout should include "build default accounts succeeded!"
        The contents of file "$redis_real_conf" should include "masteruser $REDIS_REPL_USER"
        The contents of file "$redis_real_conf" should include "masterauth $REDIS_REPL_PASSWORD"
        The contents of file "$redis_real_conf" should include "protected-mode yes"
        The contents of file "$redis_real_conf" should include "aclfile /data/users.acl"
        The contents of file "$redis_acl_file" should include "user $REDIS_REPL_USER on +psync +replconf +ping >$REDIS_REPL_PASSWORD"
        The contents of file "$redis_acl_file" should include "user $REDIS_SENTINEL_USER on allchannels +multi +slaveof +ping +exec +subscribe +config|rewrite +role +publish +info +client|setname +client|kill +script|kill >$REDIS_SENTINEL_PASSWORD"
        The contents of file "$redis_acl_file" should include "user default on >$REDIS_DEFAULT_PASSWORD ~* &* +@all"
      End
    End

    Context 'when REPLICATION_MODE is set'
      setup() {
        echo "" > $redis_real_conf
        echo "" > $redis_acl_file
        export REDIS_SENTINEL_PASSWORD="sentinel_password"
        export REPLICATION_MODE="follower"
      }
      Before 'setup'

      un_setup() {
        unset REDIS_SENTINEL_PASSWORD REPLICATION_MODE
      }
      After 'un_setup'

      It "leaves Sentinel no way to point the pod at another primary"
        When call build_redis_default_accounts
        The status should be success
        The stdout should include "build default accounts succeeded!"
        The contents of file "$redis_acl_file" should include "user $REDIS_SENTINEL_USER on allchannels +multi +ping +exec"
        The contents of file "$redis_acl_file" should not include "+slaveof"
      End

      It "keeps a password-less default user, which Sentinel then uses, from redirecting the pod"
        unset REDIS_SENTINEL_PASSWORD REDIS_DEFAULT_PASSWORD
        When call build_redis_default_accounts
        The status should be success
        The stdout should include "build default accounts succeeded!"
        The contents of file "$redis_acl_file" should include "user default on nopass ~* &* +@all -slaveof -replicaof"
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
        The stdout should include "build default accounts succeeded!"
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
        The stdout should include "build default accounts succeeded!"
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
      The stdout should include "redis use nodeport $redis_announce_host_value:$redis_announce_port_value to announce"
    End

    It "builds announce ip and port correctly when advertised svc is not enabled"
      unset redis_announce_host_value
      unset redis_announce_port_value
      export CURRENT_POD_NAME="redis-redis-0"
      export REDIS_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      When call build_announce_ip_and_port
      The contents of file "$redis_real_conf" should include "replica-announce-ip redis-redis-0.redis-redis.default.svc.cluster.local"
      The stdout should include "redis use kb pod fqdn redis-redis-0.redis-redis.default.svc.cluster.local to announce"
    End

    It "uses override hostname for replica announce when provided"
      unset redis_announce_host_value
      unset redis_announce_port_value
      export CURRENT_POD_NAME="redis-redis-0"
      export REDIS_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      export ANNOUNCE_HOSTNAME_OVERRIDE="external.redis.example.com"
      When call build_announce_ip_and_port
      The contents of file "$redis_real_conf" should include "replica-announce-ip $ANNOUNCE_HOSTNAME_OVERRIDE"
      The stdout should include "announce hostname override is set, using $ANNOUNCE_HOSTNAME_OVERRIDE for replica announce"
    End

    It "expands \$(POD_NAME) in the override so each replica announces its own name"
      unset redis_announce_host_value
      unset redis_announce_port_value
      export CURRENT_POD_NAME="redis-redis-1"
      export REDIS_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      export ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).redis.example.com'
      When call build_announce_ip_and_port
      The contents of file "$redis_real_conf" should include "replica-announce-ip redis-redis-1.redis.example.com"
      The contents of file "$redis_real_conf" should not include 'POD_NAME'
      The stdout should include "announce hostname override is set, using redis-redis-1.redis.example.com for replica announce"
    End

    It "exits with error when failed to get current pod fqdn"
      unset redis_announce_host_value
      unset redis_announce_port_value
      export CURRENT_POD_NAME="redis-redis-2"
      export REDIS_POD_FQDN_LIST="redis-redis-0.redis-redis.default,redis-redis-1.redis-redis.default"
      When run build_announce_ip_and_port
      The status should be failure
      The stdout should include "Error: Failed to get current pod: redis-redis-2 fqdn from redis pod fqdn list: redis-redis-0.redis-redis.default,redis-redis-1.redis-redis.default. Exiting."
    End
  End

  Describe "build_redis_service_port()"
    # `service_port` is resolved from SERVICE_PORT once, when the script is
    # sourced, so the test has to override the resolved variable itself.
    reset_service_port() {
      service_port=${SERVICE_PORT:-6379}
    }
    AfterEach 'reset_service_port'

    It "builds redis service port correctly when SERVICE_PORT env is set"
      service_port="6380"
      When call build_redis_service_port
      The contents of file "$redis_real_conf" should include "port 6380"
    End

    It "builds redis service port with default value when SERVICE_PORT env is not set"
      unset SERVICE_PORT
      service_port=6379
      When call build_redis_service_port
      The contents of file "$redis_real_conf" should include "port 6379"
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
      # the plaintext port must be disabled, otherwise redis keeps listening in clear text
      The contents of file "$redis_real_conf" should include "port 0"
    End

    It "falls back to the default TLS mount path when TLS_MOUNT_PATH is unset"
      TLS_ENABLED="true"
      unset TLS_MOUNT_PATH
      When call build_redis_tls_config
      The contents of file "$redis_real_conf" should include "tls-cert-file /etc/pki/tls/tls.crt"
    End
  End

  Describe "build_replicaof_config() with REPLICATION_MODE"
    setup_external() {
      echo "" > $redis_real_conf
      unset SENTINEL_COMPONENT_NAME SENTINEL_POD_FQDN_LIST
      init_or_get_primary_from_redis_sentinel() { echo "asked sentinel"; }
    }
    Before 'setup_external'

    cleanup_external() {
      unset REPLICATION_MODE REPLICATION_SOURCE_HOST REPLICATION_SOURCE_PORT
    }
    After 'cleanup_external'

    It "follows the source and is never promoted, without asking sentinel for a primary"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_HOST="graph-falkordb-0.east.example.com"
      REPLICATION_SOURCE_PORT="6380"
      When call build_replicaof_config
      The status should be success
      The stdout should not include "asked sentinel"
      The stdout should include "starting as a replica of graph-falkordb-0.east.example.com:6380"
      The contents of file "$redis_real_conf" should include "replicaof graph-falkordb-0.east.example.com 6380"
      The contents of file "$redis_real_conf" should include "replica-priority 0"
      The contents of file "$redis_real_conf" should include "replica-read-only yes"
      The contents of file "$redis_real_conf" should not include 'rename-command'
    End

    It "takes the default port when the source has none"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_HOST="source.example.com"
      When call build_replicaof_config
      The status should be success
      The stdout should include "starting as a replica of source.example.com:6379"
      The contents of file "$redis_real_conf" should include "replicaof source.example.com 6379"
    End

    It "fences the pod as a replica of a host that never resolves"
      REPLICATION_MODE="fenced"
      REPLICATION_SOURCE_HOST="ignored.example.com"
      When call build_replicaof_config
      The status should be success
      The stdout should not include "asked sentinel"
      The contents of file "$redis_real_conf" should include "replicaof fenced.invalid $service_port"
      The contents of file "$redis_real_conf" should include "replica-priority 0"
      The contents of file "$redis_real_conf" should include "replica-read-only yes"
      The contents of file "$redis_real_conf" should not include 'rename-command'
      The contents of file "$redis_real_conf" should not include "ignored.example.com"
    End

    It "fails a follower with no source"
      REPLICATION_MODE="follower"
      When run build_replicaof_config
      The status should be failure
      The stdout should include "REPLICATION_SOURCE_HOST is not set"
    End

    It "fails a source port that is not a number"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_HOST="source.example.com"
      REPLICATION_SOURCE_PORT="63 79"
      When run build_replicaof_config
      The status should be failure
      The stdout should include "is not a port number"
    End

    It "fails source port 0, outside 1-65535"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_HOST="source.example.com"
      REPLICATION_SOURCE_PORT="0"
      When run build_replicaof_config
      The status should be failure
      The stdout should include "is not a port number"
    End

    It "fails source port 65536, outside 1-65535"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_HOST="source.example.com"
      REPLICATION_SOURCE_PORT="65536"
      When run build_replicaof_config
      The status should be failure
      The stdout should include "is not a port number"
    End

    It "takes the highest port"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_HOST="source.example.com"
      REPLICATION_SOURCE_PORT="65535"
      When call build_replicaof_config
      The status should be success
      The stdout should include "source.example.com:65535"
      The contents of file "$redis_real_conf" should include "replicaof source.example.com 65535"
    End

    It "fails a source host that is not a name or an address"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_HOST=$'source.example.com\nreplicaof evil'
      When run build_replicaof_config
      The status should be failure
      The stdout should include "is not a host name or address"
    End

    It "fails a mode it does not know"
      REPLICATION_MODE="primary"
      When run build_replicaof_config
      The status should be failure
      The stdout should include "unknown REPLICATION_MODE 'primary'"
    End
  End

  Describe "build_replication_source_auth()"
    setup_auth() {
      echo "" > $redis_real_conf
      REDIS_REPL_USER="kbreplicator"
    }
    Before 'setup_auth'

    cleanup_auth() {
      unset REPLICATION_MODE REPLICATION_SOURCE_USER REPLICATION_SOURCE_PASSWORD REDIS_REPL_USER
    }
    After 'cleanup_auth'

    It "authenticates a follower with the source's account"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_USER="east-replicator"
      REPLICATION_SOURCE_PASSWORD="east-secret"
      When call build_replication_source_auth
      The status should be success
      The stdout should include "as east-replicator"
      The stdout should not include "east-secret"
      The contents of file "$redis_real_conf" should include 'masteruser "east-replicator"'
      The contents of file "$redis_real_conf" should include 'masterauth "east-secret"'
    End

    It "keeps the source password out of the trace"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_PASSWORD="east-secret"
      # what the helpers do outside unit tests
      unset_xtrace_when_ut_mode_false() { set +x; }
      set_xtrace_when_ut_mode_false() { set -x; }
      traced() { set -x; build_replication_source_auth; set +x; }
      When call traced
      The status should be success
      The stdout should include "as kbreplicator"
      The stderr should not include "east-secret"
      The contents of file "$redis_real_conf" should include 'masterauth "east-secret"'
    End

    It "quotes a password redis.conf would otherwise split or end"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_PASSWORD=$'a b"c\\d\nreplicaof evil 1'
      # a directive of its own would start a line
      directive_lines() { grep -c '^replicaof' "$redis_real_conf" || true; }
      When call build_replication_source_auth
      The status should be success
      The stdout should include "as kbreplicator"
      The contents of file "$redis_real_conf" should include 'masterauth "a b\"c\\d\nreplicaof evil 1"'
      The result of function directive_lines should eq 0
    End

    It "keeps this deployment's replication user when the source names none"
      REPLICATION_MODE="follower"
      REPLICATION_SOURCE_PASSWORD="east-secret"
      When call build_replication_source_auth
      The status should be success
      The stdout should include "as kbreplicator"
      The contents of file "$redis_real_conf" should include 'masteruser "kbreplicator"'
    End

    It "writes nothing without a source password"
      REPLICATION_MODE="follower"
      When call build_replication_source_auth
      The status should be success
      The contents of file "$redis_real_conf" should not include "masterauth"
    End

    It "writes nothing for a fenced deployment"
      REPLICATION_MODE="fenced"
      REPLICATION_SOURCE_PASSWORD="east-secret"
      When call build_replication_source_auth
      The status should be success
      The contents of file "$redis_real_conf" should not include "masterauth"
    End
  End

  Describe "remove_component_from_sentinels()"
    setup_sentinels() {
      SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
      SENTINEL_POD_FQDN_LIST="sent-0.example,sent-1.example,sent-2.example"
      REDIS_COMPONENT_NAME="graph-falkordb"
      timeout() { shift; "$@"; }
    }
    Before 'setup_sentinels'

    cleanup_sentinels() {
      unset SENTINEL_COMPONENT_NAME SENTINEL_POD_FQDN_LIST REDIS_COMPONENT_NAME CUSTOM_SENTINEL_MASTER_NAME SENTINEL_PASSWORD SENTINEL_USER
    }
    After 'cleanup_sentinels'

    It "asks every sentinel to forget the deployment and goes on past one that cannot be asked"
      redis-cli() {
        case "$*" in
          *sent-0.example*) printf 'OK\r\n' ;;
          *sent-1.example*) echo "ERR No such master with that name" ;;
          *) echo "Could not connect to Redis at sent-2.example:26379: Connection refused" >&2; return 1 ;;
        esac
      }
      When call remove_component_from_sentinels
      The status should be success
      The stdout should include "sentinel sent-0.example no longer monitors graph-falkordb."
      The stdout should include "sentinel sent-1.example does not monitor graph-falkordb."
      The stdout should include "Warning: could not make sentinel sent-2.example stop monitoring graph-falkordb: Could not connect"
    End

    It "keeps going under set -e when a sentinel cannot be reached"
      redis-cli() { echo "Could not connect to Redis at sent:26379: Connection refused" >&2; return 1; }
      strict() { set -e; remove_component_from_sentinels; echo "still starting"; }
      When run strict
      The status should be success
      The stdout should include "Warning: could not make sentinel sent-2.example stop monitoring"
      The stdout should include "still starting"
    End

    It "uses the custom master name and passes the password outside the arguments"
      CUSTOM_SENTINEL_MASTER_NAME="mymaster"
      SENTINEL_PASSWORD="sentinel-secret"
      SENTINEL_POD_FQDN_LIST="sent-0.example"
      SENTINEL_USER="sentinel-admin"
      redis-cli() { echo "args=$* auth=$REDISCLI_AUTH"; }
      When call remove_component_from_sentinels
      The status should be success
      The stdout should include "--user sentinel-admin"
      The stdout should include "sentinel remove mymaster"
      The stdout should include "auth=sentinel-secret"
      The stdout should not include "-a sentinel-secret"
    End

    It "sends no password to a password-less sentinel, even one inherited"
      export REDISCLI_AUTH="inherited-secret"
      # A password-less sentinel rejects the AUTH an inherited password sends.
      redis-cli() {
        if [ -n "${REDISCLI_AUTH:-}" ]; then echo "ERR AUTH <password> called without any password configured"; return 0; fi
        printf 'OK\r\n'
      }
      When call remove_component_from_sentinels
      The status should be success
      The stdout should include "sentinel sent-0.example no longer monitors graph-falkordb."
      The stdout should not include "Warning"
      The variable REDISCLI_AUTH should eq "inherited-secret"
    End

    It "does nothing without sentinels"
      unset SENTINEL_COMPONENT_NAME
      redis-cli() { echo "called"; }
      When call remove_component_from_sentinels
      The status should be success
      The stdout should eq ""
    End
  End

  Describe "parse_redis_announce_addr()"
    It "parses redis advertised service correctly when matching svc is found"
      export REDIS_ADVERTISED_PORT="redis-redis-redis-advertised-0:31000,redis-redis-redis-advertised-1:32000"
      export CURRENT_POD_HOST_IP="10.0.0.1"
      When call parse_redis_announce_addr "redis-redis-0"
      The variable redis_announce_port_value should eq "31000"
      The variable redis_announce_host_value should eq "10.0.0.1"
      The stdout should include "Found matching svcName and port for podName 'redis-redis-0'"
    End

    It "exits with error when no matching svc is found"
      export REDIS_ADVERTISED_PORT="redis-redis-redis-advertised-0:31000,redis-redis-redis-advertised-1:32000"
      export CURRENT_POD_HOST_IP="10.0.0.2"
      When run parse_redis_announce_addr "redis-redis-2"
      The status should be failure
      The stdout should include "Error: No matching svcName and port found for podName 'redis-redis-2'"
    End

    It "ignores parsing when REDIS_ADVERTISED_PORT env is not set"
      unset REDIS_ADVERTISED_PORT
      When call parse_redis_announce_addr "redis-redis-0"
      The status should be success
      The stdout should include "Environment variable REDIS_ADVERTISED_PORT not found. Ignoring."
    End
  End

  Describe "check_current_pod_is_primary()"
    Context 'mapping with pod name'
      un_setup() {
        unset CURRENT_POD_NAME
        unset REDIS_COMPONENT_NAME
        unset primary
      }
      After 'un_setup'

      It "returns true when current pod name matches the primary"
        export CURRENT_POD_NAME="redis-redis-0"
        export REDIS_COMPONENT_NAME="redis-redis"
        primary="redis-redis-0.redis-redis-headless.default"
        When call check_current_pod_is_primary
        The status should be success
        The stdout should include "current pod is primary with name mapping"
      End

      It "returns false when current pod does not match the primary"
        export CURRENT_POD_NAME="redis-redis-1"
        export REDIS_COMPONENT_NAME="redis-redis"
        primary="redis-redis-0.redis-redis-headless.default"
        When call check_current_pod_is_primary
        The status should be failure
      End
    End

    Context 'mapping with pod ip and service port'
      setup() {
        export CURRENT_POD_NAME="redis-redis-0"
        export CURRENT_POD_IP="10.0.0.1"
        service_port="6379"
        primary="10.0.0.1"
        primary_port="6379"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_POD_IP
        unset CURRENT_POD_NAME
        unset service_port
        unset primary
        unset primary_port
      }
      After 'un_setup'

      It "returns true when current pod IP and service port matches the primary"
        When call check_current_pod_is_primary
        The status should be success
        The stdout should include "current pod is primary with pod ip mapping"
      End
    End

    Context 'mapping with advertised svc host and port'
      setup() {
        export CURRENT_POD_NAME="redis-redis-0"
        export CURRENT_POD_IP="10.0.0.1"
        service_port="6379"
        redis_announce_host_value="172.0.0.1"
        redis_announce_port_value="31000"
      }
      Before "setup"

      un_setup() {
        unset CURRENT_POD_IP
        unset service_port
        unset primary
        unset primary_port
        unset redis_announce_host_value
        unset redis_announce_port_value
      }
      After 'un_setup'

      It "returns false when current redis_announce_host_value and redis_announce_port_value exist but not match"
        primary="172.0.0.1"
        primary_port="32000"
        When call check_current_pod_is_primary
        The status should be failure
        The stdout should include "redis advertised svc host and port exist but not match"
      End

      It "returns true when current redis_announce_host_value and redis_announce_port_value matches the primary"
        primary="172.0.0.1"
        primary_port="31000"
        When call check_current_pod_is_primary
        The status should be success
        The stdout should include "current pod is primary with advertised svc mapping"
      End
    End

    Context 'mapping with the announce hostname override'
      setup() {
        export CURRENT_POD_NAME="redis-redis-0"
        export REDIS_COMPONENT_NAME="redis-redis"
        export ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).redis.example.com'
      }
      Before "setup"

      un_setup() {
        unset CURRENT_POD_NAME
        unset REDIS_COMPONENT_NAME
        unset ANNOUNCE_HOSTNAME_OVERRIDE
        unset primary
      }
      After 'un_setup'

      It "returns true when the primary is this pod under its override hostname"
        primary="redis-redis-0.redis.example.com"
        When call check_current_pod_is_primary
        The status should be success
        The stdout should include "current pod is primary with announce hostname mapping"
      End

      It "returns false when the primary is another pod's override hostname"
        primary="redis-redis-1.redis.example.com"
        When call check_current_pod_is_primary
        The status should be failure
      End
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

  Describe "build_sentinel_get_master_addr_by_name_command()"
    It "builds sentinel get-master-addr-by-name command correctly"
      export REDIS_COMPONENT_NAME="redis-redis"
      export SENTINEL_SERVICE_PORT="26379"
      When call build_sentinel_get_master_addr_by_name_command "sentinel1.redis-sentinel-headless"
      The output should eq "timeout 5 redis-cli  -h sentinel1.redis-sentinel-headless -p 26379 sentinel get-master-addr-by-name redis-redis"
    End

    It "builds sentinel get-master-addr-by-name command correctly"
      export REDIS_COMPONENT_NAME="redis-redis"
      export SENTINEL_SERVICE_PORT="26379"
      export SENTINEL_PASSWORD="sentinel_password"
      When call build_sentinel_get_master_addr_by_name_command "sentinel1.redis-sentinel-headless"
      The output should eq "timeout 5 redis-cli  -h sentinel1.redis-sentinel-headless -p 26379 -a sentinel_password sentinel get-master-addr-by-name redis-redis"
    End
  End

  Describe "get_master_addr_by_name_from_sentinel()"
    It "handles empty sentinel password"
      unset SENTINEL_PASSWORD
      build_sentinel_get_master_addr_by_name_command() {
        echo "echo $SENTINEL_PASSWORD 1111"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Empty primary info retrieved from sentinel"
      The stdout should include "execute get-master-addr-by-name command: echo  1111"
    End

    It "handles not empty sentinel password"
      SENTINEL_PASSWORD="sentinel_password"
      build_sentinel_get_master_addr_by_name_command() {
        echo "echo $SENTINEL_PASSWORD"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Empty primary info retrieved from sentinel"
      The stdout should include "execute get-master-addr-by-name command: echo ********"
    End

    It "retrieves primary info from sentinel successfully"
      # Mock the command to get redis master addr info from sentinel
      build_sentinel_get_master_addr_by_name_command() {
        mock_output="172.18.0.3 31081"
        # shellcheck disable=SC2028
        echo "echo '$mock_output'"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be success
      The stdout should include "Successfully retrieved primary info from sentinel"
    End

    It "handles empty primary info from sentinel"
      build_sentinel_get_master_addr_by_name_command() {
        echo "echo ''"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Empty primary info retrieved from sentinel"
    End

    It "retries on timeout error from sentinel"
      build_sentinel_get_master_addr_by_name_command() {
        echo "return 124"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Timeout occurred while retrieving primary info from sentinel. Retrying..."
    End

    It "reports NOAUTH as an authentication failure with an empty password"
      unset SENTINEL_PASSWORD
      build_sentinel_get_master_addr_by_name_command() {
        echo "echo 'NOAUTH Authentication required.'"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Authentication failed on sentinel: sentinel1.redis-sentinel-headless (NOAUTH Authentication required.); SENTINEL_PASSWORD is empty."
      The variable REDIS_SENTINEL_AUTH_FAILED should eq "true"
      The variable REDIS_SENTINEL_MONITORS_NO_PRIMARY should eq "false"
    End

    It "reports WRONGPASS as a rejected password even when redis-cli exits non-zero"
      SENTINEL_PASSWORD="stale"
      build_sentinel_get_master_addr_by_name_command() {
        echo "echo 'WRONGPASS invalid username-password pair or user is disabled.'; false"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "SENTINEL_PASSWORD was rejected."
      The variable REDIS_SENTINEL_AUTH_FAILED should eq "true"
    End

    It "reports an AUTH failure redis-cli prints on stderr"
      SENTINEL_PASSWORD="stale"
      build_sentinel_get_master_addr_by_name_command() {
        echo "echo 'AUTH failed: WRONGPASS invalid username-password pair or user is disabled.' >&2; echo ''"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "(AUTH failed: WRONGPASS invalid username-password pair or user is disabled.); SENTINEL_PASSWORD was rejected."
      The stderr should include "AUTH failed: WRONGPASS"
      The variable REDIS_SENTINEL_AUTH_FAILED should eq "true"
      The variable REDIS_SENTINEL_MONITORS_NO_PRIMARY should eq "false"
    End

    Describe "when the sentinel stderr capture fails"
      setup_query_marker() { query_marker="$(command mktemp -d)/queried"; }
      cleanup_query_marker() { rm -rf "$(dirname "$query_marker")"; }
      Before "setup_query_marker"
      After "cleanup_query_marker"

      It "exits rather than query a sentinel when stderr cannot be captured"
        build_sentinel_get_master_addr_by_name_command() {
          echo "touch '$query_marker'"
        }
        mktemp() { return 1; }
        When run get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
        The status should be failure
        The stdout should include "cannot create a temporary file to capture the sentinel reply's stderr"
        The path "$query_marker" should not be exist
      End

      It "exits when the captured stderr cannot be read"
        build_sentinel_get_master_addr_by_name_command() {
          echo "echo 'AUTH failed: WRONGPASS' >&2; echo ''"
        }
        cat() { return 1; }
        When run get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
        The status should be failure
        The stdout should include "cannot read the captured stderr of the sentinel reply"
        The stdout should not include "Empty primary info retrieved from sentinel"
      End
    End

    It "does not take an announced host named like an error code for an auth error"
      build_sentinel_get_master_addr_by_name_command() {
        echo "printf 'NOAUTH-primary.example.com\\n6379\\n'"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be success
      The stdout should include "Successfully retrieved primary info from sentinel"
      The variable REDIS_SENTINEL_PRIMARY_INFO[0] should eq "NOAUTH-primary.example.com"
    End

    It "does not take an announced host named exactly like an error code for an auth error"
      build_sentinel_get_master_addr_by_name_command() {
        echo "printf 'WRONGPASS\\n6379\\n'"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be success
      The stdout should include "Successfully retrieved primary info from sentinel"
      The variable REDIS_SENTINEL_PRIMARY_INFO[0] should eq "WRONGPASS"
      The variable REDIS_SENTINEL_AUTH_FAILED should not eq "true"
    End

    It "retries on other errors from sentinel"
      build_sentinel_get_master_addr_by_name_command() {
        echo "return 1"
      }
      When call get_master_addr_by_name_from_sentinel "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Error occurred while retrieving primary info from sentinel. Retrying..."
    End
  End

  Describe "retry_get_master_addr_by_name_from_sentinel()"
    Describe "with an authentication error followed by timeouts"
      setup_attempt_file() { attempt_file=$(mktemp); }
      cleanup_attempt_file() { rm -f "$attempt_file"; }
      Before "setup_attempt_file"
      After "cleanup_attempt_file"

    It "keeps an authentication failure when later attempts time out"
      SENTINEL_PASSWORD=""
      build_sentinel_get_master_addr_by_name_command() {
        if [ ! -s "$attempt_file" ]; then
          echo 1 > "$attempt_file"
          echo "echo 'NOAUTH Authentication required.'"
        else
          echo "return 124"
        fi
      }
      When call retry_get_master_addr_by_name_from_sentinel 3 0 "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Authentication failed on sentinel"
      The stdout should include "Timeout occurred while retrieving primary info from sentinel"
      The stderr should include "failed after 3 retries"
      The variable REDIS_SENTINEL_AUTH_FAILED should eq "true"
    End
    End

    It "resets the authentication failure for the next sentinel"
      REDIS_SENTINEL_AUTH_FAILED="true"
      get_master_addr_by_name_from_sentinel() { return 0; }
      When call retry_get_master_addr_by_name_from_sentinel 1 0 "sentinel2.redis-sentinel-headless"
      The status should be success
      The variable REDIS_SENTINEL_AUTH_FAILED should eq "false"
    End

    It "retries to get primary info from sentinel successfully"
      get_master_addr_by_name_from_sentinel() {
        # mock get_master_addr_by_name_from_sentinel success
        return 0
      }
      When call retry_get_master_addr_by_name_from_sentinel 2 1 "sentinel1.redis-sentinel-headless"
      The status should be success
    End

    It "retries to get primary info from sentinel and fails"
      get_master_addr_by_name_from_sentinel() {
        # mock get_master_addr_by_name_from_sentinel failure
        return 1
      }
      When call retry_get_master_addr_by_name_from_sentinel 1 1 "sentinel1.redis-sentinel-headless"
      The status should be failure
      The stdout should include "Failed to retrieve primary info from sentinel"
      The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
    End
  End

  Describe "get_default_initialize_primary_node()"
    Context "when min lexicographical order pod fqdn exists"
      setup() {
        export REDIS_POD_NAME_LIST="redis-2,redis-1,redis-0"
        export REDIS_POD_FQDN_LIST="redis-2.redis-headless.default,redis-1.redis-headless.default,redis-0.redis-headless.default"
        service_port="6379"
      }
      Before "setup"

      un_setup() {
        unset REDIS_POD_NAME_LIST
        unset REDIS_POD_FQDN_LIST
        unset service_port
      }
      After "un_setup"

      It "gets the minimum lexicographical order pod name as default primary node"
        When call get_default_initialize_primary_node
        The variable primary should eq "redis-0.redis-headless.default"
        The variable primary_port should eq "6379"
        The stdout should include "get the minimum lexicographical order pod name: redis-0.redis-headless.default as default primary node"
      End
    End

    Context "when min lexicographical order pod fqdn does not exist"
      setup() {
        export REDIS_POD_NAME_LIST="redis-2,redis-1,redis-0"
        export REDIS_POD_FQDN_LIST="redis-2.redis-headless.default,redis-1.redis-headless.default"
        service_port="6379"
      }
      Before "setup"

      un_setup() {
        unset REDIS_POD_NAME_LIST
        unset REDIS_POD_FQDN_LIST
        unset service_port
      }
      After "un_setup"

      It "exits with error if failed to get min lexicographical order pod fqdn"
        When run get_default_initialize_primary_node
        The status should be failure
        The stdout should include "Error: Failed to get min lexicographical order pod: $CURRENT_POD_NAME fqdn from redis pod fqdn list: redis-2.redis-headless.default,redis-1.redis-headless.default. Exiting."
      End
    End
  End

  Describe "init_or_get_primary_from_redis_sentinel()"
    Context "when SENTINEL_COMPONENT_NAME is not set"
      setup() {
        primary=""
        primary_port=""
        unset SENTINEL_COMPONENT_NAME
      }
      Before "setup"

      It "gets default primary node if SENTINEL_COMPONENT_NAME is not set and there is no data"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        redis_data_dir_has_persisted_data() { return 1; }
        get_default_initialize_primary_node() {
          # shellcheck disable=SC2034
          primary="fake-primary"
          # shellcheck disable=SC2034
          primary_port="fake-primary-port"
        }
        When call init_or_get_primary_from_redis_sentinel
        The status should be success
        The stdout should include "SENTINEL_COMPONENT_NAME env is not set and ./falkordb-data has no persisted data, use default primary node"
        The variable primary should eq "fake-primary"
        The variable primary_port should eq "fake-primary-port"
      End

      Context "and the pod has data"
        setup_peers() {
          CURRENT_POD_NAME="redis-1"
          REDIS_COMPONENT_NAME="redis"
          REDIS_POD_FQDN_LIST="redis-0.redis-headless.default,redis-1.redis-headless.default,redis-2.redis-headless.default"
          REDIS_POD_NAME_LIST="redis-0,redis-1,redis-2"
          service_port=6379
        }
        cleanup_peers() { unset CURRENT_POD_NAME REDIS_COMPONENT_NAME REDIS_POD_FQDN_LIST REDIS_POD_NAME_LIST; }
        Before "setup_peers"
        After "cleanup_peers"
        redis_data_dir_has_persisted_data() { persisted_data_entry="dump.rdb"; return 0; }

        It "follows a pod that runs as master, such as one promoted out of REPLICATION_MODE"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_peer_replication_role() {
            case "$1" in
              redis-2.*) echo "master" ;;
              *) echo "slave redis-2.redis-headless.default 6379" ;;
            esac
          }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "follow the live primary redis-2.redis-headless.default"
          The variable primary should eq "redis-2.redis-headless.default"
          The variable primary_port should eq "6379"
        End

        It "takes the role back when the replicas still follow this pod"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_peer_replication_role() { echo "slave redis-1.redis-headless.default 6379"; }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "replicate from this pod, take the primary role back."
          The variable primary should eq "redis-1.redis-headless.default"
        End

        It "takes the default when no other pod answers"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_peer_replication_role() { :; }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "no other pod is running as primary, use default primary node."
          The variable primary should eq "redis-0.redis-headless.default"
        End

        Context "and a recorded role"
          setup_record() { last_role_file=$(mktemp); }
          cleanup_record() { rm -f "$last_role_file"; }
          Before "setup_record"
          After "cleanup_record"

          It "takes the role back when no other pod answers and this pod last ran as primary"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            echo "master redis-1" > "$last_role_file"
            get_peer_replication_role() { :; }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "no other pod answers and this pod last ran as primary, take the primary role back."
            The variable primary should eq "redis-1.redis-headless.default"
          End

          It "ignores a record that names another pod, such as one copied from its volume"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            echo "master redis-0" > "$last_role_file"
            get_peer_replication_role() { :; }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "use default primary node."
            The variable primary should eq "redis-0.redis-headless.default"
          End

          It "ignores a record with a role it doesn't know"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            echo "primary-ish redis-1" > "$last_role_file"
            get_peer_replication_role() { :; }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "use default primary node."
            The variable primary should eq "redis-0.redis-headless.default"
          End

          It "takes the default when there is no record"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            rm -f "$last_role_file"
            get_peer_replication_role() { :; }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "use default primary node."
            The variable primary should eq "redis-0.redis-headless.default"
          End

          It "still follows a live master over the record"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            echo "master redis-1" > "$last_role_file"
            get_peer_replication_role() {
              case "$1" in
                redis-2.*) echo "master" ;;
                *) ;;
              esac
            }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "follow the live primary redis-2.redis-headless.default"
            The variable primary should eq "redis-2.redis-headless.default"
          End

          It "waits for another pod when this pod last ran as a replica, and follows the master that answers"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            echo "slave redis-1" > "$last_role_file"
            rounds=$(mktemp)
            get_peer_replication_role() {
              # redis-2 answers from the second round on
              case "$1" in
                redis-2.*) [ "$(wc -l < "$rounds")" -ge 2 ] && echo "master" ;;
                redis-0.*) echo x >> "$rounds" ;;
              esac
            }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "waiting for the primary to answer (attempt 1/12)"
            The stdout should not include "attempt 2/12"
            The variable primary should eq "redis-2.redis-headless.default"
            rm -f "$rounds"
          End

          It "refuses the default when this pod last ran as a replica and no other pod ever answers"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            echo "slave redis-1" > "$last_role_file"
            last_role_wait_rounds=2
            get_peer_replication_role() { :; }
            When run init_or_get_primary_from_redis_sentinel
            The status should be failure
            The stdout should include "attempt 2/2"
            The stdout should include "Error: no other pod answers and this pod last ran as a replica; refusing to pick the default primary"
          End

          It "takes the default when this pod last ran as a replica but has no other pod"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            echo "slave redis-1" > "$last_role_file"
            REDIS_POD_FQDN_LIST="redis-1.redis-headless.default"
            REDIS_POD_NAME_LIST="redis-1"
            get_peer_replication_role() { :; }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "use default primary node."
            The variable primary should eq "redis-1.redis-headless.default"
          End
        End
      End
    End

    Context "when SENTINEL_POD_FQDN_LIST is not set"
      setup() {
        export SENTINEL_COMPONENT_NAME="redis-sentinel"
        unset SENTINEL_POD_FQDN_LIST
      }
      Before "setup"

      un_setup() {
        unset SENTINEL_COMPONENT_NAME
      }
      After "un_setup"

      It "exits with error if SENTINEL_POD_FQDN_LIST is not set"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        When run init_or_get_primary_from_redis_sentinel
        The status should be failure
        The stdout should include "Error: Required environment variable SENTINEL_POD_FQDN_LIST is not set."
      End
    End

    Context "when primary info is retrieved from sentinels"
      setup() {
        export SENTINEL_COMPONENT_NAME="redis-sentinel"
        export SENTINEL_POD_FQDN_LIST="sentinel-0.redis-sentinel-headless,sentinel-1.redis-sentinel-headless,sentinel-2.redis-sentinel-headless"
      }
      Before "setup"

      un_setup() {
        unset SENTINEL_COMPONENT_NAME
        unset SENTINEL_POD_FQDN_LIST
      }
      After "un_setup"

      It "retrieves primary info from multiple sentinels and selects the one with max count"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        build_sentinel_get_master_addr_by_name_command() {
          mock_output="172.18.0.3 31081"
          # shellcheck disable=SC2028
          echo "echo '$mock_output'"
        }
        When call init_or_get_primary_from_redis_sentinel
        The status should be success
        The variable primary should eq "172.18.0.3"
        The variable primary_port should eq "31081"
        The stdout should include "sentinel:sentinel-0.redis-sentinel-headless has master info: 172.18.0.3 31081"
        The stdout should include "sentinel:sentinel-1.redis-sentinel-headless has master info: 172.18.0.3 31081"
        The stdout should include "sentinel:sentinel-2.redis-sentinel-headless has master info: 172.18.0.3 31081"
      End
    End

    Context "when no sentinel returns primary info"
      setup() {
        # shellcheck disable=SC2034
        retry_times=1
        # shellcheck disable=SC2034
        retry_delay_second=1
        export REDIS_POD_NAME_LIST="redis-1,redis-0"
        export SENTINEL_COMPONENT_NAME="redis-sentinel"
        export SENTINEL_POD_FQDN_LIST="sentinel-0.redis-sentinel-headless,sentinel-1.redis-sentinel-headless"
        primary=""
        primary_port=""
        # the files the scripts write before the server ever runs, plus mkfs's lost+found
        mkdir -p "$redis_data_dir/lost+found"
        echo "user default on" > "$redis_data_dir/users.acl"
        echo "" > "$redis_data_dir/.fixed_pod_ip_enabled"
        # a finished restore's record, which the sharded restore leaves next to users.acl alone
        echo "fdb-backup" > "$redis_data_dir/.kb-data-protection-done"
      }
      Before "setup"

      un_setup() {
        unset REDIS_POD_NAME_LIST
        unset SENTINEL_COMPONENT_NAME
        unset SENTINEL_POD_FQDN_LIST
        chmod 755 "$redis_data_dir" 2>/dev/null
        rm -rf "$redis_data_dir"
      }
      After "un_setup"

      # by default every sentinel is reachable and monitors no master (nil reply)
      build_sentinel_get_master_addr_by_name_command() {
        echo "echo ''"
      }
      unreachable_sentinels() {
        build_sentinel_get_master_addr_by_name_command() {
          echo "false"
        }
      }
      get_default_initialize_primary_node() {
        echo "default primary fallback called"
        # shellcheck disable=SC2034
        primary="fake-primary1"
        # shellcheck disable=SC2034
        primary_port="fake-primary-port1"
      }

      It "falls back to the default primary when the data dir holds no persisted data"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        When call init_or_get_primary_from_redis_sentinel
        The status should be success
        The stdout should include "Empty primary info retrieved from sentinel"
        The stdout should include "Failed to retrieve primary info from sentinel: sentinel-1.redis-sentinel-headless"
        The stdout should include "no primary node found from all redis sentinels and $redis_data_dir has no persisted data, use default primary node for first bootstrap."
        The stdout should include "default primary fallback called"
        The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        The variable primary should eq "fake-primary1"
        The variable primary_port should eq "fake-primary-port1"
      End

      It "falls back to the default primary when the data dir does not exist"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        rm -rf "$redis_data_dir"
        When call init_or_get_primary_from_redis_sentinel
        The status should be success
        The stdout should include "default primary fallback called"
        The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        The variable primary should eq "fake-primary1"
      End

      Context "when sentinels are down"
        Parameters
          "dump.rdb" file
          "appendonlydir" dir
          "appendonly.aof" file
          "temp-123.rdb" file
          ".kb-data-protection" file
          ".restore_keys" dir
        End

        It "exits non-zero without the default primary when sentinels are down and $1 is persisted"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          unreachable_sentinels
          if [ "$2" = "dir" ]; then mkdir -p "$redis_data_dir/$1"; else echo "persisted" > "$redis_data_dir/$1"; fi
          When run init_or_get_primary_from_redis_sentinel
          The status should be failure
          The stdout should include "Error occurred while retrieving primary info from sentinel"
          The stdout should include "Error: no primary node found from all redis sentinels (0 of 2 reachable without a primary) and $redis_data_dir already holds persisted data ($1); refusing to fall back to the default primary while sentinel is configured. Exiting."
          The stdout should not include "default primary fallback called"
          The stdout should not include "use default primary node for first bootstrap"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        End
      End

      Context "when every sentinel is reachable and monitors no master"
        peers_setup() {
          export CURRENT_POD_NAME="redis-1"
          export REDIS_POD_FQDN_LIST="redis-0.redis-headless.default,redis-1.redis-headless.default,redis-2.redis-headless.default"
          service_port="6379"
          echo "persisted" > "$redis_data_dir/dump.rdb"
        }
        Before "peers_setup"

        peers_un_setup() {
          unset CURRENT_POD_NAME
          unset REDIS_POD_FQDN_LIST
          unset service_port
        }
        After "peers_un_setup"

        It "falls back to the default primary with persisted data when no other pod runs as primary"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          # a cluster restored from backup: data is in place, sentinels are fresh, peers still starting
          get_peer_replication_role() {
            [ "$1" = "redis-1.redis-headless.default" ] && echo "asked the current pod"
            return 0
          }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "every sentinel is reachable and none monitors $REDIS_COMPONENT_NAME, while $redis_data_dir holds persisted data (dump.rdb); looking for a live primary among the other pods."
          The stdout should include "pod redis-0.redis-headless.default replication role: unreachable"
          The stdout should include "pod redis-2.redis-headless.default replication role: unreachable"
          The stdout should not include "asked the current pod"
          The stdout should include "no other pod is running as primary, use default primary node."
          The stdout should include "default primary fallback called"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          The variable primary should eq "fake-primary1"
        End

        It "follows a live primary instead of the default when sentinels lost their state"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_peer_replication_role() {
            case "$1" in
              redis-2.*) echo "master" ;;
              *) echo "slave redis-2.redis-headless.default 6379" ;;
            esac
          }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "follow the live primary redis-2.redis-headless.default reported by the pod itself."
          The stdout should not include "default primary fallback called"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          The variable primary should eq "redis-2.redis-headless.default"
          The variable primary_port should eq "6379"
        End

        It "takes the primary role back when the other pods replicate from it"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          # the primary restarts in a rolling update after the sentinels lost their state
          get_peer_replication_role() { echo "slave redis-1.redis-headless.default 6379"; }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "pod redis-0.redis-headless.default replication role: slave of redis-1.redis-headless.default"
          The stdout should include "no other pod is running as primary and redis-0.redis-headless.default redis-2.redis-headless.default replicate from this pod, take the primary role back."
          The stdout should not include "default primary fallback called"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          The variable primary should eq "redis-1.redis-headless.default"
          The variable primary_port should eq "6379"
        End

        It "takes the primary role back when a replica names it by its announce hostname"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_announce_hostname_override_or_default() { echo "redis-1.example.com"; }
          ANNOUNCE_HOSTNAME_OVERRIDE="redis-{pod}.example.com"
          get_peer_replication_role() {
            case "$1" in
              redis-0.*) echo "slave redis-1.example.com 6379" ;;
            esac
          }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "no other pod is running as primary and redis-0.redis-headless.default replicate from this pod, take the primary role back."
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          The variable primary should eq "redis-1.redis-headless.default"
        End

        It "exits non-zero instead of the default when the other pods replicate from a pod that is not up"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          # redis-0, the default, is a replica of redis-2, which is restarting
          get_peer_replication_role() {
            case "$1" in
              redis-0.*) echo "slave redis-2.redis-headless.default 6379" ;;
            esac
          }
          When run init_or_get_primary_from_redis_sentinel
          The status should be failure
          The stdout should include "Error: no other pod is running as primary and redis-0.redis-headless.default replicate from a pod that is not; waiting for it rather than picking the default primary. Exiting."
          The stdout should not include "default primary fallback called"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        End

        It "exits non-zero when some replicas follow this pod and others another one"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_peer_replication_role() {
            case "$1" in
              redis-0.*) echo "slave redis-1.redis-headless.default 6379" ;;
              redis-2.*) echo "slave 10.0.0.9 6379" ;;
            esac
          }
          When run init_or_get_primary_from_redis_sentinel
          The status should be failure
          The stdout should include "Error: no other pod is running as primary, redis-0.redis-headless.default replicate from this pod but redis-2.redis-headless.default from another; refusing to pick a primary. Exiting."
          The stdout should not include "take the primary role back"
          The stdout should not include "default primary fallback called"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        End

        It "takes the primary role back behind a NodePort after moving to another node"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          # the replica still names the node redis-1 ran on before the restart
          redis_announce_via_nodeport="true"
          redis_announce_host_value="172.18.0.4"
          redis_announce_port_value="31001"
          CURRENT_POD_IP="10.42.0.7"
          get_peer_replication_role() {
            case "$1" in
              redis-0.*) echo "slave 172.18.0.3 31001" ;;
            esac
          }
          When call init_or_get_primary_from_redis_sentinel
          The status should be success
          The stdout should include "no other pod is running as primary and redis-0.redis-headless.default replicate from this pod, take the primary role back."
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          The variable primary should eq "redis-1.redis-headless.default"
        End

        It "does not match another pod's NodePort on this pod's old node"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          redis_announce_via_nodeport="true"
          redis_announce_host_value="172.18.0.4"
          redis_announce_port_value="31001"
          get_peer_replication_role() {
            case "$1" in
              redis-0.*) echo "slave 172.18.0.4 31002" ;;
            esac
          }
          When run init_or_get_primary_from_redis_sentinel
          The status should be failure
          The stdout should include "replicate from a pod that is not; waiting for it"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        End

        Context "in host network mode"
          host_network_setup() {
            export REDIS_HOST_NETWORK_PORT="6379"
            redis_announce_host_value="172.18.0.4"
            redis_announce_port_value="6379"
            CURRENT_POD_IP="172.18.0.4"
          }
          Before "host_network_setup"

          host_network_un_setup() {
            unset REDIS_HOST_NETWORK_PORT
          }
          After "host_network_un_setup"

          It "does not take the role through a node address, which any pod on that node shares"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            # another pod may have run on this node and been primary, with the same replication ID
            get_peer_replication_role() {
              case "$1" in
                redis-0.*) echo "slave 172.18.0.4 6379" ;;
              esac
            }
            When run init_or_get_primary_from_redis_sentinel
            The status should be failure
            The stdout should include "replicate from a pod that is not; waiting for it"
            The stdout should not include "take the primary role back"
            The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          End

          It "takes the role back through its fqdn"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            get_peer_replication_role() {
              case "$1" in
                redis-0.*) echo "slave redis-1.redis-headless.default 6379" ;;
              esac
            }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "replicate from this pod, take the primary role back."
            The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          End

          It "takes the role back through its announce hostname override"
            Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
            ANNOUNCE_HOSTNAME_OVERRIDE="redis-{pod}.example.com"
            get_announce_hostname_override_or_default() { echo "redis-1.example.com"; }
            get_peer_replication_role() {
              case "$1" in
                redis-0.*) echo "slave redis-1.example.com 6379" ;;
              esac
            }
            When call init_or_get_primary_from_redis_sentinel
            The status should be success
            The stdout should include "replicate from this pod, take the primary role back."
            The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
          End
        End

        It "exits non-zero when several other pods run as master"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_peer_replication_role() { echo "master"; }
          When run init_or_get_primary_from_redis_sentinel
          The status should be failure
          The stdout should include "Error: cannot tell which pod is the live primary (both redis-0.redis-headless.default and redis-2.redis-headless.default run as master); refusing to pick a primary. Exiting."
          The stdout should not include "default primary fallback called"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        End

        It "exits non-zero when a reachable pod's role cannot be read"
          Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
          get_peer_replication_role() { echo "unknown"; }
          When run init_or_get_primary_from_redis_sentinel
          The status should be failure
          The stdout should include "(pod redis-0.redis-headless.default is reachable but its role is unknown)"
          The stdout should not include "default primary fallback called"
          The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
        End
      End

      It "exits non-zero with persisted data when only some sentinels are reachable"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        build_sentinel_get_master_addr_by_name_command() {
          if [ "$1" = "sentinel-0.redis-sentinel-headless" ]; then echo "echo ''"; else echo "false"; fi
        }
        echo "persisted" > "$redis_data_dir/dump.rdb"
        When run init_or_get_primary_from_redis_sentinel
        The status should be failure
        The stdout should include "(1 of 2 reachable without a primary)"
        The stdout should not include "default primary fallback called"
        The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
      End

      It "exits non-zero when sentinels answer with an error reply and data is persisted"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        build_sentinel_get_master_addr_by_name_command() {
          echo "echo 'NOAUTH Authentication required.'"
        }
        echo "persisted" > "$redis_data_dir/dump.rdb"
        When run init_or_get_primary_from_redis_sentinel
        The status should be failure
        The stdout should include "2 of 2 rejected authentication"
        The stdout should not include "default primary fallback called"
        The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
      End

      It "exits non-zero without a fallback when sentinels reject auth even with no persisted data"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        unset SENTINEL_PASSWORD
        build_sentinel_get_master_addr_by_name_command() {
          echo "echo 'NOAUTH Authentication required.'"
        }
        When run init_or_get_primary_from_redis_sentinel
        The status should be failure
        The stdout should include "Authentication failed on sentinel"
        The stdout should include "2 of 2 rejected authentication (SENTINEL_PASSWORD is empty)"
        The stdout should not include "default primary fallback called"
        The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
      End

      It "keeps a rejected SENTINEL_PASSWORD out of the production xtrace"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        SENTINEL_PASSWORD="s3cret-value"
        # build the command as production does, password on the command line;
        # only redis-cli's reply is mocked
        build_sentinel_get_master_addr_by_name_command() {
          echo "timeout 5 redis-cli -h $1 -p 26379 -a $SENTINEL_PASSWORD sentinel get-master-addr-by-name $REDIS_COMPONENT_NAME"
        }
        timeout() { echo "NOAUTH Authentication required."; }
        # trace as the container does: set -x at start, toggled by ut_mode=false
        run_traced_like_production() {
          ut_mode="false"
          set -x
          init_or_get_primary_from_redis_sentinel
        }
        When run run_traced_like_production
        The status should be failure
        The stdout should include "2 of 2 rejected authentication (SENTINEL_PASSWORD was rejected)"
        The stdout should include "-a ******** sentinel get-master-addr-by-name"
        The stdout should not include "s3cret-value"
        The stderr should include "sentinel_password_state"
        The stderr should not include "s3cret-value"
      End

      running_as_root() { [ "$(id -u)" = "0" ]; }

      It "exits non-zero when sentinels are down and the data dir cannot be listed"
        Skip if "shell type and version unmatch, please check!" should_skip_when_shell_type_and_version_invalid
        Skip if "root can list any dir" running_as_root
        unreachable_sentinels
        echo "persisted" > "$redis_data_dir/dump.rdb"
        chmod 100 "$redis_data_dir"
        When run init_or_get_primary_from_redis_sentinel
        The status should be failure
        The stdout should include "already holds persisted data ($redis_data_dir is not a listable directory)"
        The stdout should not include "default primary fallback called"
        The stderr should include "Function 'get_master_addr_by_name_from_sentinel' failed after 1 retries"
      End
    End
  End

  Describe "get_sentinel_primary_flags()"
    It "prints the flags field of the sentinel's reply"
      timeout() { shift; "$@"; }
      redis-cli() { printf '%s\n' name mymaster ip falkordb-0 flags "master,failover_in_progress" num-slaves 1; }
      When call get_sentinel_primary_flags "sentinel-0"
      The stdout should eq "master,failover_in_progress"
    End

    It "adds the sentinel's down-after-milliseconds when the reply has it"
      timeout() { shift; "$@"; }
      redis-cli() { printf '%s\r\n' name mymaster flags master down-after-milliseconds 5000 num-slaves 1; }
      When call get_sentinel_primary_flags "sentinel-0"
      The stdout should eq "master 5000"
    End

    It "prints nothing when the sentinel monitors no primary"
      timeout() { shift; "$@"; }
      # redis-cli exits 0 on an error reply
      redis-cli() { echo "ERR No such master with that name"; }
      When call get_sentinel_primary_flags "sentinel-0"
      The status should be success
      The stdout should eq ""
    End

    It "fails when the sentinel cannot be reached"
      timeout() { shift; "$@"; }
      redis-cli() { echo "Could not connect to Redis at sentinel-0:26379: Connection refused" >&2; return 1; }
      When call get_sentinel_primary_flags "sentinel-0"
      The status should be failure
      The stdout should eq ""
    End

    It "fails on any other error reply"
      timeout() { shift; "$@"; }
      redis-cli() { echo "NOAUTH Authentication required."; }
      When call get_sentinel_primary_flags "sentinel-0"
      The status should be failure
    End
  End

  Describe "wait_while_sentinel_fails_over_current_pod()"
    setup() {
      export SENTINEL_COMPONENT_NAME="falkordb-sent"
      export SENTINEL_POD_FQDN_LIST="sentinel-0,sentinel-1"
      sentinel_failover_wait_ms=6000
      flags_calls_file="./sentinel-flags-calls"
    }
    cleanup_sentinel_env() {
      unset SENTINEL_COMPONENT_NAME SENTINEL_POD_FQDN_LIST
      sentinel_failover_wait_ms=""
      sentinel_failover_wait_delay_ms=1000
      rm -f "$flags_calls_file".*
    }
    Before 'setup'
    After 'cleanup_sentinel_env'
    # A fake clock that sleeping moves on: the wait measures its deadline with
    # it. sleep takes seconds with three decimals.
    fake_now_ms=1000000000
    now_ms() { echo "$fake_now_ms"; }
    sleep_when_ut_mode_false() { local ms="${1/./}"; fake_now_ms=$((fake_now_ms + 10#$ms)); }
    # Prints which round this is for the sentinel: each round asks every
    # sentinel once, in the background, so a stub counts its calls in a file
    # of its own.
    round_of() {
      local file="$flags_calls_file.$1" calls
      calls=$(( $(cat "$file" 2>/dev/null || echo 0) + 1 ))
      echo "$calls" > "$file"
      echo "$calls"
    }

    It "does not wait when no sentinel is failing the pod over"
      get_sentinel_primary_flags() { echo "master"; }
      When call wait_while_sentinel_fails_over_current_pod
      The status should be failure
      The stdout should eq ""
    End

    It "does not wait for a sentinel that only sees the pod down"
      get_sentinel_primary_flags() { echo "master,s_down,o_down"; }
      When call wait_while_sentinel_fails_over_current_pod
      The status should be failure
    End

    It "waits while one sentinel is failing the pod over, then returns 0"
      # the second sentinel runs the failover, which ends after two rounds
      get_sentinel_primary_flags() {
        local round; round=$(round_of "$1")
        if [ "$1" = "sentinel-1" ] && [ "$round" -le 2 ]; then echo "master,o_down,failover_in_progress"; else echo "master"; fi
      }
      When call wait_while_sentinel_fails_over_current_pod
      The status should be success
      The stdout should include "sentinel sentinel-1 (master,o_down,failover_in_progress) is failing over this pod"
      The stdout should not include "still failing over"
    End

    It "waits while a sentinel cannot be asked, as it may be running the failover"
      get_sentinel_primary_flags() {
        local round; round=$(round_of "$1")
        if [ "$1" = "sentinel-1" ] && [ "$round" -le 1 ]; then return 1; fi
        echo "master"
      }
      When call wait_while_sentinel_fails_over_current_pod
      The status should be success
      The stdout should include "sentinel sentinel-1 cannot be asked and may be failing over this pod"
    End

    It "exits when the failover is still running after the last attempt"
      get_sentinel_primary_flags() { echo "master,failover_in_progress"; }
      When run wait_while_sentinel_fails_over_current_pod
      The status should be failure
      The stdout should include "(master,failover_in_progress) is still failing over this pod after 6000 ms"
    End

    It "goes on after the last attempt when a sentinel is only unreachable"
      get_sentinel_primary_flags() { [ "$1" = "sentinel-0" ] && echo "master"; }
      When call wait_while_sentinel_fails_over_current_pod
      The status should be success
      The stdout should include "sentinel sentinel-1 still cannot be asked after 6000 ms; asking the others for the primary again."
    End

    It "waits for a failover another sentinel runs even when the first cannot be asked"
      get_sentinel_primary_flags() {
        local round; round=$(round_of "$1")
        [ "$1" = "sentinel-0" ] && return 1
        if [ "$round" -le 1 ]; then echo "master,failover_in_progress"; else echo "master"; fi
      }
      When call wait_while_sentinel_fails_over_current_pod
      # the failover ends; sentinel-0 stays unreachable, which does not stop the start
      The status should be success
      The stdout should include "sentinel sentinel-1 (master,failover_in_progress) is failing over this pod"
      The stdout should include "sentinel sentinel-0 still cannot be asked after 6000 ms"
    End

    It "asks every sentinel at once, so one that never answers does not hold up the others"
      # sentinel-0 answers only once sentinel-1 has been asked while it is still
      # waiting; asked one after the other, it would time out first
      asked_file="$flags_calls_file.asked-sentinel-1"
      get_sentinel_primary_flags() {
        if [ "$1" = "sentinel-1" ]; then
          touch "$asked_file"
          echo "master,failover_in_progress"
          return 0
        fi
        local tries=0
        while [ ! -e "$asked_file" ] && [ "$tries" -lt 50 ]; do sleep 0.05; tries=$((tries + 1)); done
        [ -e "$asked_file" ] || return 1
        echo "concurrent" > "$flags_calls_file.concurrent"
        return 1
      }
      concurrent() {
        local out
        out=$( ( wait_while_sentinel_fails_over_current_pod ) )
        echo "$out" | grep -m1 "is failing over this pod"
        cat "$flags_calls_file.concurrent" 2>/dev/null
      }
      When call concurrent
      The line 1 of stdout should include "sentinel sentinel-1 (master,failover_in_progress) is failing over this pod"
      The line 2 of stdout should eq "concurrent"
    End

    It "keeps a reported failover in mind while that sentinel cannot be asked again"
      # sentinel-1 reports a failover, then stops answering; sentinel-0 never sees one
      get_sentinel_primary_flags() {
        local round; round=$(round_of "$1")
        if [ "$1" = "sentinel-0" ]; then echo "master"; return 0; fi
        [ "$round" -le 1 ] || return 1
        echo "master,failover_in_progress"
      }
      When run wait_while_sentinel_fails_over_current_pod
      The status should be failure
      The stdout should include "Error: sentinel sentinel-1 (master,failover_in_progress) is still failing over this pod after 6000 ms"
    End

    It "forgets a failover once that sentinel says it is over"
      get_sentinel_primary_flags() {
        local round; round=$(round_of "$1")
        if [ "$1" = "sentinel-1" ] && [ "$round" -le 1 ]; then echo "master,failover_in_progress"; else echo "master"; fi
      }
      When call wait_while_sentinel_fails_over_current_pod
      The status should be success
      The stdout should include "sentinel sentinel-1 (master,failover_in_progress) is failing over this pod"
      The stdout should not include "Error"
    End

    It "gives each sentinel query no more than the time left, nor than the query timeout"
      # a 3 s budget polled every 2 s: the first round's queries get the 2 s
      # query timeout, the second's the 1 s left, and none is asked once it is up
      sentinel_failover_wait_ms=3000
      sentinel_failover_wait_delay_ms=2000
      timeouts_file="./sentinel-query-timeouts"
      : > "$timeouts_file"
      get_sentinel_primary_flags() { echo "$1 $2" >> "$timeouts_file"; echo "master,failover_in_progress"; }
      query_timeouts() {
        ( wait_while_sentinel_fails_over_current_pod ) >/dev/null
        sort "$timeouts_file"
        rm -f "$timeouts_file"
      }
      When call query_timeouts
      The line 1 of stdout should eq "sentinel-0 1.000"
      The line 2 of stdout should eq "sentinel-0 2.000"
      The line 3 of stdout should eq "sentinel-1 1.000"
      The line 4 of stdout should eq "sentinel-1 2.000"
      The lines of stdout should eq 4
    End

    It "waits no longer than the down-after-milliseconds sentinel has"
      sentinel_failover_wait_ms=""
      # each query logs when it was made, so the test sees where polling stops
      query_times="./sentinel-query-times"
      : > "$query_times"
      get_sentinel_primary_flags() { echo "$((fake_now_ms - 1000000000))" >> "$query_times"; echo "master,failover_in_progress 2000"; }
      polled() {
        ( wait_while_sentinel_fails_over_current_pod ) >/dev/null
        echo "exit $?"
        sort -n "$query_times" | uniq
        rm -f "$query_times"
      }
      When call polled
      # asked at 0 and 1000 ms; the 2000 ms deadline comes before a third round
      The line 1 of stdout should eq "exit 1"
      The line 2 of stdout should eq "0"
      The line 3 of stdout should eq "1000"
      The lines of stdout should eq 3
    End

    # SENTINEL SET takes larger values; one would wrap the deadline, and the
    # wait would end at once while the failover runs on.
    It "caps a down-after-milliseconds above 2^31-1 instead of not waiting"
      sentinel_failover_wait_ms=""
      get_sentinel_primary_flags() {
        if [ "$(round_of "$1")" -eq 1 ]; then echo "master,failover_in_progress 9223372036854775807"; else echo "master"; fi
      }
      When call wait_while_sentinel_fails_over_current_pod
      # waited a round for the failover to end, rather than exiting at once
      The status should be success
      The stdout should include "is failing over this pod, its primary; waiting for it before starting"
    End

    It "reports the down-after-milliseconds it waited for"
      sentinel_failover_wait_ms=""
      get_sentinel_primary_flags() { echo "master,failover_in_progress 2000"; }
      When run wait_while_sentinel_fails_over_current_pod
      The status should be failure
      The stdout should include "still failing over this pod after 2000 ms, its down-after-milliseconds"
    End

    It "waits the registered 30 s until a sentinel says otherwise"
      sentinel_failover_wait_ms=""
      get_sentinel_primary_flags() { echo "master,failover_in_progress"; }
      When run wait_while_sentinel_fails_over_current_pod
      The status should be failure
      The stdout should include "still failing over this pod after 30000 ms"
    End

    It "takes the registered value from SENTINEL_DOWN_AFTER_MILLISECONDS"
      When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=12000; __SOURCED__=1; source ../scripts/falkordb-start.sh; echo "$default_down_after_ms"'
      The output should eq "12000"
    End

    It "ignores a SENTINEL_DOWN_AFTER_MILLISECONDS that is not a positive integer"
      When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=0; __SOURCED__=1; source ../scripts/falkordb-start.sh; echo "$default_down_after_ms"'
      The output should eq "30000"
    End

    # ten digits: it passes the pattern and only the bound rejects it
    It "ignores a SENTINEL_DOWN_AFTER_MILLISECONDS of 2147483648, just above 2^31-1"
      When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=2147483648; __SOURCED__=1; source ../scripts/falkordb-start.sh; echo "$default_down_after_ms"'
      The output should eq "30000"
    End

    It "accepts a SENTINEL_DOWN_AFTER_MILLISECONDS of 2147483647"
      When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=2147483647; __SOURCED__=1; source ../scripts/falkordb-start.sh; echo "$default_down_after_ms"'
      The output should eq "2147483647"
    End

    It "ignores a SENTINEL_DOWN_AFTER_MILLISECONDS above 2^31-1"
      When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=99999999999999999999; __SOURCED__=1; source ../scripts/falkordb-start.sh; echo "$default_down_after_ms"'
      The output should eq "30000"
    End

    It "does not wait without sentinel"
      unset SENTINEL_COMPONENT_NAME
      get_sentinel_primary_flags() { echo "master,failover_in_progress"; }
      When call wait_while_sentinel_fails_over_current_pod
      The status should be failure
    End
  End

  Describe "build_replicaof_config()"
    setup() {
      echo "" > $redis_real_conf
      resolve_calls=0
    }
    Before 'setup'
    # the first answer names this pod; after the failover it names the other one
    init_or_get_primary_from_redis_sentinel() {
      resolve_calls=$((resolve_calls + 1))
      if [ "$resolve_calls" -eq 1 ]; then primary="this-pod"; else primary="other-pod"; fi
      primary_port=6379
    }
    check_current_pod_is_primary() { [ "$primary" = "this-pod" ]; }

    It "follows the pod sentinel promotes while it was failing this pod over"
      wait_while_sentinel_fails_over_current_pod() { return 0; }
      When call build_replicaof_config
      The contents of file "$redis_real_conf" should include "replicaof other-pod 6379"
    End

    It "asks again even when no sentinel was failing it over, as the failover may have ended since"
      wait_while_sentinel_fails_over_current_pod() { return 1; }
      When call build_replicaof_config
      The contents of file "$redis_real_conf" should include "replicaof other-pod 6379"
    End

    It "starts as primary when sentinel still names it after asking again"
      wait_while_sentinel_fails_over_current_pod() { return 1; }
      init_or_get_primary_from_redis_sentinel() { primary="this-pod"; primary_port=6379; }
      When call build_replicaof_config
      The contents of file "$redis_real_conf" should not include "replicaof"
    End

    It "does not ask again when sentinel names another pod"
      wait_while_sentinel_fails_over_current_pod() { echo "waited"; return 0; }
      init_or_get_primary_from_redis_sentinel() {
        resolve_calls=$((resolve_calls + 1))
        primary="other-pod"
        primary_port=6379
      }
      check_calls() { build_replicaof_config; echo "calls=$resolve_calls"; }
      When call check_calls
      The stdout should eq "calls=1"
      The contents of file "$redis_real_conf" should include "replicaof other-pod 6379"
    End
  End

  Describe "get_peer_replication_role()"
    timeout() { shift; "$@"; }

    It "reports master from info replication"
      redis-cli() { printf '# Replication\r\nrole:master\r\nconnected_slaves:1\r\n'; }
      When call get_peer_replication_role "redis-0.redis-headless.default"
      The output should eq "master"
    End

    It "reports slave from info replication"
      redis-cli() { printf '# Replication\r\nrole:slave\r\nmaster_host:redis-0\r\nmaster_port:6379\r\n'; }
      When call get_peer_replication_role "redis-1.redis-headless.default"
      The output should eq "slave redis-0 6379"
    End

    It "reports unknown for a replica without master_port"
      redis-cli() { printf '# Replication\r\nrole:slave\r\nmaster_host:redis-0\r\n'; }
      When call get_peer_replication_role "redis-1.redis-headless.default"
      The output should eq "unknown"
    End

    It "prints nothing when the pod cannot be reached"
      redis-cli() { echo "Could not connect to Redis" >&2; return 1; }
      When call get_peer_replication_role "redis-0.redis-headless.default"
      The status should be success
      The output should eq ""
    End

    It "reports unknown on an error reply"
      redis-cli() { echo "NOAUTH Authentication required."; }
      When call get_peer_replication_role "redis-0.redis-headless.default"
      The output should eq "unknown"
    End
  End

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

  Describe "build_redis_server_start_cmd()"
    module_dir="./falkordb-module"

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
      The stdout should eq "redis-server /etc/redis/redis.conf"
    End

    It "starts the server the image names"
      redis_server_process_name="valkey-server"
      export FALKORDB_ARGS="THREAD_COUNT 4"
      When call build_redis_server_start_cmd "$module_dir"
      The status should be success
      The stdout should start with "valkey-server /etc/redis/redis.conf --loadmodule $module_dir/falkordb.so"
    End

    It "relaxes the RDB version check for a migration from Redis, on Valkey only"
      redis_server_process_name="valkey-server"
      export FALKORDB_REDIS_MIGRATION=1
      When call build_redis_server_start_cmd "$module_dir"
      The stdout should start with "valkey-server /etc/redis/redis.conf --rdb-version-check relaxed --loadmodule"
    End

    It "ignores FALKORDB_REDIS_MIGRATION on Redis"
      redis_server_process_name="redis-server"
      export FALKORDB_REDIS_MIGRATION=1
      When call build_redis_server_start_cmd "$module_dir"
      The stdout should not include "rdb-version-check"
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
