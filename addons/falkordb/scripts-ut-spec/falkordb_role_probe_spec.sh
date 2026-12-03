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

    # STATES lists pod=state pairs; a pod it doesn't name is up.
    pod_state() {
      local pod="${1%%.*}" pair
      for pair in ${STATES//,/ }; do
        if [ "${pair%%=*}" = "$pod" ]; then
          printf '%s' "${pair#*=}"
          return
        fi
      done
      printf '%s' up
    }
    setup_mode() { REPLICATION_MODE="fenced"; REDIS_POD_FQDN_LIST="$FQDNS"; STATES=""; }
    BeforeEach 'setup_mode'
    AfterEach 'unset STATES'

    It "gives the primary role to ordinal 0 when every pod is a replica"
      CURRENT_POD_NAME="graph-falkordb-0"
      When call probe_role
      The stdout should eq "primary"
    End

    It "reports a pod as a secondary while a lower one answers"
      CURRENT_POD_NAME="graph-falkordb-2"
      STATES="graph-falkordb-0=down"
      When call probe_role
      The stdout should eq "secondary"
    End

    It "hands the role to the next pod while ordinal 0 is down"
      REPLICATION_MODE="follower"
      CURRENT_POD_NAME="graph-falkordb-1"
      STATES="graph-falkordb-0=down"
      When call probe_role
      The stdout should eq "primary"
    End

    It "compares ordinals as numbers"
      REDIS_POD_FQDN_LIST="graph-falkordb-10.h,graph-falkordb-2.h,graph-falkordb-9.h"
      CURRENT_POD_NAME="graph-falkordb-9"
      STATES="graph-falkordb-2=down"
      When call probe_role
      The stdout should eq "primary"
    End

    It "gives the role to a pod that was promoted, whatever its ordinal"
      CURRENT_POD_NAME="graph-falkordb-2"
      STATES="graph-falkordb-2=master"
      When call probe_role
      The stdout should eq "primary"
    End

    It "never gives the role to a pod whose own server doesn't answer"
      CURRENT_POD_NAME="graph-falkordb-0"
      STATES="graph-falkordb-0=down"
      When call probe_role
      The stdout should eq "secondary"
    End

    It "hands it to the next pod while ordinal 0's server is hung"
      CURRENT_POD_NAME="graph-falkordb-1"
      STATES="graph-falkordb-0=down"
      When call probe_role
      The stdout should eq "primary"
    End

    It "gives it to the lowest of two masters only"
      CURRENT_POD_NAME="graph-falkordb-2"
      STATES="graph-falkordb-1=master,graph-falkordb-2=master"
      When call probe_role
      The stdout should eq "secondary"
    End

    It "keeps it on the lower of two masters"
      CURRENT_POD_NAME="graph-falkordb-1"
      STATES="graph-falkordb-1=master,graph-falkordb-2=master"
      When call probe_role
      The stdout should eq "primary"
    End

    It "takes it from ordinal 0 while another pod runs as master"
      CURRENT_POD_NAME="graph-falkordb-0"
      STATES="graph-falkordb-2=master"
      When call probe_role
      The stdout should eq "secondary"
    End

    It "takes ordinal 0 when the pod list is not there"
      unset REDIS_POD_FQDN_LIST
      CURRENT_POD_NAME="graph-falkordb-0"
      When call probe_role
      The stdout should eq "primary"
    End

    It "leaves other ordinals secondary when the pod list is not there"
      unset REDIS_POD_FQDN_LIST
      CURRENT_POD_NAME="graph-falkordb-1"
      When call probe_role
      The stdout should eq "secondary"
    End
  End

  Describe "pod_state()"
    redis_reply() { :; }
    timeout() { shift; redis_reply "$@"; }
    setup_reply() { SERVICE_PORT=6379; REDIS_CLI_TLS_CMD=""; }
    cleanup_reply() { unset REDIS_DEFAULT_PASSWORD REDISCLI_AUTH SERVICE_PORT REDIS_CLI_TLS_CMD; rm -f "${CALL:-}"; }
    BeforeEach 'setup_reply'
    AfterEach 'cleanup_reply'

    It "reads a master"
      redis_reply() { printf 'master\n3021\n'; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "master"
    End

    It "reads a replica as up"
      redis_reply() { printf 'slave\nfenced.invalid\n6379\nconnect\n-1\n'; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "up"
    End

    It "takes an error reply, such as LOADING, as up"
      redis_reply() { echo "LOADING Redis is loading the dataset in memory"; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "up"
    End

    It "takes an error reply in redis-cli's terminal form as up"
      redis_reply() { echo "(error) LOADING Redis is loading the dataset in memory"; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "up"
    End

    It "takes a refused connection or an unknown name as down"
      redis_reply() { echo "Could not connect to Redis at graph-falkordb-0.h:6379: Name or service not known"; return 1; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "down"
    End

    It "takes a failed TLS handshake as down"
      redis_reply() { echo "Could not negotiate a TLS connection: Connection reset by peer"; return 1; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "down"
    End

    It "takes a connection reset as down, even when redis-cli exits 0"
      redis_reply() { echo "Error: Connection reset by peer"; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "down"
    End

    It "takes an error reply that redis-cli exits non-zero on as up"
      redis_reply() { echo "NOAUTH Authentication required."; return 1; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "up"
    End

    It "takes a call that times out as down"
      timeout() { return 124; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "down"
    End

    It "sends the password through REDISCLI_AUTH, not the command line"
      REDIS_DEFAULT_PASSWORD="s3cret"
      CALL=$(mktemp)
      redis_reply() { echo "$* auth=${REDISCLI_AUTH:-}" > "$CALL"; echo slave; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "up"
      The contents of file "$CALL" should eq "redis-cli -h graph-falkordb-0.h -p 6379 ROLE auth=s3cret"
    End

    It "sends no password when there is none, even one the shell inherited"
      CALL=$(mktemp)
      export REDISCLI_AUTH="inherited"
      redis_reply() { echo "auth=${REDISCLI_AUTH:-}" > "$CALL"; echo slave; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "up"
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
