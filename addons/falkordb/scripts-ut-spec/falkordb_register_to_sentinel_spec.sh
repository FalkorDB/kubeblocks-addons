# shellcheck shell=bash
# shellcheck disable=SC2034

# validate_shell_type_and_version defined in shellspec/spec_helper.sh used to validate the expected shell type and version this script needs to run.
if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "redis_register_to_sentinel_spec.sh skip all cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

# The scripts read these at Include time; the examples expect the defaults, so a
# value set in the runner's environment must not reach them.
unset SENTINEL_QUORUM SENTINEL_DOWN_AFTER_MILLISECONDS SENTINEL_FAILOVER_TIMEOUT SENTINEL_PARALLEL_SYNCS

# The unit test needs to rely on the common library functions defined in kblib.
# Therefore, we first dynamically generate the required common library files from the kblib library chart.
common_library_file="./common.sh"
generate_common_library $common_library_file

Describe 'register_to_sentinel.sh'

  # load the scripts to be tested and dependencies
  Include ../scripts/falkordb-register-to-sentinel.sh
  Include $common_library_file

  init() {
    # set ut_mode to true to hack control flow in the script
    ut_mode="true"
  }
  BeforeAll "init"

  cleanup() {
    rm -f $common_library_file;
  }
  AfterAll 'cleanup'

  Describe "parse_redis_primary_announce_addr()"
    It "parses redis advertised service correctly when matching svc is found"
      export REDIS_ADVERTISED_PORT="redis-redis-redis-advertised-0:31000,redis-redis-redis-advertised-1:32000"
      export CURRENT_POD_HOST_IP="10.0.0.1"
      When call parse_redis_primary_announce_addr "redis-redis-0"
      The variable redis_announce_port_value should eq "31000"
      The variable redis_announce_host_value should eq "10.0.0.1"
      The stdout should include "Found matching svcName and port for podName 'redis-redis-0'"
    End

    It "exits with error when no matching svc is found"
      export REDIS_ADVERTISED_PORT="redis-redis-redis-advertised-0:31000,redis-redis-redis-advertised-1:32000"
      export CURRENT_POD_HOST_IP="10.0.0.2"
      When run parse_redis_primary_announce_addr "redis-redis-2"
      The status should be failure
      The stderr should include "Error: No matching svcName and port found for podName 'redis-redis-2'"
    End

    It "ignores parsing when REDIS_ADVERTISED_PORT env is not set"
      unset REDIS_ADVERTISED_PORT
      When call parse_redis_primary_announce_addr "redis-redis-0"
      The status should be success
      The stdout should include "Environment variable REDIS_ADVERTISED_PORT not found. Ignoring."
    End
  End

  Describe 'register_to_sentinel_if_needed()'
    It 'should execute register_to_sentinel_wrapper if SENTINEL_COMPONENT_NAME exists'
      register_to_sentinel_wrapper() {
        echo "mocked register_to_sentinel_wrapper"
      }
      SENTINEL_COMPONENT_NAME=redis-sentinel
      When call register_to_sentinel_if_needed
      The output should include 'redis sentinel component found, register to redis sentinel.'
      The status should be success
    End

    It 'should exit 0 if SENTINEL_COMPONENT_NAME does not exist'
      unset SENTINEL_COMPONENT_NAME
      When call register_to_sentinel_if_needed
      The output should include 'redis sentinel component not found, skip register to sentinel.'
      The status should be success
    End

    It 'skips, and succeeds, for a deployment that follows a primary outside it'
      register_to_sentinel_wrapper() {
        echo "mocked register_to_sentinel_wrapper"
      }
      SENTINEL_COMPONENT_NAME=redis-sentinel
      REPLICATION_MODE=follower
      When call register_to_sentinel_if_needed
      The status should be success
      The stdout should not include 'mocked register_to_sentinel_wrapper'
      The stdout should include 'REPLICATION_MODE is follower'
    End
  End

  Describe 'register_to_sentinel_wrapper()'
    register_to_sentinel() {
      # shellcheck disable=SC2145
      echo "mocked register_to_sentinel $@"
    }

    It 'registers with headless service when REDIS_ADVERTISED_PORT is not set'
      SENTINEL_POD_FQDN_LIST="redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local,redis-redis-sentinel-1.redis-redis-sentinel-headless.default.svc.cluster.local"
      REDIS_POD_NAME_LIST='redis-redis-0,redis-redis-1'
      REDIS_POD_FQDN_LIST="redis-redis-0.redis-redis.default.svc.cluster.local,redis-redis-1.redis-redis.default.svc.cluster.local"
      REDIS_COMPONENT_NAME='redis-redis'

      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "register to sentinel:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local with pod host: redis_primary_host=redis-redis-0.redis-redis.default.svc.cluster.local, redis_default_service_port=6379"
      The stdout should include "register to sentinel:redis-redis-sentinel-1.redis-redis-sentinel-headless.default.svc.cluster.local with pod host: redis_primary_host=redis-redis-0.redis-redis.default.svc.cluster.local, redis_default_service_port=6379"
    End

    It 'registers with advertised service when REDIS_ADVERTISED_PORT is set'
      SENTINEL_POD_FQDN_LIST="redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local,redis-redis-sentinel-1.redis-redis-sentinel-headless.default.svc.cluster.local"
      REDIS_POD_NAME_LIST='redis-redis-0,redis-redis-1'
      REDIS_ADVERTISED_PORT="redis-redis-redis-advertised-0:31001,redis-redis-redis-advertised-1:32002"
      CURRENT_POD_HOST_IP='10.0.0.1'
      REDIS_COMPONENT_NAME='redis-redis'

      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "register to sentinel:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local with announce addr: redis_primary_host=10.0.0.1, redis_announce_port_value=31001"
      The stdout should include "register to sentinel:redis-redis-sentinel-1.redis-redis-sentinel-headless.default.svc.cluster.local with announce addr: redis_primary_host=10.0.0.1, redis_announce_port_value=31001"
    End

    It 'fails if required env vars SENTINEL_POD_FQDN_LIST are not set'
      REDIS_COMPONENT_NAME='redis-redis'
      REDIS_POD_NAME_LIST='redis-redis-0,redis-redis-1'
      unset SENTINEL_POD_FQDN_LIST
      When call register_to_sentinel_wrapper
      The status should be failure
      The stderr should include "Required environment variable SENTINEL_POD_FQDN_LIST is not set"
    End

    It 'fails if required env vars REDIS_COMPONENT_NAME and REDIS_POD_NAME_LIST are not set'
      unset REDIS_COMPONENT_NAME REDIS_POD_NAME_LIST
      When call register_to_sentinel_wrapper
      The stderr should include "Required environment variable REDIS_COMPONENT_NAME and REDIS_POD_NAME_LIST is not set"
      The status should be failure
    End
  End

  Describe 'register_to_sentinel_wrapper() for a rebuilt sentinel'
    register_to_sentinel() {
      # shellcheck disable=SC2145
      echo "mocked register_to_sentinel $@"
    }

    # no sentinel reports settings unless a test says otherwise
    query_sentinel_master_settings() { :; }

    # sent-0 was failed over away from the min-lex pod: its peers monitor fdb-falkordb-1.
    query_sentinel_master_addr() {
      case "$1" in
        fdb-falkordb-sent-0.*) echo "fdb-falkordb-1.fdb-falkordb-headless.test.svc 6379" ;;
        *) echo "" ;;
      esac
    }

    rebuild_setup() {
      SENTINEL_POD_FQDN_LIST="fdb-falkordb-sent-0.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-1.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-2.fdb-falkordb-sent-headless.test.svc"
      REDIS_POD_NAME_LIST='fdb-falkordb-0,fdb-falkordb-1'
      REDIS_POD_FQDN_LIST="fdb-falkordb-0.fdb-falkordb-headless.test.svc,fdb-falkordb-1.fdb-falkordb-headless.test.svc"
      REDIS_COMPONENT_NAME='fdb-falkordb'
      REBUILD_SENTINEL_POD_NAME='fdb-falkordb-sent-2'
      unset REDIS_ADVERTISED_PORT REDIS_LB_ADVERTISED_PORT REDIS_HOST_NETWORK_PORT CUSTOM_SENTINEL_MASTER_NAME CURRENT_POD_NAME
    }
    Before 'rebuild_setup'
    After 'unset REBUILD_SENTINEL_POD_NAME CUSTOM_SENTINEL_MASTER_NAME CURRENT_POD_NAME KEEP_ESTABLISHED_SENTINEL_SETTINGS'

    It 'registers only the rebuilt sentinel, with the master its peers monitor'
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "mocked register_to_sentinel fdb-falkordb-sent-2.fdb-falkordb-sent-headless.test.svc fdb-falkordb fdb-falkordb-1.fdb-falkordb-headless.test.svc 6379"
      The stdout should not include "register_to_sentinel fdb-falkordb-sent-0"
      The stdout should not include "register_to_sentinel fdb-falkordb-sent-1"
    End

    It 'does not match a sentinel whose name only starts with the rebuilt one'
      SENTINEL_POD_FQDN_LIST="fdb-falkordb-sent-0.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-10.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-1.fdb-falkordb-sent-headless.test.svc"
      REBUILD_SENTINEL_POD_NAME='fdb-falkordb-sent-1'
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "mocked register_to_sentinel fdb-falkordb-sent-1.fdb-falkordb-sent-headless.test.svc"
      The stdout should not include "register_to_sentinel fdb-falkordb-sent-10"
    End

    It 'asks the peers under the custom master name'
      CUSTOM_SENTINEL_MASTER_NAME='mymaster'
      query_sentinel_master_addr() {
        if [ "$2" = "mymaster" ]; then echo "10.0.0.9 6380"; fi
      }
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "mocked register_to_sentinel fdb-falkordb-sent-2.fdb-falkordb-sent-headless.test.svc mymaster 10.0.0.9 6380"
    End

    It 'never asks the rebuilt sentinel itself for the master'
      query_sentinel_master_addr() {
        case "$1" in
          fdb-falkordb-sent-2.*) echo "stale-host 6379" ;;
          fdb-falkordb-sent-1.*) echo "fdb-falkordb-1.fdb-falkordb-headless.test.svc 6379" ;;
        esac
      }
      # the rebuilt sentinel comes first, so asking it would be noticed.
      SENTINEL_POD_FQDN_LIST="fdb-falkordb-sent-2.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-0.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-1.fdb-falkordb-sent-headless.test.svc"
      REBUILD_SENTINEL_POD_NAME='fdb-falkordb-sent-2'
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "redis_primary_host=fdb-falkordb-1.fdb-falkordb-headless.test.svc"
      The stdout should not include "stale-host"
    End

    It 'falls back to the primary the ops runs on when no peer monitors the master'
      query_sentinel_master_addr() { echo ""; }
      CURRENT_POD_NAME='fdb-falkordb-1'
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "no other sentinel monitors fdb-falkordb, registering the rebuilt sentinel with the primary fdb-falkordb-1"
      The stdout should include "register to sentinel:fdb-falkordb-sent-2.fdb-falkordb-sent-headless.test.svc with pod host: redis_primary_host=fdb-falkordb-1.fdb-falkordb-headless.test.svc"
      The stdout should not include "register_to_sentinel fdb-falkordb-sent-0"
    End

    It 'announces the address of the primary the ops runs on in the fallback'
      query_sentinel_master_addr() { echo ""; }
      CURRENT_POD_NAME='fdb-falkordb-1'
      REDIS_ADVERTISED_PORT="fdb-falkordb-falkordb-advertised-0:31000,fdb-falkordb-falkordb-advertised-1:32000"
      CURRENT_POD_HOST_IP='10.0.0.7'
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "with announce addr: redis_primary_host=10.0.0.7, redis_announce_port_value=32000"
    End

    It 'falls back to the lexicographically smallest pod without CURRENT_POD_NAME'
      query_sentinel_master_addr() { echo ""; }
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "registering the rebuilt sentinel with the primary fdb-falkordb-0"
      The stdout should include "redis_primary_host=fdb-falkordb-0.fdb-falkordb-headless.test.svc"
    End

    It 'uses the master a peer reports even when another peer cannot be asked'
      query_sentinel_master_addr() {
        case "$1" in
          fdb-falkordb-sent-0.*) echo "sentinel $1 cannot be reached: Connection refused" >&2; return 1 ;;
          fdb-falkordb-sent-1.*) echo "fdb-falkordb-1.fdb-falkordb-headless.test.svc 6379" ;;
        esac
      }
      When call register_to_sentinel_wrapper
      The status should be success
      The stdout should include "mocked register_to_sentinel fdb-falkordb-sent-2.fdb-falkordb-sent-headless.test.svc fdb-falkordb fdb-falkordb-1.fdb-falkordb-headless.test.svc 6379"
      The stderr should include "cannot be reached"
    End

    It 'does not guess the master when a peer cannot be asked and none reports it'
      query_sentinel_master_addr() {
        case "$1" in
          fdb-falkordb-sent-0.*) echo "sentinel $1 answered with an error: NOAUTH Authentication required." >&2; return 1 ;;
          *) echo "" ;;
        esac
      }
      CURRENT_POD_NAME='fdb-falkordb-1'
      When call register_to_sentinel_wrapper
      The status should be failure
      The stderr should include "NOAUTH Authentication required."
      The stderr should include "some could not be asked, not registering fdb-falkordb-sent-2"
      The stdout should not include "mocked register_to_sentinel"
    End

    # The ops sets KEEP_ESTABLISHED_SENTINEL_SETTINGS: a database created with
    # 5000 keeps it when one of its sentinels is rebuilt.
    It 'registers the rebuilt sentinel with the settings its peers have'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      SENTINEL_DOWN_AFTER_MILLISECONDS=30000
      query_sentinel_master_settings() {
        case "$1" in
          fdb-falkordb-sent-0.*) printf '%s\n' "quorum 2" "down-after-milliseconds 5000" "failover-timeout 60000" "parallel-syncs 1" ;;
        esac
      }
      registered_down_after() { register_to_sentinel_wrapper && resolve_sentinel_setting down-after-milliseconds; }
      When call registered_down_after
      The status should be success
      The stdout should include "keeping the settings 1 sentinel(s) have for fdb-falkordb"
      The stdout should end with "5000"
    End

    It 'never takes the settings from the rebuilt sentinel itself'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      query_sentinel_master_settings() {
        case "$1" in
          fdb-falkordb-sent-2.*) echo "down-after-milliseconds 1234" ;;
          fdb-falkordb-sent-1.*) echo "down-after-milliseconds 5000" ;;
        esac
      }
      SENTINEL_POD_FQDN_LIST="fdb-falkordb-sent-2.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-0.fdb-falkordb-sent-headless.test.svc,fdb-falkordb-sent-1.fdb-falkordb-sent-headless.test.svc"
      registered_down_after() { register_to_sentinel_wrapper >/dev/null && resolve_sentinel_setting down-after-milliseconds; }
      When call registered_down_after
      The status should be success
      The output should eq "5000"
    End

    It 'fails when the rebuilt sentinel is not in SENTINEL_POD_FQDN_LIST'
      REBUILD_SENTINEL_POD_NAME='fdb-falkordb-sent-9'
      When call register_to_sentinel_wrapper
      The status should be failure
      The stderr should include "sentinel pod fdb-falkordb-sent-9 is not in SENTINEL_POD_FQDN_LIST"
      The stdout should not include "mocked register_to_sentinel"
    End
  End

  Describe 'query_sentinel_master_addr()'
    After 'unset SENTINEL_PASSWORD; rm -f ./redis-cli-args.log'

    It 'prints the host and port the sentinel reports'
      redis-cli() { printf '10.0.0.9\n6379\n'; }
      When call query_sentinel_master_addr "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be success
      The output should eq "10.0.0.9 6379"
    End

    It 'passes the sentinel password'
      SENTINEL_PASSWORD="s3cret"
      redis-cli() { echo "$*" > ./redis-cli-args.log; printf '10.0.0.9\n6379\n'; }
      When call query_sentinel_master_addr "fdb-falkordb-sent-0" "fdb-falkordb"
      The output should eq "10.0.0.9 6379"
      The contents of file "./redis-cli-args.log" should include "-a s3cret"
      The contents of file "./redis-cli-args.log" should include "SENTINEL get-master-addr-by-name fdb-falkordb"
    End

    It 'prints nothing when the sentinel does not monitor the master'
      redis-cli() { echo ""; }
      When call query_sentinel_master_addr "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be success
      The output should eq ""
    End

    # redis-cli exits 0 for an error reply, it has to be told apart by its text.
    It 'fails for an error reply'
      redis-cli() { echo "NOAUTH Authentication required."; }
      When call query_sentinel_master_addr "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be failure
      The output should eq ""
      The stderr should include "sentinel fdb-falkordb-sent-0 answered with an error: NOAUTH Authentication required."
    End

    It 'fails for a wrong password'
      SENTINEL_PASSWORD="wrong"
      redis-cli() { printf 'AUTH failed: WRONGPASS invalid username-password pair or user is disabled.\nNOAUTH Authentication required.\n'; }
      When call query_sentinel_master_addr "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be failure
      The output should eq ""
      The stderr should include "WRONGPASS"
    End

    It 'fails when the sentinel cannot be reached'
      redis-cli() { echo "Could not connect to Redis at fdb-falkordb-sent-0:26379: Connection refused" >&2; return 1; }
      When call query_sentinel_master_addr "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be failure
      The output should eq ""
      The stderr should include "sentinel fdb-falkordb-sent-0 cannot be reached: Could not connect"
    End
  End

  Describe 'query_sentinel_master_settings()'
    After 'unset SENTINEL_PASSWORD; rm -f ./redis-cli-args.log'

    It 'prints the settings from the SENTINEL master reply'
      SENTINEL_PASSWORD="s3cret"
      redis-cli() {
        echo "$*" > ./redis-cli-args.log
        printf '%s\r\n' name fdb-falkordb flags master down-after-milliseconds 5000 num-slaves 1 quorum 2 failover-timeout 60000 parallel-syncs 1
      }
      When call query_sentinel_master_settings "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be success
      The line 1 of output should eq "quorum 2"
      The line 2 of output should eq "down-after-milliseconds 5000"
      The line 3 of output should eq "failover-timeout 60000"
      The line 4 of output should eq "parallel-syncs 1"
      The contents of file "./redis-cli-args.log" should include "-a s3cret"
      The contents of file "./redis-cli-args.log" should include "SENTINEL master fdb-falkordb"
    End

    It 'prints nothing when the sentinel does not monitor the master'
      redis-cli() { echo "ERR No such master with that name"; }
      When call query_sentinel_master_settings "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be success
      The output should eq ""
    End

    It 'fails when the sentinel cannot be reached'
      redis-cli() { echo "Could not connect" >&2; return 1; }
      When call query_sentinel_master_settings "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be failure
      The output should eq ""
      The stderr should include "sentinel fdb-falkordb-sent-0 cannot be reached: Could not connect"
    End

    # redis-cli exits 0 for an error reply, it has to be told apart by its text.
    It 'fails for an error reply'
      redis-cli() { echo "NOAUTH Authentication required."; }
      When call query_sentinel_master_settings "fdb-falkordb-sent-0" "fdb-falkordb"
      The status should be failure
      The output should eq ""
      The stderr should include "answered with an error: NOAUTH Authentication required."
    End

    # The password is an argument: a caller with tracing off must keep it off.
    It 'leaves tracing off when the caller turned it off'
      redis-cli() { printf '%s\n' down-after-milliseconds 5000; }
      traced_after() { set +x; query_sentinel_master_settings "fdb-falkordb-sent-0" "fdb-falkordb" >/dev/null; case $- in *x*) echo on ;; *) echo off ;; esac; }
      When call traced_after
      The output should eq "off"
    End
  End

  Describe 'load_established_sentinel_settings()'
    load_setup() {
      sentinel_pod_fqdn_list=(sent-0.h sent-1.h sent-2.h)
      master_name=fdb-falkordb
      unset REBUILD_SENTINEL_POD_NAME
    }
    Before 'load_setup'
    After 'unset KEEP_ESTABLISHED_SENTINEL_SETTINGS SENTINEL_DOWN_AFTER_MILLISECONDS'

    # postProvision registers a new database: the configured settings apply.
    It 'asks no sentinel unless the ops runs it'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=false
      SENTINEL_DOWN_AFTER_MILLISECONDS=12000
      query_sentinel_master_settings() { echo "asked $1"; echo "down-after-milliseconds 5000"; }
      loaded() { load_established_sentinel_settings; resolve_sentinel_setting down-after-milliseconds; }
      When call loaded
      The output should eq "12000"
    End

    It 'keeps the settings of the only sentinel that reports them'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      SENTINEL_DOWN_AFTER_MILLISECONDS=12000
      query_sentinel_master_settings() {
        case "$1" in
          sent-1.h) printf '%s\n' "quorum 3" "down-after-milliseconds 5000" ;;
        esac
      }
      loaded() { load_established_sentinel_settings >/dev/null; resolve_sentinel_setting down-after-milliseconds; resolve_sentinel_setting quorum; resolve_sentinel_setting failover-timeout; }
      When call loaded
      The line 1 of output should eq "5000"
      The line 2 of output should eq "3"
      # a setting the sentinel did not report comes from the env or the default
      The line 3 of output should eq "60000"
    End

    # A run cut short after SENTINEL monitor left sent-0 with Redis's defaults;
    # the retry must keep what the other sentinels have.
    It 'keeps the settings most sentinels have, not the first one'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      query_sentinel_master_settings() {
        case "$1" in
          sent-0.h) printf '%s\n' "quorum 2" "down-after-milliseconds 30000" "failover-timeout 180000" "parallel-syncs 1" ;;
          *) printf '%s\n' "quorum 2" "down-after-milliseconds 5000" "failover-timeout 60000" "parallel-syncs 1" ;;
        esac
      }
      loaded() { load_established_sentinel_settings; resolve_sentinel_setting down-after-milliseconds; resolve_sentinel_setting failover-timeout; }
      When call loaded
      The line 1 of output should eq "keeping the settings 2 sentinel(s) have for fdb-falkordb: quorum=2,down-after-milliseconds=5000,failover-timeout=60000,parallel-syncs=1"
      The line 2 of output should eq "5000"
      The line 3 of output should eq "60000"
    End

    # the most reported settings are not enough: 2 of 4 is no majority
    It 'fails when the most reported settings are not held by more than half'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      sentinel_pod_fqdn_list=(sent-0.h sent-1.h sent-2.h sent-3.h)
      query_sentinel_master_settings() {
        case "$1" in
          sent-0.h|sent-1.h) echo "down-after-milliseconds 5000" ;;
          sent-2.h) echo "down-after-milliseconds 30000" ;;
          sent-3.h) echo "down-after-milliseconds 7000" ;;
        esac
      }
      When call load_established_sentinel_settings
      The status should be failure
      The stderr should include "the sentinels disagree on the settings for fdb-falkordb, with no majority"
    End

    It 'fails when the sentinels disagree with no majority'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      query_sentinel_master_settings() {
        case "$1" in
          sent-0.h) echo "down-after-milliseconds 30000" ;;
          sent-1.h) echo "down-after-milliseconds 5000" ;;
          sent-2.h) echo "sentinel $1 cannot be reached" >&2; return 1 ;;
        esac
      }
      When call load_established_sentinel_settings
      The status should be failure
      The stderr should include "the sentinels disagree on the settings for fdb-falkordb, with no majority"
      The stderr should include "down-after-milliseconds=5000 (1)"
      The stderr should include "down-after-milliseconds=30000 (1)"
    End

    It 'uses the configured settings when every sentinel answers that it monitors nothing'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      query_sentinel_master_settings() { :; }
      When call load_established_sentinel_settings
      The status should be success
      The output should include "no established sentinel reported settings for fdb-falkordb"
    End

    # A sentinel that cannot be asked may have them: the configured settings
    # must not overwrite the ones the database runs with.
    It 'fails when none reports settings and some cannot be asked'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      query_sentinel_master_settings() {
        case "$1" in
          sent-0.h) echo "sentinel $1 cannot be reached" >&2; return 1 ;;
        esac
      }
      When call load_established_sentinel_settings
      The status should be failure
      The stderr should include "no reachable sentinel reported settings for fdb-falkordb and 1 could not be asked"
    End

    It 'keeps the settings a sentinel reports even when another cannot be asked'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      query_sentinel_master_settings() {
        case "$1" in
          sent-0.h) echo "sentinel $1 cannot be reached" >&2; return 1 ;;
          sent-1.h) echo "down-after-milliseconds 5000" ;;
        esac
      }
      loaded() { load_established_sentinel_settings >/dev/null 2>&1 && resolve_sentinel_setting down-after-milliseconds; }
      When call loaded
      The status should be success
      The output should eq "5000"
    End

    # an invalid env fails even where a peer's value would take its place
    It 'fails for an invalid env before it asks any sentinel'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      SENTINEL_POD_FQDN_LIST="sent-0.h,sent-1.h"
      REDIS_POD_NAME_LIST='fdb-falkordb-0'
      REDIS_POD_FQDN_LIST="fdb-falkordb-0.fdb-falkordb-headless.test.svc"
      REDIS_COMPONENT_NAME='fdb-falkordb'
      SENTINEL_DOWN_AFTER_MILLISECONDS=soon
      query_sentinel_master_settings() { echo "asked $1"; echo "down-after-milliseconds 5000"; }
      register_to_sentinel_for_redis() { echo "registered $1"; }
      When call register_to_sentinel_wrapper
      The status should be failure
      The stdout should not include "keeping the settings"
      The stdout should not include "registered"
      The stderr should include "SENTINEL_DOWN_AFTER_MILLISECONDS='soon'"
    End

    It 'fails when the sentinels cannot be asked'
      KEEP_ESTABLISHED_SENTINEL_SETTINGS=true
      SENTINEL_POD_FQDN_LIST="sent-0.h,sent-1.h"
      REDIS_POD_NAME_LIST='fdb-falkordb-0'
      REDIS_POD_FQDN_LIST="fdb-falkordb-0.fdb-falkordb-headless.test.svc"
      REDIS_COMPONENT_NAME='fdb-falkordb'
      query_sentinel_master_settings() { echo "sentinel $1 cannot be reached" >&2; return 1; }
      register_to_sentinel_for_redis() { echo "registered $1"; }
      When call register_to_sentinel_wrapper
      The status should be failure
      The stdout should not include "registered"
      The stderr should include "could not be asked"
    End
  End

  Describe 'resolve_sentinel_setting()'
    After 'unset SENTINEL_QUORUM SENTINEL_DOWN_AFTER_MILLISECONDS SENTINEL_FAILOVER_TIMEOUT SENTINEL_PARALLEL_SYNCS'

    Parameters
      quorum 2 SENTINEL_QUORUM 3
      down-after-milliseconds 30000 SENTINEL_DOWN_AFTER_MILLISECONDS 12000
      failover-timeout 60000 SENTINEL_FAILOVER_TIMEOUT 90000
      parallel-syncs 1 SENTINEL_PARALLEL_SYNCS 2
    End

    It "defaults $1 to $2"
      When call resolve_sentinel_setting "$1"
      The output should eq "$2"
    End

    It "takes $1 from $3"
      export "$3=$4"
      When call resolve_sentinel_setting "$1"
      The output should eq "$4"
    End
  End

  Describe 'resolve_sentinel_setting() with an invalid env value'
    After 'unset SENTINEL_DOWN_AFTER_MILLISECONDS'

    Parameters
      "abc"
      "0"
      "-5"
      "2.5"
      "030000"
      "2147483648"
      "99999999999999999999"
    End

    It "fails for SENTINEL_DOWN_AFTER_MILLISECONDS=$1"
      SENTINEL_DOWN_AFTER_MILLISECONDS="$1"
      When call resolve_sentinel_setting down-after-milliseconds
      The status should be failure
      The output should eq ""
      The stderr should include "SENTINEL_DOWN_AFTER_MILLISECONDS='$1' is not a positive integer of at most 2147483647"
    End
  End

  Describe 'resolve_sentinel_setting() limits'
    After 'unset SENTINEL_DOWN_AFTER_MILLISECONDS'

    It 'accepts the largest value, 2147483647'
      SENTINEL_DOWN_AFTER_MILLISECONDS=2147483647
      When call resolve_sentinel_setting down-after-milliseconds
      The output should eq "2147483647"
    End

    It 'fails for an unknown setting'
      When call resolve_sentinel_setting auth-pass
      The status should be failure
      The stderr should include "unknown sentinel setting auth-pass"
    End
  End

  Describe 'register_to_sentinel_wrapper() with an invalid setting'
    After 'unset SENTINEL_FAILOVER_TIMEOUT'

    # a bad value must not leave the sentinels half configured
    It 'registers no sentinel'
      SENTINEL_POD_FQDN_LIST="sent-0.h,sent-1.h"
      REDIS_POD_NAME_LIST='fdb-falkordb-0'
      REDIS_POD_FQDN_LIST="fdb-falkordb-0.fdb-falkordb-headless.test.svc"
      REDIS_COMPONENT_NAME='fdb-falkordb'
      SENTINEL_FAILOVER_TIMEOUT=soon
      register_to_sentinel_for_redis() { echo "registered $1"; }
      When call register_to_sentinel_wrapper
      The status should be failure
      The stdout should not include "registered"
      The stderr should include "SENTINEL_FAILOVER_TIMEOUT='soon'"
      The stderr should include "invalid sentinel settings, not registering fdb-falkordb"
    End
  End

  # The ops pod has no /data, so fixed pod IP mode has to come from the env.
  Describe 'fixed pod ip mode detection'
    It 'honours FIXED_POD_IP_ENABLED without /data/.fixed_pod_ip_enabled'
      When run bash -c 'FIXED_POD_IP_ENABLED=true; __SOURCED__=1; source ../scripts/falkordb-register-to-sentinel.sh; echo "FIXED_POD_IP_ENABLED=$FIXED_POD_IP_ENABLED"'
      The status should be success
      The output should eq "FIXED_POD_IP_ENABLED=true"
    End

    It 'stays off when neither the file nor the env says otherwise'
      When run bash -c 'unset FIXED_POD_IP_ENABLED; __SOURCED__=1; source ../scripts/falkordb-register-to-sentinel.sh; echo "FIXED_POD_IP_ENABLED=$FIXED_POD_IP_ENABLED"'
      The status should be success
      The output should eq "FIXED_POD_IP_ENABLED=false"
    End
  End

  Describe 'construct_sentinel_sub_command()'
    It 'constructs the sentinel monitor sub command correctly'
      When call construct_sentinel_sub_command "monitor" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be success
      The output should eq "SENTINEL monitor redis-redis redis-redis-0.redis-redis.default.svc.cluster.local 6379 2"
    End

    It 'constructs the monitor sub command with SENTINEL_QUORUM'
      SENTINEL_QUORUM=3
      When call construct_sentinel_sub_command "monitor" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be success
      The output should eq "SENTINEL monitor redis-redis redis-redis-0.redis-redis.default.svc.cluster.local 6379 3"
    End

    It 'constructs no sub command for an invalid setting'
      SENTINEL_PARALLEL_SYNCS=all
      When call construct_sentinel_sub_command "parallel-syncs" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be failure
      The output should eq ""
      The stderr should include "SENTINEL_PARALLEL_SYNCS='all'"
    End

    It 'constructs the sentinel down-after-milliseconds sub command correctly'
      When call construct_sentinel_sub_command "down-after-milliseconds" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be success
      The output should eq "SENTINEL set redis-redis down-after-milliseconds 30000"
    End

    It 'constructs the sentinel failover-timeout sub command correctly'
      When call construct_sentinel_sub_command "failover-timeout" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be success
      The output should eq "SENTINEL set redis-redis failover-timeout 60000"
    End

    It 'constructs the sentinel parallel-syncs sub command correctly'
      When call construct_sentinel_sub_command "parallel-syncs" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be success
      The output should eq "SENTINEL set redis-redis parallel-syncs 1"
    End

    It 'constructs the sentinel auth-user sub command correctly'
      REDIS_SENTINEL_USER="default"
      When call construct_sentinel_sub_command "auth-user" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be success
      The output should eq "SENTINEL set redis-redis auth-user $REDIS_SENTINEL_USER"
    End

    It 'constructs the sentinel auth-pass sub command correctly'
      REDIS_SENTINEL_PASSWORD="sentinel_password"
      When call construct_sentinel_sub_command "auth-pass" "redis-redis" "redis-redis-0.redis-redis.default.svc.cluster.local" "6379"
      The status should be success
      The output should eq "SENTINEL set redis-redis auth-pass $REDIS_SENTINEL_PASSWORD"
    End
  End

  Describe 'register_to_sentinel()'
    It 'registers the redis primary to sentinel'
      sentinel_host="redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local"
      sentinel_port="26379"
      master_name="redis-redis"
      redis_primary_host="redis-redis-0.redis-redis.default.svc.cluster.local"
      redis_primary_port="6379"
      REDIS_SENTINEL_PASSWORD="sentinel_password"

      check_connectivity() {
        echo "Checking connectivity to $1 on port $2 with password $REDIS_SENTINEL_PASSWORD using redis-cli..."
        return 0
      }

      execute_sentinel_sub_command() {
        echo "host:$1, port:$2 Command:$3 executed successfully."
        return 0
      }

      get_master_addr_by_name(){
        output=""
        echo "$output"
        return 0
      }

      When call register_to_sentinel $sentinel_host $master_name $redis_primary_host $redis_primary_port
      The status should be success
      The output should include "host:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local, port:26379 Command:SENTINEL monitor redis-redis redis-redis-0.redis-redis.default.svc.cluster.local 6379 2"
      The output should include "host:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local, port:26379 Command:SENTINEL set redis-redis down-after-milliseconds 30000 executed successfully."
      The output should include "host:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local, port:26379 Command:SENTINEL set redis-redis failover-timeout 60000"
      The output should include "host:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local, port:26379 Command:SENTINEL set redis-redis parallel-syncs 1"
      The output should include "host:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local, port:26379 Command:SENTINEL set redis-redis auth-user"
      The output should include "host:redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local, port:26379 Command:SENTINEL set redis-redis auth-pass sentinel_password"
      The output should include "redis sentinel register to redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local succeeded!"
    End

    # what FalkorDB Enterprise sets in the Cluster's componentSpecs[].env
    It 'registers the settings the Cluster sets'
      export SENTINEL_QUORUM=3 SENTINEL_DOWN_AFTER_MILLISECONDS=20000 SENTINEL_FAILOVER_TIMEOUT=90000 SENTINEL_PARALLEL_SYNCS=2
      check_connectivity() { return 0; }
      execute_sentinel_sub_command() { echo "Command:$3"; return 0; }
      get_master_addr_by_name() { echo ""; }
      When call register_to_sentinel "sent-0" "fdb-falkordb" "fdb-falkordb-0.h" "6379"
      The status should be success
      The output should include "Command:SENTINEL monitor fdb-falkordb fdb-falkordb-0.h 6379 3"
      The output should include "Command:SENTINEL set fdb-falkordb down-after-milliseconds 20000"
      The output should include "Command:SENTINEL set fdb-falkordb failover-timeout 90000"
      The output should include "Command:SENTINEL set fdb-falkordb parallel-syncs 2"
    End

    # SENTINEL monitor is skipped for a master the sentinel already monitors
    It 'sets the quorum of a master the sentinel already monitors'
      export SENTINEL_QUORUM=3
      check_connectivity() { return 0; }
      execute_sentinel_sub_command() { echo "Command:$3"; return 0; }
      get_master_addr_by_name() { printf 'fdb-falkordb-0.h\n6379\n'; }
      When call register_to_sentinel "sent-0" "fdb-falkordb" "fdb-falkordb-0.h" "6379"
      The status should be success
      The output should not include "Command:SENTINEL monitor"
      The output should include "Command:SENTINEL set fdb-falkordb quorum 3"
    End

#    It 'fails when connectivity to sentinel host fails'
#      sentinel_host="redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local"
#      sentinel_port="26379"
#      master_name="redis-redis"
#      redis_primary_host="redis-redis-0.redis-redis.default.svc.cluster.local"
#      redis_primary_port="6379"
#
#      check_connectivity() {
#        echo "Checking connectivity to $1 on port $2 with password $REDIS_SENTINEL_PASSWORD using redis-cli..."
#        return 1
#      }
#
#      When call register_to_sentinel
#      The status should be failure
#      The output should include "Error: redis-redis-sentinel-0.redis-redis-sentinel-headless.default.svc.cluster.local is not reachable on port 26379."
#    End
  End
End