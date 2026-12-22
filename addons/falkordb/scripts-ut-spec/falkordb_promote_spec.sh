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

  SENTINEL_RULES="-@all +multi +ping +exec +subscribe +config|rewrite +role +publish +info +client|setname +client|kill +script|kill"
  P0="graph-falkordb-0.graph-falkordb-headless.ns.svc"
  P1="graph-falkordb-1.graph-falkordb-headless.ns.svc"
  P2="graph-falkordb-2.graph-falkordb-headless.ns.svc"

  # Each pod's state lives in $STATE/<fqdn>.<field>, since the script calls
  # redis-cli in subshells. Every call is logged to $STATE/calls.
  pod() { # pod <fqdn> <role> <offset>
    echo "$2" > "$STATE/$1.role"
    echo "$3" > "$STATE/$1.offset"
    echo "down" > "$STATE/$1.link"
    echo "fenced.invalid 6379" > "$STATE/$1.master"
    echo 0 > "$STATE/$1.priority"
    # What ACL GETUSER reports for the accounts falkordb-start.sh writes in
    # REPLICATION_MODE: the default user without a password, and the
    # sentinel account, an allowlist without +slaveof.
    echo "+@all -slaveof -replicaof" > "$STATE/$1.acl-default"
    echo "$SENTINEL_RULES" > "$STATE/$1.acl-kbreplicator-sentinel"
  }
  # granted <fqdn> <user>: the account already has SLAVEOF and REPLICAOF.
  granted() { echo "+@all" > "$STATE/$1.acl-$2"; }
  promote_cli() {
    local host="$1"
    shift
    [ -f "$STATE/$host.role" ] || return 1
    echo "$host $*" >> "$STATE/calls"
    if [ -f "$STATE/$host.error" ]; then
      cat "$STATE/$host.error"
      return 0
    fi
    case "$*" in
      "INFO replication")
        printf 'role:%s\r\nmaster_host:%s\r\nmaster_port:%s\r\nmaster_repl_offset:%s\r\nmaster_link_status:%s\r\n' \
          "$(cat "$STATE/$host.role")" "$(cut -d' ' -f1 "$STATE/$host.master")" "$(cut -d' ' -f2 "$STATE/$host.master")" \
          "$(cat "$STATE/$host.offset")" "$(cat "$STATE/$host.link")"
        ;;
      "REPLICAOF NO ONE")
        echo master > "$STATE/$host.role"
        echo OK
        ;;
      REPLICAOF*)
        # What Redis answers for the master a replica already follows.
        if [ "$(cat "$STATE/$host.role")" = slave ] && [ "$(cat "$STATE/$host.master")" = "$2 $3" ]; then
          echo "OK Already connected to specified master"
          return 0
        fi
        echo slave > "$STATE/$host.role"
        echo "$2 $3" > "$STATE/$host.master"
        # A pod that replicates from another pod catches up with it, unless
        # STALLED says it doesn't. Only a master serves the sync: a replica
        # whose own link is down, as every fenced pod's is, answers
        # -NOMASTERLINK and the link stays down.
        if [ -f "$STATE/$2.offset" ] && [ "$(cat "$STATE/$2.role")" = master ] && [ -z "${STALLED:-}" ]; then
          cp "$STATE/$2.offset" "$STATE/$host.offset"
          echo up > "$STATE/$host.link"
        fi
        echo OK
        ;;
      "ACL GETUSER default" | "ACL GETUSER kbreplicator-sentinel")
        if [ "$3" = default ] || [ -n "${SENTINEL_ACCOUNT:-}" ]; then
          printf 'flags\ncommands\n%s\n' "$(cat "$STATE/$host.acl-$3")"
        fi
        ;;
      "ACL SETUSER "*)
        echo "$(cat "$STATE/$host.acl-$3") ${*:4}" > "$STATE/$host.acl-$3"
        echo OK
        ;;
      "CLIENT LIST")
        cat "$STATE/$host.clients" 2>/dev/null || true
        [ ! -f "$STATE/$host.clients-fail" ] || return 124
        ;;
      "CONFIG GET replica-priority") printf 'replica-priority\n%s\n' "$(cat "$STATE/$host.priority")" ;;
      "CONFIG SET replica-priority "*) echo "$4" > "$STATE/$host.priority"; echo OK ;;
      *) echo OK ;;
    esac
  }
  calls() { cat "$STATE/calls"; }
  # A sentinel's monitored address lives in $STATE/sent-<host>. Like the real
  # one, register_to_sentinel keeps an address that is already there.
  register_to_sentinel() {
    echo "register $*" >> "$STATE/calls"
    [ -s "$STATE/sent-$1" ] || echo "$3 $4" > "$STATE/sent-$1"
  }
  execute_sentinel_sub_command() {
    echo "sentinel $1 $3" >> "$STATE/calls"
    case "$3" in "SENTINEL REMOVE"*) : > "$STATE/sent-$1" ;; esac
  }
  query_sentinel_master_addr() { cat "$STATE/sent-$1" 2>/dev/null || true; }
  # P0 resolves to 10.0.0.10, the sentinel s-0.sent to 10.0.0.20, any other
  # name to nothing.
  getent() {
    case "$2" in
      "$P0") echo "10.0.0.10       $P0" ;;
      s-0.sent) echo "10.0.0.20       s-0.sent" ;;
    esac
    return 0
  }
  # client <fqdn> <name> <ip:port>: a connection CLIENT LIST shows on the pod.
  client() { echo "id=7 addr=$3 laddr=10.0.0.11:6379 fd=9 name=$2 age=40 db=0 cmd=ping user=default" >> "$STATE/$1.clients"; }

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
    unset SENTINEL_COMPONENT_NAME SENTINEL_POD_FQDN_LIST ANNOUNCE_HOSTNAME_OVERRIDE STALLED SENTINEL_ACCOUNT ALLOW_UNREACHABLE_PODS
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

  It "changes nothing when it can't work out the promoted pod's address"
    pod "$P0" slave 500
    pod "$P1" slave 400
    pod "$P2" slave 500
    # the register script's parser exits on a port mapping it can't read
    parse_redis_primary_announce_addr() { echo "Error: No matching svcName and port found"; exit 1; }
    When call promote
    The status should be failure
    The stderr should include "nothing was changed"
    The contents of file "$STATE/$P0.role" should eq "slave"
    The result of function calls should not include "REPLICAOF"
    The result of function calls should not include "ACL SETUSER"
  End

  It "refuses while a pod still replicates from the source"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    echo "east-primary.example.com 6379" > "$STATE/$P2.master"
    echo up > "$STATE/$P2.link"
    When call promote
    The status should be failure
    The stderr should include "$P2 still replicates from east-primary.example.com; wait until every pod has restarted fenced"
    The contents of file "$STATE/$P0.role" should eq "slave"
    The result of function calls should not include "REPLICAOF"
  End

  It "refuses while the pod to promote still replicates from the source, link down or not"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    echo "east-primary.example.com 6379" > "$STATE/$P0.master"
    When call promote
    The status should be failure
    The stderr should include "$P0 still replicates from east-primary.example.com"
    The result of function calls should not include "REPLICAOF"
  End

  It "refuses while another pod still names the source, even with its link down"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    echo "east-primary.example.com 6379" > "$STATE/$P1.master"
    When call promote
    The status should be failure
    The stderr should include "$P1 still replicates from east-primary.example.com"
    The result of function calls should not include "REPLICAOF"
  End

  It "refuses while a Sentinel that isn't this cluster's is connected to a pod"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    client "$P1" "" 10.1.0.5:40000
    client "$P1" sentinel-1a2b3c4d-cmd 10.9.0.7:41234
    client "$P1" sentinel-1a2b3c4d-pubsub 10.9.0.7:41235
    When call promote
    The status should be failure
    The stderr should include "a Sentinel at 10.9.0.7:41234 10.9.0.7:41235 is connected to $P1"
    The stderr should include "Fence the source"
    The contents of file "$STATE/$P0.role" should eq "slave"
    The result of function calls should not include "REPLICAOF"
    The result of function calls should not include "ACL SETUSER"
  End

  It "leaves out this cluster's own Sentinels and connections that never logged in"
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    client "$P1" sentinel-5e6f7a8b-cmd 10.0.0.20:41234
    client "$P2" "" 10.9.0.7:41234
    When call promote
    The status should be success
    The stdout should include "promoted"
    The contents of file "$STATE/$P0.role" should eq "master"
  End

  It "fails, changing nothing, when a pod stops answering while it lists its clients"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    : > "$STATE/$P1.clients-fail"
    When call promote
    The status should be failure
    The stderr should include "$P1 answered '' (exit 124) to CLIENT LIST"
    The result of function calls should not include "REPLICAOF"
  End

  It "fails, changing nothing, when a pod won't list its clients"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    echo "NOPERM User default has no permissions to run the 'client|list' command" > "$STATE/$P2.clients"
    When call promote
    The status should be failure
    The stderr should include "$P2 answered 'NOPERM"
    The result of function calls should not include "REPLICAOF"
  End

  It "fails, changing nothing, on a replication reply without an offset"
    pod "$P0" slave 500
    pod "$P1" slave ""
    pod "$P2" slave 500
    When call promote
    The status should be failure
    The stderr should include "$P1 answered INFO replication only in part"
    The result of function calls should not include "REPLICAOF"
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

  It "runs the pod ahead as master, its writes paused, only while it catches up"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    PROMOTE_CATCH_UP_TIMEOUT=5
    PROMOTE_PAUSE_MARGIN=60
    When call promote
    The status should be success
    The stdout should include "$P1 runs as master, its client writes paused"
    # paused for the catch-up, again for the margin once caught up, and the
    # pod ahead follows before any priority or other pod is touched
    The result of function calls should match pattern "*$P1 CLIENT PAUSE 65000 WRITE*$P1 REPLICAOF NO ONE*$P0 REPLICAOF $P1 6379*$P1 CLIENT PAUSE 60000 WRITE*$P0 REPLICAOF NO ONE*$P1 REPLICAOF $P0 6379*$P1 CLIENT UNPAUSE*CONFIG GET replica-priority*"
    The result of function calls should not match pattern "*$P1 REPLICAOF $P0 6379*$P1 REPLICAOF $P0 6379*"
    The contents of file "$STATE/$P0.role" should eq "master"
    The contents of file "$STATE/$P1.role" should eq "slave"
    The contents of file "$STATE/$P1.master" should eq "$P0 6379"
    The contents of file "$STATE/$P1.offset" should eq "500"
  End

  It "fails when the pause may have run out before the pod ahead followed"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    PROMOTE_PAUSE_MARGIN=0
    When call promote
    The status should be failure
    The stdout should include "caught up"
    The stderr should include "the pause on $P1 may have run out"
    The contents of file "$STATE/$P1.master" should eq "fenced.invalid 6379"
    The contents of file "$STATE/$P0.master" should eq "fenced.invalid 6379"
  End

  It "fails when the first pause may have run out during the catch-up"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    PROMOTE_CATCH_UP_TIMEOUT=0
    PROMOTE_PAUSE_MARGIN=0
    When call promote
    The status should be failure
    The stdout should include "caught up"
    The stderr should include "the pause on $P1 may have run out while $P0 caught up"
    The result of function calls should not include "$P0 REPLICAOF NO ONE"
    The contents of file "$STATE/$P1.master" should eq "fenced.invalid 6379"
  End

  It "leaves the pod ahead paused when the rollback can't make it a replica again"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    STALLED=1
    PROMOTE_CATCH_UP_TIMEOUT=0
    # The pod ahead refuses the rollback's REPLICAOF and stays a master.
    promote_cli_ok() {
      case "$*" in "$P1 REPLICAOF fenced.invalid 6379") echo "Error: $P1 answered '' to REPLICAOF fenced.invalid." >&2; return 1 ;; esac
      local host="$1" reply
      shift
      reply=$(promote_cli "$host" "$@" | tr -d '\r') || true
      [ "$reply" = "OK" ]
    }
    When call promote
    The status should be failure
    The stdout should include "ahead of"
    The stderr should include "couldn't point $P1 back at fenced.invalid 6379"
    The stderr should include "$P1 still runs as master, so its client writes stay paused"
    The stderr should include "run REPLICAOF fenced.invalid 6379 there, then CLIENT UNPAUSE"
    The contents of file "$STATE/$P1.role" should eq "master"
    The result of function calls should not include "CLIENT UNPAUSE"
  End

  It "doesn't tell the operator to fence a pod that only failed to say its role"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    # The pod ahead follows the promoted pod, then doesn't answer INFO.
    info_field() {
      if [ "$2" = role ] && [ -f "$STATE/$P1.followed" ] && [[ "$1" == *"master_host:$P0"* ]]; then return 0; fi
      printf '%s\n' "$1" | tr -d '\r' | awk -F: -v key="$2" '$1 == key { print $2; exit }'
    }
    touch "$STATE/$P1.followed"
    When call promote
    The status should be success
    The stdout should include "$P1 replicates from $P0:6379"
    The stderr should include "$P1 didn't say whether it runs as a replica"
    The stderr should include "if its role is slave, CLIENT UNPAUSE is all it needs"
    The stderr should include "REPLICAOF $P0 6379 first"
    The stderr should not include "fenced.invalid"
    The result of function calls should not include "$P1 CLIENT UNPAUSE"
  End

  It "lifts a pause an earlier run left on the pod it promotes"
    # The earlier run left this pod, then the pod ahead, a paused master.
    pod "$P0" master 600
    pod "$P1" slave 600
    pod "$P2" slave 600
    When call promote
    The status should be success
    The stdout should include "$P0 already runs as master"
    The result of function calls should include "$P0 CLIENT UNPAUSE"
    The result of function calls should not include "$P1 CLIENT UNPAUSE"
  End

  It "takes a pod that already follows the promoted one as pointed at it"
    pod "$P0" master 600
    pod "$P1" slave 600
    pod "$P2" slave 600
    echo "$P0 6379" > "$STATE/$P1.master"
    echo "$P0 6379" > "$STATE/$P2.master"
    When call promote
    The status should be success
    The stdout should include "$P1 replicates from $P0:6379"
  End

  It "pauses and promotes no pod when none is ahead"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 300
    When call promote
    The status should be success
    The stdout should include "$P0 runs as master"
    The result of function calls should not include "CLIENT PAUSE"
    The result of function calls should not include "$P1 REPLICAOF NO ONE"
  End

  It "doesn't run the pod ahead as master when its writes can't be paused"
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 300
    promote_cli_ok() {
      case "$*" in "$P1 CLIENT PAUSE"*) echo "Error: $P1 answered '' to CLIENT PAUSE." >&2; return 1 ;; esac
      local host="$1" reply
      shift
      reply=$(promote_cli "$host" "$@" | tr -d '\r') || true
      [ "$reply" = "OK" ]
    }
    When call promote
    The status should be failure
    The stdout should include "ahead of"
    The stderr should include "The promotion failed"
    The result of function calls should not include "REPLICAOF NO ONE"
    The result of function calls should include "$P1 CLIENT UNPAUSE"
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
    The result of function calls should not include "$P0 REPLICAOF NO ONE"
    # the pod ahead is a fenced replica again, and takes writes as one
    The contents of file "$STATE/$P1.role" should eq "slave"
    The contents of file "$STATE/$P1.master" should eq "fenced.invalid 6379"
    The contents of file "$STATE/$P0.master" should eq "fenced.invalid 6379"
    The result of function calls should match pattern "*$P1 REPLICAOF fenced.invalid 6379*$P1 CLIENT UNPAUSE*"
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

  It "refuses, changing nothing, while a pod doesn't answer"
    pod "$P0" slave 500
    pod "$P1" slave 500
    When call promote
    The status should be failure
    The stdout should include "pod $P2 doesn't answer"
    The stderr should include "$P2 didn't answer, and may hold writes the others lack"
    The contents of file "$STATE/$P0.role" should eq "slave"
    The result of function calls should not include "REPLICAOF"
    The result of function calls should not include "ACL SETUSER"
  End

  It "refuses a pod that doesn't answer unless ALLOW_UNREACHABLE_PODS is exactly true"
    pod "$P0" slave 500
    pod "$P1" slave 500
    ALLOW_UNREACHABLE_PODS="yes"
    When call promote
    The status should be failure
    The stdout should include "pod $P2 doesn't answer"
    The stderr should include "set ALLOW_UNREACHABLE_PODS"
  End

  It "leaves out a pod that doesn't answer with ALLOW_UNREACHABLE_PODS, and says so"
    pod "$P0" slave 500
    pod "$P1" slave 500
    ALLOW_UNREACHABLE_PODS="true"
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
    The result of function calls should include "$P0 ACL SETUSER default +slaveof +replicaof"
    The result of function calls should include "$P1 ACL SETUSER default +slaveof +replicaof"
    The result of function calls should include "$P2 ACL SETUSER default +slaveof +replicaof"
  End

  It "points the others at the announced hostname"
    ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).us.example.com'
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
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
    pod "$P2" slave 500
    When call promote
    The status should be success
    The stdout should include "every sentinel monitors $P0:6379 as graph-falkordb"
    The result of function calls should include "$P0 ACL SETUSER kbreplicator-sentinel +slaveof +replicaof"
    The result of function calls should include "$P1 ACL SETUSER kbreplicator-sentinel +slaveof +replicaof"
    The result of function calls should include "register s-0.sent graph-falkordb $P0 6379"
    The result of function calls should include "register s-1.sent graph-falkordb $P0 6379"
    The contents of file "$STATE/sent-s-0.sent" should eq "$P0 6379"
    The contents of file "$STATE/sent-s-1.sent" should eq "$P0 6379"
    The result of function calls should not include "SENTINEL REMOVE"
  End

  It "makes a sentinel that monitors another address forget it first"
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent"
    echo "$P1 6379" > "$STATE/sent-s-0.sent"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    When call promote
    The status should be success
    The stdout should include "monitors graph-falkordb at $P1 6379; removing it"
    The contents of file "$STATE/sent-s-0.sent" should eq "$P0 6379"
  End

  It "accepts a sentinel that names the promoted pod by its IP"
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent"
    echo "10.0.0.10 6379" > "$STATE/sent-s-0.sent"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    When call promote
    The status should be success
    The stdout should include "every sentinel monitors"
    The result of function calls should not include "SENTINEL REMOVE"
  End

  It "fails when a sentinel still monitors another address after registering"
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent"
    execute_sentinel_sub_command() { echo "sentinel $1 $3" >> "$STATE/calls"; }
    echo "$P1 6379" > "$STATE/sent-s-0.sent"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    When call promote
    The status should be failure
    The stdout should include "removing it"
    The stderr should include "monitors graph-falkordb at '$P1 6379', not $P0 6379"
  End

  It "leaves the cluster fenced as it found it when a late step fails"
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent,s-1.sent"
    SENTINEL_ACCOUNT=1
    # The second sentinel can't be registered.
    register_to_sentinel() {
      echo "register $*" >> "$STATE/calls"
      [ "$1" = s-1.sent ] && return 1
      echo "$3 $4" > "$STATE/sent-$1"
    }
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 500
    When call promote
    The status should be failure
    The stderr should include "The promotion failed; putting back what it changed"
    The stdout should include "caught up"
    The contents of file "$STATE/$P0.role" should eq "slave"
    The contents of file "$STATE/$P0.master" should eq "fenced.invalid 6379"
    The contents of file "$STATE/$P1.master" should eq "fenced.invalid 6379"
    The contents of file "$STATE/$P2.master" should eq "fenced.invalid 6379"
    The result of function calls should include "$P1 CONFIG SET replica-priority 0"
    The contents of file "$STATE/$P1.priority" should eq "0"
    The contents of file "$STATE/$P2.acl-kbreplicator-sentinel" should eq "$SENTINEL_RULES +slaveof +replicaof -slaveof -replicaof"
    The result of function calls should include "$P2 ACL SETUSER kbreplicator-sentinel -slaveof -replicaof"
    The result of function calls should include "sentinel s-0.sent SENTINEL REMOVE graph-falkordb"
    The result of function calls should include "sentinel s-1.sent SENTINEL REMOVE graph-falkordb"
  End

  It "doesn't undo what a run that already succeeded did"
    REDIS_DEFAULT_PASSWORD=""
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent,s-1.sent"
    SENTINEL_ACCOUNT=1
    echo "$P0 6379" > "$STATE/sent-s-0.sent"
    # The second sentinel can't be registered this time.
    register_to_sentinel() { echo "register $*" >> "$STATE/calls"; return 1; }
    pod "$P0" master 600
    pod "$P1" slave 600
    pod "$P2" slave 600
    for p in "$P1" "$P2"; do echo "$P0 6379" > "$STATE/$p.master"; done
    for p in "$P0" "$P1" "$P2"; do
      echo 100 > "$STATE/$p.priority"
      granted "$p" default
      granted "$p" kbreplicator-sentinel
    done
    When call promote
    The status should be failure
    The stdout should include "already runs as master"
    The stderr should include "putting back"
    The contents of file "$STATE/$P0.role" should eq "master"
    The contents of file "$STATE/$P1.master" should eq "$P0 6379"
    The contents of file "$STATE/$P0.priority" should eq "100"
    The contents of file "$STATE/$P1.priority" should eq "100"
    The contents of file "$STATE/$P1.acl-default" should eq "+@all"
    The contents of file "$STATE/$P1.acl-kbreplicator-sentinel" should eq "+@all"
    The result of function calls should not include "+slaveof"
    The result of function calls should not include "replica-priority 0"
    The result of function calls should not include "-slaveof"
    The result of function calls should not include "sentinel s-0.sent SENTINEL REMOVE"
  End

  It "fails, rather than leave it out, when a pod answers with an error"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" master 900
    echo "NOAUTH Authentication required." > "$STATE/$P2.error"
    When call promote
    The status should be failure
    The stdout should include "role slave"
    The stderr should include "$P2 answered 'NOAUTH Authentication required.'"
    The result of function calls should not include "REPLICAOF"
  End

  It "fails on an error reply in redis-cli's terminal form too"
    pod "$P0" slave 500
    pod "$P1" master 900
    pod "$P2" slave 500
    echo "(error) NOAUTH Authentication required." > "$STATE/$P1.error"
    When call promote
    The status should be failure
    The stdout should include "role slave"
    The stderr should include "$P1 answered '(error) NOAUTH Authentication required.'"
  End

  It "refuses a master promoted by hand behind another pod"
    pod "$P0" master 400
    pod "$P1" slave 500
    pod "$P2" slave 400
    When call promote
    The status should be failure
    The stdout should include "role master"
    The stderr should include "$P1 is ahead of it (offset 500 against 400)"
    The result of function calls should not include "REPLICAOF"
  End

  It "takes the default user's REPLICAOF back when the promotion fails"
    REDIS_DEFAULT_PASSWORD=""
    pod "$P0" slave 400
    pod "$P1" slave 500
    pod "$P2" slave 500
    STALLED=1
    PROMOTE_CATCH_UP_TIMEOUT=0
    When call promote
    The status should be failure
    The stdout should include "ahead of"
    The stderr should include "didn't catch up"
    The result of function calls should include "$P0 ACL SETUSER default -slaveof -replicaof"
    The result of function calls should include "$P1 ACL SETUSER default -slaveof -replicaof"
  End
  It "fails, granting nothing, when an account can't be read"
    REDIS_DEFAULT_PASSWORD=""
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    acl_lacks_replicaof() {
      [ "$1" = "$P1" ] && { echo "Error: can't read the default account on $1" >&2; return 2; }
      return 0
    }
    When call promote
    The status should be failure
    The stdout should include "role slave"
    The stderr should include "can't read the default account on $P1"
    The result of function calls should not include "REPLICAOF"
  End

  It "fails and puts back what it changed when a priority can't be read"
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    echo "" > "$STATE/$P2.priority"
    When call promote
    The status should be failure
    The stdout should include "runs as master"
    The stderr should include "can't read replica-priority on $P2"
    The contents of file "$STATE/$P0.role" should eq "slave"
    The contents of file "$STATE/$P0.master" should eq "fenced.invalid 6379"
  End

  It "grants, and takes back, only the command an account lacked"
    SENTINEL_COMPONENT_NAME="graph-falkordb-sent"
    SENTINEL_POD_FQDN_LIST="s-0.sent"
    SENTINEL_ACCOUNT=1
    # The sentinel account outside REPLICATION_MODE: SLAVEOF, not REPLICAOF.
    register_to_sentinel() { echo "register $*" >> "$STATE/calls"; return 1; }
    pod "$P0" slave 500
    pod "$P1" slave 500
    pod "$P2" slave 500
    for p in "$P0" "$P1" "$P2"; do echo "$SENTINEL_RULES +slaveof" > "$STATE/$p.acl-kbreplicator-sentinel"; done
    When call promote
    The status should be failure
    The stderr should include "putting back"
    The result of function calls should include "$P1 ACL SETUSER kbreplicator-sentinel +replicaof"
    The result of function calls should not include "+slaveof +replicaof"
    The contents of file "$STATE/$P1.acl-kbreplicator-sentinel" should eq "$SENTINEL_RULES +slaveof +replicaof -replicaof"
  End

  Describe "promote_cli()"
    # The real one, not the mock above, in a shell of its own.
    real_promote_cli() { sed -n '/^promote_cli() {/,/^}/p' ../scripts/falkordb-promote.sh; }

    It "never switches tracing on"
      run_real() {
        PROMOTE_CLI="$(real_promote_cli)" bash -c '
          set +x
          ut_mode=false
          is_empty() { [ -z "$1" ]; }
          set_xtrace_when_ut_mode_false() { set -x; }
          unset_xtrace_when_ut_mode_false() { set +x; }
          timeout() { shift; echo OK; }
          eval "$PROMOTE_CLI"
          REDIS_DEFAULT_PASSWORD=s3cret
          first=$(promote_cli h REPLICAOF NO ONE)
          second=$(promote_cli h REPLICAOF NO ONE)
          case "$-" in *x*) tracing=on ;; *) tracing=off ;; esac
          printf "%s|%s|%s" "$first" "$second" "$tracing"
        '
      }
      When call run_real
      The output should eq "OK|OK|off"
    End

    It "keeps trace lines out of the reply, and tracing on, when it was on"
      run_traced() {
        PROMOTE_CLI="$(real_promote_cli)" bash -c '
          is_empty() { [ -z "$1" ]; }
          timeout() { shift; echo OK; }
          eval "$PROMOTE_CLI"
          set -x
          reply=$(promote_cli h PING)
          case "$-" in *x*) tracing=on ;; *) tracing=off ;; esac
          set +x
          printf "%s|%s" "$reply" "$tracing"
        ' 2>/dev/null
      }
      When call run_traced
      The output should eq "OK|on"
    End

    It "prints what redis-cli says on stderr, such as a failed connection, as the reply"
      run_refused() {
        PROMOTE_CLI="$(real_promote_cli)" bash -c '
          is_empty() { [ -z "$1" ]; }
          timeout() { echo "Could not connect to Redis at h:6379: Connection refused" >&2; return 1; }
          eval "$PROMOTE_CLI"
          reply=$(promote_cli h PING) || echo "exit $?"
          printf "%s" "$reply"
        ' 2>/dev/null
      }
      When call run_refused
      The output should eq "exit 1
Could not connect to Redis at h:6379: Connection refused"
    End
  End

  Describe "acl_lacks_replicaof()"
    getuser() { printf 'flags\non\ncommands\n%s\nkeys\n~*\n' "$RULES"; }
    promote_cli() { [ -n "${RULES:-}" ] && getuser; return 0; }

    It "takes the sentinel allowlist REPLICATION_MODE leaves as lacking"
      RULES="$SENTINEL_RULES"
      When call acl_lacks_replicaof "$P0" kbreplicator-sentinel
      The status should be success
      The variable acl_missing should eq "slaveof replicaof"
    End

    It "takes the sentinel account of a cluster outside REPLICATION_MODE, with +slaveof only, as lacking REPLICAOF"
      RULES="-@all +multi +slaveof +ping +exec"
      When call acl_lacks_replicaof "$P0" kbreplicator-sentinel
      The status should be success
      The variable acl_missing should eq "replicaof"
    End

    It "takes the passwordless default user REPLICATION_MODE leaves as lacking"
      RULES="+@all -slaveof -replicaof"
      When call acl_lacks_replicaof "$P0" default
      The status should be success
    End

    It "takes an account granted both, or all of @admin, as not lacking"
      RULES="$SENTINEL_RULES +slaveof +replicaof"
      When call acl_lacks_replicaof "$P0" kbreplicator-sentinel
      The status should be failure
    End

    It "applies the rules in order"
      RULES="-@all +@admin -replicaof +replicaof"
      When call acl_lacks_replicaof "$P0" kbreplicator-sentinel
      The status should be failure
    End

    It "takes an account that doesn't exist as nothing to grant"
      RULES=""
      When call acl_lacks_replicaof "$P0" kbreplicator-sentinel
      The status should eq 1
    End

    It "says so, apart from both, when the account can't be read"
      promote_cli() { echo "NOPERM User default has no permissions to run the 'acl|getuser' command"; }
      When call acl_lacks_replicaof "$P0" default
      The status should eq 2
      The stderr should include "can't read the default account on $P0"
    End

    It "takes a connection that fails as unreadable too"
      promote_cli() { echo "Could not connect to Redis at $P0:6379: Connection refused"; return 1; }
      When call acl_lacks_replicaof "$P0" default
      The status should eq 2
      The stderr should include "exit 1"
    End
  End
End
