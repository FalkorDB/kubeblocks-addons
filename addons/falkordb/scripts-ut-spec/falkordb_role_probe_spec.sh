# shellcheck shell=bash
# shellcheck disable=SC2034

Describe "FalkorDB Role Probe Script Tests"
  Include ../scripts/falkordb-role-probe.sh

  cleanup() {
    unset REPLICATION_MODE REDIS_POD_NAME_LIST REDIS_POD_FQDN_LIST CURRENT_POD_NAME ANNOUNCE_HOSTNAME_OVERRIDE
  }
  After 'cleanup'

  Describe "probe_role() with REPLICATION_MODE"
    FQDNS="graph-falkordb-0.graph-falkordb-headless.ns.svc,graph-falkordb-1.graph-falkordb-headless.ns.svc,graph-falkordb-2.graph-falkordb-headless.ns.svc"

    # Pods listed in DOWN don't answer; every PING is recorded in ASKED.
    pod_answers() {
      echo "$1" >> "$ASKED"
      [[ ",${DOWN:-}," != *",${1%%.*},"* ]]
    }
    setup_asked() { ASKED=$(mktemp); }
    cleanup_asked() { rm -f "$ASKED"; unset DOWN REDIS_POD_FQDN_LIST; }
    BeforeEach 'setup_asked'
    AfterEach 'cleanup_asked'

    It "gives the primary role to ordinal 0 without asking anyone"
      REPLICATION_MODE="follower"
      REDIS_POD_FQDN_LIST="$FQDNS"
      CURRENT_POD_NAME="graph-falkordb-0"
      When call probe_role
      The stdout should eq "primary"
      The contents of file "$ASKED" should eq ""
    End

    It "reports a pod as a secondary while a lower one answers"
      REPLICATION_MODE="fenced"
      REDIS_POD_FQDN_LIST="$FQDNS"
      CURRENT_POD_NAME="graph-falkordb-2"
      DOWN="graph-falkordb-0"
      When call probe_role
      The stdout should eq "secondary"
    End

    It "hands the role to the next pod while ordinal 0 is down"
      REPLICATION_MODE="follower"
      REDIS_POD_FQDN_LIST="$FQDNS"
      CURRENT_POD_NAME="graph-falkordb-1"
      DOWN="graph-falkordb-0"
      When call probe_role
      The stdout should eq "primary"
      The contents of file "$ASKED" should eq "graph-falkordb-0.graph-falkordb-headless.ns.svc"
    End

    It "asks only lower ordinals, comparing them as numbers"
      REPLICATION_MODE="follower"
      REDIS_POD_FQDN_LIST="graph-falkordb-10.h,graph-falkordb-2.h,graph-falkordb-9.h"
      CURRENT_POD_NAME="graph-falkordb-9"
      DOWN="graph-falkordb-2"
      When call probe_role
      The stdout should eq "primary"
      The contents of file "$ASKED" should eq "graph-falkordb-2.h"
    End

    It "takes ordinal 0 when the pod list is not there"
      REPLICATION_MODE="follower"
      CURRENT_POD_NAME="graph-falkordb-0"
      When call probe_role
      The stdout should eq "primary"
    End

    It "leaves other ordinals secondary when the pod list is not there"
      REPLICATION_MODE="follower"
      CURRENT_POD_NAME="graph-falkordb-1"
      When call probe_role
      The stdout should eq "secondary"
    End
  End

  Describe "pod_answers()"
    redis_reply() { :; }
    timeout() { shift; redis_reply "$@"; }
    cleanup_reply() { unset REDIS_DEFAULT_PASSWORD REDISCLI_AUTH; rm -f "${CALL:-}"; }
    AfterEach 'cleanup_reply'

    It "takes PONG as up"
      redis_reply() { echo PONG; }
      When call pod_answers graph-falkordb-0.h
      The status should be success
    End

    It "takes an error reply, such as LOADING, as up"
      redis_reply() { echo "LOADING Redis is loading the dataset in memory"; }
      When call pod_answers graph-falkordb-0.h
      The status should be success
    End

    It "takes a refused connection or an unknown name as down"
      redis_reply() { echo "Could not connect to Redis at graph-falkordb-0.h:6379: Name or service not known"; return 1; }
      When call pod_answers graph-falkordb-0.h
      The status should be failure
    End

    It "takes a ping that times out as down"
      timeout() { return 124; }
      When call pod_answers graph-falkordb-0.h
      The status should be failure
    End

    It "sends the password through REDISCLI_AUTH, not the command line"
      REDIS_DEFAULT_PASSWORD="s3cret"
      CALL=$(mktemp)
      redis_reply() { echo "$* auth=${REDISCLI_AUTH:-}" > "$CALL"; echo PONG; }
      When call pod_answers graph-falkordb-0.h
      The status should be success
      The contents of file "$CALL" should eq "redis-cli -h graph-falkordb-0.h -p 6379 PING auth=s3cret"
    End

    It "sends no password when there is none, even one the shell inherited"
      CALL=$(mktemp)
      export REDISCLI_AUTH="inherited"
      redis_reply() { echo "auth=${REDISCLI_AUTH:-}" > "$CALL"; echo PONG; }
      When call pod_answers graph-falkordb-0.h
      The status should be success
      The contents of file "$CALL" should eq "auth="
    End
  End

  Describe "probe_role() without REPLICATION_MODE"
    It "asks dbctl, with the announced hostname as this pod's name"
      ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).east.example.com'
      CURRENT_POD_NAME="graph-falkordb-0"
      # exec replaces the shell, so run it in one and print what dbctl would get
      exec() { echo "$* KB_POD_FQDN=$KB_POD_FQDN"; }
      When call probe_role
      The stdout should eq "/tools/dbctl redis getrole KB_POD_FQDN=graph-falkordb-0.east.example.com"
    End
  End
End
