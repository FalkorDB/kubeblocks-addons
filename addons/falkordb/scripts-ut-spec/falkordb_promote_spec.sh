# shellcheck shell=bash
# shellcheck disable=SC2034

if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "falkordb_promote_spec.sh skip all cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "falkordb-promote.sh"
  Include ../scripts/falkordb-register-to-sentinel.sh
  Include ../scripts/falkordb-promote.sh
  Include $common_library_file

  init() { ut_mode="true"; }
  BeforeAll "init"
  cleanup_library() { rm -f $common_library_file; }
  AfterAll "cleanup_library"

  P0="graph-falkordb-0.graph-falkordb-headless.ns.svc"
  P1="graph-falkordb-1.graph-falkordb-headless.ns.svc"
  P2="graph-falkordb-2.graph-falkordb-headless.ns.svc"

  # Each pod's state lives in $STATE/<fqdn>.<field>, since the script calls
  # redis-cli in subshells. Every call is logged to $STATE/calls.
  pod() { # pod <fqdn> <role> <offset>
    echo "$2" > "$STATE/$1.role"
    echo "$3" > "$STATE/$1.offset"
    echo "down" > "$STATE/$1.link"
  }
  promote_cli() {
    local host="$1"
    shift
    [ -f "$STATE/$host.role" ] || return 1
    echo "$host $*" >> "$STATE/calls"
    case "$*" in
      "INFO replication")
        printf 'role:%s\r\nmaster_repl_offset:%s\r\nmaster_link_status:%s\r\n' \
          "$(cat "$STATE/$host.role")" "$(cat "$STATE/$host.offset")" "$(cat "$STATE/$host.link")"
        ;;
      "REPLICAOF NO ONE")
        echo master > "$STATE/$host.role"
        echo OK
        ;;
      REPLICAOF*)
        echo slave > "$STATE/$host.role"
        # A pod that replicates from another pod catches up with it, unless
        # STALLED says it doesn't.
        if [ -f "$STATE/$2.offset" ] && [ -z "${STALLED:-}" ]; then
          cp "$STATE/$2.offset" "$STATE/$host.offset"
          echo up > "$STATE/$host.link"
        fi
        echo OK
        ;;
      "ACL GETUSER"*) [ -n "${SENTINEL_ACCOUNT:-}" ] && echo flags ;;
      *) echo OK ;;
    esac
  }
  calls() { cat "$STATE/calls"; }
  register_to_sentinel() { echo "register $*" >> "$STATE/calls"; }
  execute_sentinel_sub_command() { echo "sentinel $1 $3" >> "$STATE/calls"; }

  setup() {
    STATE=$(mktemp -d)
    : > "$STATE/calls"
    REPLICATION_MODE="fenced"
    CURRENT_POD_NAME="graph-falkordb-0"
    REDIS_POD_NAME_LIST="graph-falkordb-0,graph-falkordb-1,graph-falkordb-2"
    REDIS_POD_FQDN_LIST="$P0,$P1,$P2"
    REDIS_COMPONENT_NAME="graph-falkordb"
    REDIS_DEFAULT_PASSWORD="s3cret"
    SERVICE_PORT=6379
    FIXED_POD_IP_ENABLED=false
    PROMOTE_CATCH_UP_TIMEOUT=5
    unset SENTINEL_COMPONENT_NAME SENTINEL_POD_FQDN_LIST ANNOUNCE_HOSTNAME_OVERRIDE STALLED SENTINEL_ACCOUNT
    unset REDIS_ADVERTISED_PORT REDIS_LB_ADVERTISED_PORT REDIS_HOST_NETWORK_PORT
  }
  teardown() { rm -rf "$STATE"; }
  BeforeEach "setup"
  AfterEach "teardown"

  It "refuses a cluster that isn't fenced"
    REPLICATION_MODE="follower"
    When call promote
    The status should be failure
    The stderr should include "only a fenced cluster can be promoted"
  End

  It "promotes the pod it runs on and points the others at it"
    pod "$P0" slave 500
    pod "$P1" slave 400
    pod "$P2" slave 500
    When call promote
    The status should be success
    The stdout should include "promoted graph-falkordb-0"
    The contents of file "$STATE/$P0.role" should eq "master"
    The result of function calls should include "$P1 REPLICAOF $P0 6379"
    The result of function calls should include "$P2 REPLICAOF $P0 6379"
    The result of function calls should include "$P1 CONFIG SET replica-priority 100"
    The result of function calls should not include "$P0 REPLICAOF $P2"
    The result of function calls should not include "ACL SETUSER"
  End

  It "catches up from a pod that is ahead before it promotes"
    pod "$P0" slave 400
    pod "$P1" slave 450
    pod "$P2" slave 500
    When call promote
    The status should be success
    The stdout should include "pod $P2 is ahead of $P0"
    The contents of file "$STATE/$P0.role" should eq "master"
    The contents of file "$STATE/$P0.offset" should eq "500"
  End

  It "catches up before REPLICAOF NO ONE, not after"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    When call promote
    The status should be success
    The stdout should include "caught up"
    The result of function calls should match pattern "*$P0 REPLICAOF $P1 6379*$P0 REPLICAOF NO ONE*"
  End

  It "fails, without promoting, when it can't catch up in time"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    STALLED=1
    PROMOTE_CATCH_UP_TIMEOUT=0
    When call promote
    The status should be failure
    The stderr should include "didn't catch up with $P1"
    The result of function calls should not include "REPLICAOF NO ONE"
  End

  It "refuses when another pod already runs as master"
    pod "$P0" slave 500
    pod "$P1" master 500
    pod "$P2" slave 500
    When call promote
    The status should be failure
    The stderr should include "$P1 already runs as master"
    The stdout should include "pod $P1: role master"
  End

  It "changes nothing about this pod when it runs again"
    pod "$P0" master 600
    pod "$P1" slave 600
    pod "$P2" slave 600
    When call promote
    The status should be success
    The stdout should include "already runs as master"
    The result of function calls should not include "REPLICAOF NO ONE"
    The result of function calls should include "$P1 REPLICAOF $P0 6379"
  End

  It "fails when the pod to promote doesn't answer"
    pod "$P1" slave 500
    pod "$P2" slave 500
    When call promote
    The status should be failure
    The stdout should include "pod $P0 doesn't answer"
    The stderr should include "the pod to promote, doesn't answer"
  End

  It "leaves out a pod that doesn't answer, and says so"
    pod "$P0" slave 500
    pod "$P1" slave 500
    When call promote
    The status should be success
    The stdout should include "Warning: $P2 didn't answer"
    The result of function calls should not include "$P2"
  End

  It "gives the default user REPLICAOF back first on a cluster without a password"
    REDIS_DEFAULT_PASSWORD=""
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    When call promote
    The status should be success
    The stdout should include "promoted"
    The line 4 of result of function calls should match pattern "* ACL SETUSER default +slaveof +replicaof"
  End

  It "points the others at the announced hostname"
    ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).us.example.com'
    pod "$P0" slave 500
    pod "$P1" slave 500
    When call promote
    The status should be success
    The stdout should include "promoted"
    The result of function calls should include "$P1 REPLICAOF graph-falkordb-0.us.example.com 6379"
  End

  It "gives the sentinel account its commands back and registers the pod with every sentinel"
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent,s-1.sent"
    SENTINEL_ACCOUNT=1
    pod "$P0" slave 500
    pod "$P1" slave 500
    When call promote
    The status should be success
    The stdout should include "every sentinel monitors $P0:6379 as graph-falkordb"
    The result of function calls should include "$P1 ACL SETUSER kbreplicator-sentinel +slaveof +replicaof"
    The result of function calls should include "sentinel s-0.sent SENTINEL REMOVE graph-falkordb"
    The result of function calls should include "register s-1.sent graph-falkordb $P0 6379"
  End
End
