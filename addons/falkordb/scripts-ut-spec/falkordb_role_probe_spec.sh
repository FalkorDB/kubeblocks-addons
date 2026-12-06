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
    setup_mode() { REPLICATION_MODE="fenced"; REDIS_POD_FQDN_LIST="$FQDNS"; STATES=""; LAST_ROLE_FILE="$(mktemp -d)/.kb_last_role"; }
    cleanup_mode() { rm -rf "${LAST_ROLE_FILE%/*}"; unset STATES; }
    BeforeEach 'setup_mode'
    AfterEach 'cleanup_mode'

    It "treats replicas that answer as up"
      CURRENT_POD_NAME="graph-falkordb-1"
      STATES="graph-falkordb-0=slave,graph-falkordb-1=slave,graph-falkordb-2=slave"
      When call probe_role
      The stdout should eq "secondary"
      The contents of file "$LAST_ROLE_FILE" should eq "slave graph-falkordb-1"
    End

    It "records a promoted pod as master"
      CURRENT_POD_NAME="graph-falkordb-1"
      STATES="graph-falkordb-0=slave,graph-falkordb-1=master,graph-falkordb-2=slave"
      When call probe_role
      The stdout should eq "primary"
      The contents of file "$LAST_ROLE_FILE" should eq "master graph-falkordb-1"
    End

    It "gives ordinal 0 the role when it answers as a replica"
      CURRENT_POD_NAME="graph-falkordb-0"
      STATES="graph-falkordb-0=slave"
      When call probe_role
      The stdout should eq "primary"
    End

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

    It "reads a replica"
      redis_reply() { printf 'slave\nfenced.invalid\n6379\nconnect\n-1\n'; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "slave"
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
      The stdout should eq "slave"
      The contents of file "$CALL" should eq "redis-cli -h graph-falkordb-0.h -p 6379 ROLE auth=s3cret"
    End

    It "sends no password when there is none, even one the shell inherited"
      CALL=$(mktemp)
      export REDISCLI_AUTH="inherited"
      redis_reply() { echo "auth=${REDISCLI_AUTH:-}" > "$CALL"; echo slave; }
      When call pod_state graph-falkordb-0.h
      The stdout should eq "slave"
      The contents of file "$CALL" should eq "auth="
    End
  End

  Describe "probe_role() without REPLICATION_MODE"
    setup_record() { LAST_ROLE_FILE="$(mktemp -d)/.kb_last_role"; }
    cleanup_record() { rm -rf "${LAST_ROLE_FILE%/*}"; }
    BeforeEach 'setup_record'
    AfterEach 'cleanup_record'

    It "asks dbctl, with the announced hostname as this pod's name"
      ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).east.example.com'
      CURRENT_POD_NAME="graph-falkordb-0"
      pod_state() { printf '%s' down; }
      # exec replaces the shell, so run it in one and print what dbctl would get
      exec() { echo "$* KB_POD_FQDN=$KB_POD_FQDN"; }
      When call probe_role
      The stdout should eq "/tools/dbctl redis getrole KB_POD_FQDN=graph-falkordb-0.east.example.com"
    End

    It "records the role its own server runs in before asking dbctl"
      CURRENT_POD_NAME="graph-falkordb-1"
      pod_state() { [ "$1" = 127.0.0.1 ] && [ "$ROLE_PROBE_PING_TIMEOUT" = 1 ] && printf '%s' master; }
      exec() { echo "$*"; }
      When call probe_role
      The stdout should eq "/tools/dbctl redis getrole"
      The contents of file "$LAST_ROLE_FILE" should eq "master graph-falkordb-1"
    End
  End

  Describe "record_last_role()"
    setup_record() { LAST_ROLE_FILE="$(mktemp -d)/.kb_last_role"; CURRENT_POD_NAME="graph-falkordb-1"; }
    cleanup_record() { rm -rf "${LAST_ROLE_FILE%/*}"; }
    BeforeEach 'setup_record'
    AfterEach 'cleanup_record'

    It "records a replica with the pod's name"
      When call record_last_role slave
      The status should be success
      The contents of file "$LAST_ROLE_FILE" should eq "slave graph-falkordb-1"
    End

    It "replaces an older record"
      echo "slave graph-falkordb-1" > "$LAST_ROLE_FILE"
      When call record_last_role master
      The contents of file "$LAST_ROLE_FILE" should eq "master graph-falkordb-1"
    End

    It "leaves the record when the server doesn't say its role"
      echo "master graph-falkordb-1" > "$LAST_ROLE_FILE"
      When call record_last_role down
      The status should be success
      The contents of file "$LAST_ROLE_FILE" should eq "master graph-falkordb-1"
    End

    It "records nothing without the pod's name"
      unset CURRENT_POD_NAME
      When call record_last_role master
      The status should be success
      The path "$LAST_ROLE_FILE" should not be exist
    End

    It "never fails the probe when the volume can't be written"
      LAST_ROLE_FILE="/nonexistent-dir/.kb_last_role"
      When call record_last_role master
      The status should be success
    End
  End
End
