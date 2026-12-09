# shellcheck shell=bash
# shellcheck disable=SC2034

if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "falkordb_cluster_replica_pre_stop_spec.sh skip all cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "FalkorDB Cluster Replica Pre-Stop Script Tests"
  Include ../falkordb-cluster-scripts/falkordb-cluster-replica-pre-stop.sh
  Include $common_library_file

  init() {
    ut_mode="true"
  }
  BeforeAll "init"

  cleanup() {
    rm -f $common_library_file
  }
  AfterAll 'cleanup'

  Describe "acl_save_before_stop()"
    setup_env() {
      export SERVICE_PORT="6379"
      export REDIS_DEFAULT_PASSWORD="testpass123"
      export REDIS_CLI_TLS_CMD=""
    }

    cleanup_env() {
      unset SERVICE_PORT REDIS_DEFAULT_PASSWORD REDIS_CLI_TLS_CMD
    }

    Context "when acl save succeeds with a password"
      BeforeEach 'setup_env'
      AfterEach 'cleanup_env'

      redis-cli() {
        echo "OK"
        return 0
      }

      It "returns success and masks the password in the log"
        When call acl_save_before_stop
        The status should be success
        The output should include "acl save command:"
        The output should include "********"
        The output should not include "testpass123"
        The output should include "executed successfully"
      End
    End

    Context "when acl save succeeds without a password"
      BeforeEach 'setup_env'
      AfterEach 'cleanup_env'

      unset_password() {
        unset REDIS_DEFAULT_PASSWORD
      }
      BeforeEach 'unset_password'

      redis-cli() {
        echo "OK"
        return 0
      }

      It "returns success without the -a flag"
        When call acl_save_before_stop
        The status should be success
        The output should include "acl save command:"
        The output should not include " -a "
        The output should include "executed successfully"
      End
    End

    Context "when TLS is enabled"
      BeforeEach 'setup_env'
      AfterEach 'cleanup_env'

      enable_tls() {
        export REDIS_CLI_TLS_CMD="--tls --insecure"
      }
      BeforeEach 'enable_tls'

      redis-cli() {
        echo "OK"
        return 0
      }

      It "passes the TLS flags through"
        When call acl_save_before_stop
        The status should be success
        The output should include "--tls --insecure"
      End
    End

    Context "when acl save fails"
      BeforeEach 'setup_env'
      AfterEach 'cleanup_env'

      redis-cli() {
        echo "NOAUTH Authentication required"
        return 1
      }

      It "exits with a failure and logs the error output"
        When run acl_save_before_stop
        The status should be failure
        The output should include "failed to execute acl save command"
        The output should include "NOAUTH Authentication required"
      End
    End
  End

  Describe "primary_owns_slots()"
    service_port=6379

    Context "when the node serves slot ranges"
      redis_cli_exec() {
        echo "aaa 10.0.0.1:6379@16379 myself,master - 0 0 1 connected 0-5460 7000"
      }

      It "owns slots"
        When call primary_owns_slots
        The status should be success
      End
    End

    Context "when the node serves a single slot"
      redis_cli_exec() {
        echo "aaa 10.0.0.1:6379@16379 myself,master - 0 0 1 connected 42"
      }

      It "owns slots"
        When call primary_owns_slots
        The status should be success
      End
    End

    Context "when the node serves nothing"
      redis_cli_exec() {
        echo "aaa 10.0.0.1:6379@16379 myself,master - 0 0 1 connected"
      }

      It "owns no slots"
        When call primary_owns_slots
        The status should be failure
      End
    End

    Context "when the node only shows migration markers"
      redis_cli_exec() {
        echo "aaa 10.0.0.1:6379@16379 myself,master - 0 0 1 connected [93->-bbb] [77-<-ccc]"
      }

      It "owns no slots"
        When call primary_owns_slots
        The status should be failure
      End
    End

    Context "when the node serves slots and is migrating one"
      redis_cli_exec() {
        echo "aaa 10.0.0.1:6379@16379 myself,master - 0 0 1 connected 0-5460 [93->-bbb]"
      }

      It "owns slots"
        When call primary_owns_slots
        The status should be success
      End
    End

    Context "when its own entry cannot be read"
      redis_cli_exec() {
        return 1
      }

      It "is assumed to own slots"
        When call primary_owns_slots
        The status should be success
      End
    End
  End

  Describe "redis_cli_exec()"
    setup_env() {
      export REDIS_DEFAULT_PASSWORD="testpass123"
      export REDIS_CLI_TLS_CMD=""
      PRIMARY_HANDOVER_COMMAND_TIMEOUT_SECONDS=2
    }

    cleanup_env() {
      unset REDIS_DEFAULT_PASSWORD REDIS_DEFAULT_USER REDIS_CLI_TLS_CMD
      handover_deadline=""
    }
    BeforeEach 'setup_env'
    AfterEach 'cleanup_env'

    # the tests set the time: nothing here depends on when a second ticks
    clock_now=100
    handover_clock() {
      echo "$clock_now"
    }

    # stands in for the timeout command: prints the limit it was given
    timeout() {
      echo "limit=$1 auth=${REDISCLI_AUTH:-none} cmd=${*:2}"
    }

    It "gives a command its own timeout outside a handover"
      handover_deadline=""
      When call redis_cli_exec pod-1.svc 6379 info replication
      The output should equal "limit=2 auth=testpass123 cmd=redis-cli -h pod-1.svc -p 6379 info replication"
    End

    It "gives a command its own timeout while the handover has more time than that left"
      handover_deadline=110
      When call redis_cli_exec pod-1.svc 6379 ping
      The output should start with "limit=2 "
    End

    It "cuts a command to what is left of the handover"
      handover_deadline=101
      When call redis_cli_exec pod-1.svc 6379 ping
      The output should start with "limit=1 "
    End

    It "names the account the component is configured with"
      export REDIS_DEFAULT_USER="admin"
      handover_deadline=""
      When call redis_cli_exec pod-1.svc 6379 ping
      The output should equal "limit=2 auth=testpass123 cmd=redis-cli --user admin -h pod-1.svc -p 6379 ping"
    End

    It "does not send a command once the handover has run out of time"
      handover_deadline=100
      When call redis_cli_exec pod-1.svc 6379 ping
      The status should be failure
      The output should equal ""
    End
  End

  Describe "handover_stagger_seconds()"
    below_max() {
      # ten draws, each a number of seconds below the three the default allows
      local i value
      for i in 1 2 3 4 5 6 7 8 9 10; do
        value=$(handover_stagger_seconds)
        [[ "$value" =~ ^[0-2]\.[0-9]{3}$ ]] || { echo "$value"; return 1; }
      done
    }

    It "is a delay below the longest allowed"
      PRIMARY_HANDOVER_STAGGER_MAX_MS=3000
      When call below_max
      The status should be success
    End

    It "is no delay when the longest allowed is 0"
      PRIMARY_HANDOVER_STAGGER_MAX_MS=0
      When call handover_stagger_seconds
      The output should equal "0"
    End

    It "is no delay when the setting is not a number"
      PRIMARY_HANDOVER_STAGGER_MAX_MS=soon
      When call handover_stagger_seconds
      The output should equal "0"
    End
  End

  Describe "replica_follows()"
    service_port=6379
    redis_cli_exec() {
      [ "$*" = "pod-1.svc 6379 cluster nodes" ] || return 1
      printf 'aaa 10.0.0.1:6379@16379 master - 0 0 1 connected 0-5460\r\n'
      printf 'ccc 10.0.0.3:6379@16379 master - 0 0 2 connected 5461-10922\r\n'
      printf 'bbb 10.0.0.2:6379@16379 myself,slave aaa 0 0 1 connected\r\n'
    }

    It "is true for the primary the pod names as its own"
      When call replica_follows pod-1.svc aaa
      The status should be success
    End

    It "is false for another primary of the cluster"
      When call replica_follows pod-1.svc ccc
      The status should equal 1
    End

    It "cannot tell when this primary's id is not known"
      When call replica_follows pod-1.svc ""
      The status should equal 2
    End

    It "cannot tell when the pod does not answer"
      When call replica_follows pod-2.svc aaa
      The status should equal 2
    End
  End

  Describe "handover_primary_before_stop()"
    setup_env() {
      export SERVICE_PORT="6379"
      export REDIS_DEFAULT_PASSWORD="testpass123"
      export REDIS_CLI_TLS_CMD=""
      export CURRENT_POD_NAME="fdb-shard-abc-0"
      export CURRENT_SHARD_POD_FQDN_LIST="fdb-shard-abc-0.fdb-shard-abc-headless.default.svc,fdb-shard-abc-1.fdb-shard-abc-headless.default.svc"
      PRIMARY_HANDOVER_TIMEOUT_SECONDS=15
      state_dir=$(mktemp -d)
      : > "$state_dir/calls"
    }

    cleanup_env() {
      rm -rf "$state_dir"
      unset SERVICE_PORT REDIS_DEFAULT_PASSWORD REDIS_CLI_TLS_CMD CURRENT_POD_NAME CURRENT_SHARD_POD_FQDN_LIST
    }
    BeforeEach 'setup_env'
    AfterEach 'cleanup_env'

    # the commands themselves are mocked; a context says so when it is missing
    timeout_available() {
      return 0
    }

    # the other pod is this primary's replica unless a context says otherwise
    replica_follows() {
      return 0
    }

    # Time stands still unless a context moves it, so no example depends on how
    # fast it runs: a handover that does not complete ends with its last attempt.
    handover_clock() {
      echo 100
    }

    Context "when the timeout command is not available"
      timeout_available() {
        return 1
      }
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n'
      }
      commands_sent() {
        wc -l < "$state_dir/calls" | tr -d ' '
      }

      It "sends nothing it could not bound and lets the pod stop"
        When call handover_primary_before_stop
        The status should be success
        The output should include "the timeout command is not available"
        The result of function commands_sent should equal 0
      End
    End

    # redis_cli_exec runs in a subshell in the script, so the mocks keep their
    # state in files.
    failover_calls() {
      # grep -c exits 1 on a count of zero
      grep -c "cluster failover" "$state_dir/calls" || true
    }

    owned_slots="0-5460"
    cluster_nodes_reply() {
      echo "aaa 10.0.0.1:6379@16379 myself,master - 0 0 1 connected $owned_slots"
      echo "bbb 10.0.0.2:6379@16379 slave aaa 0 0 1 connected"
    }

    Context "when this pod is a replica"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n'
      }

      It "does nothing"
        When call handover_primary_before_stop
        The status should be success
        The output should include "not a primary"
        The result of function failover_calls should equal 0
      End
    End

    Context "when this primary owns no slots"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$3" in
          info) printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          cluster) echo "aaa 10.0.0.1:6379@16379 myself,master - 0 0 1 connected" ;;
        esac
      }

      It "does nothing"
        When call handover_primary_before_stop
        The status should be success
        The output should include "owns no slots"
        The result of function failover_calls should equal 0
      End
    End

    Context "when the shard has no other pod"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$3" in
          info) printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          cluster) cluster_nodes_reply ;;
        esac
      }

      It "does nothing"
        export CURRENT_SHARD_POD_FQDN_LIST="fdb-shard-abc-0.fdb-shard-abc-headless.default.svc"
        When call handover_primary_before_stop
        The status should be success
        The output should include "no other pod"
        The result of function failover_calls should equal 0
      End
    End

    Context "when the replica is in sync"
      # the local node turns into a replica once the failover was requested
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication")
            if grep -q "cluster failover" "$state_dir/calls"; then
              printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n'
            else
              printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n'
            fi
            ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication") printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n' ;;
          fdb-shard-abc-1.*" cluster failover") echo "OK" ;;
        esac
      }

      It "fails over to it and waits until this pod is a replica"
        When call handover_primary_before_stop
        The status should be success
        The output should include "requested a failover to fdb-shard-abc-1.fdb-shard-abc-headless.default.svc: OK"
        The output should include "handover done"
        The result of function failover_calls should equal 1
      End

      It "never sends the failover to itself"
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover done"
        The contents of file "$state_dir/calls" should not include "fdb-shard-abc-0.fdb-shard-abc-headless.default.svc 6379 cluster failover"
      End
    End

    Context "when the pod with this primary's data follows another primary"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          "localhost cluster myid") echo "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ;;
          *"info replication") printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n' ;;
        esac
      }
      replica_follows() {
        echo "$*" >> "$state_dir/follows"
        return 1
      }

      It "does not ask it to take over"
        When call handover_primary_before_stop
        The status should be success
        The output should include "does not name this primary as the node it replicates"
        The output should include "no replica of this shard can take over"
        The result of function failover_calls should equal 0
        The contents of file "$state_dir/follows" should equal "fdb-shard-abc-1.fdb-shard-abc-headless.default.svc aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      End
    End

    Context "when a reply needed to confirm the replica is lost once"
      # the first CLUSTER MYID and the first CLUSTER NODES of the replica get
      # no answer; the real replica_follows is used
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication")
            if grep -q "cluster failover" "$state_dir/calls"; then
              printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n'
            else
              printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n'
            fi
            ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          "localhost cluster myid")
            [ "$(grep -c "localhost 6379 cluster myid" "$state_dir/calls")" -gt 1 ] || return 1
            echo "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
            ;;
          *"info replication") printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n' ;;
          *"cluster nodes")
            [ "$(grep -c "svc 6379 cluster nodes" "$state_dir/calls")" -gt 1 ] || return 1
            echo "bbb 10.0.0.2:6379@16379 myself,slave aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 0 0 1 connected"
            ;;
          *"cluster failover") echo "OK" ;;
        esac
      }
      replica_follows() {
        local nodes master
        if is_empty "$2"; then return 2; fi
        nodes=$(redis_cli_exec "$1" "$service_port" cluster nodes 2>/dev/null) || true
        master=$(echo "$nodes" | awk '$3 ~ /myself/ {print $4; exit}')
        if is_empty "$master"; then return 2; fi
        [ "$master" = "$2" ]
      }

      It "asks again and still hands over"
        When call handover_primary_before_stop
        The status should be success
        The output should include "could not confirm"
        The output should include "handover done"
        The result of function failover_calls should equal 1
      End
    End

    Context "when the replica finishes its sync while the hook waits"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication")
            if grep -q "cluster failover" "$state_dir/calls"; then
              printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n'
            else
              printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n'
            fi
            ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication")
            # syncing for the first three looks, in sync afterwards
            if [ "$(grep -c "fdb-shard-abc-1.* info replication" "$state_dir/calls")" -le 3 ]; then
              printf 'role:slave\nmaster_link_status:down\n'
            else
              printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n'
            fi
            ;;
          fdb-shard-abc-1.*" cluster failover") echo "OK" ;;
        esac
      }

      It "holds the shutdown back, then fails over"
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover done"
        The result of function failover_calls should equal 1
      End
    End

    Context "when the replica's link is up but it is still behind this primary"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication") printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:400\n' ;;
          fdb-shard-abc-1.*" cluster failover") echo "OK" ;;
        esac
      }

      It "does not ask for a failover that would only pause the writes"
        PRIMARY_HANDOVER_TIMEOUT_SECONDS=4
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover did not complete within 4s"
        The result of function failover_calls should equal 0
      End
    End

    Context "when the replica is on another replication history"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication") printf 'role:slave\nmaster_link_status:up\nmaster_replid:old\nslave_repl_offset:9000\n' ;;
          fdb-shard-abc-1.*" cluster failover") echo "OK" ;;
        esac
      }

      It "does not take its offset for a sign that it caught up"
        PRIMARY_HANDOVER_TIMEOUT_SECONDS=3
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover did not complete within 3s"
        The result of function failover_calls should equal 0
      End
    End

    Context "when the replica catches up with the offset while the hook waits"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication")
            if grep -q "cluster failover" "$state_dir/calls"; then
              printf 'role:slave\nmaster_link_status:up\n'
            else
              printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n'
            fi
            ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication")
            if [ "$(grep -c "fdb-shard-abc-1.* info replication" "$state_dir/calls")" -le 2 ]; then
              printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:400\n'
            else
              printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n'
            fi
            ;;
          fdb-shard-abc-1.*" cluster failover") echo "OK" ;;
        esac
      }

      It "fails over then"
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover done"
        The result of function failover_calls should equal 1
      End
    End

    Context "when the replica never gets in sync"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication") printf 'role:slave\nmaster_link_status:down\n' ;;
        esac
      }

      It "gives up after the timeout and lets the pod stop"
        PRIMARY_HANDOVER_TIMEOUT_SECONDS=4
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover did not complete within 4s"
        The result of function failover_calls should equal 0
      End
    End

    Context "when no replica answers"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          *) return 1 ;;
        esac
      }

      It "stops at once instead of waiting for the timeout"
        When call handover_primary_before_stop
        The status should be success
        The output should include "no replica of this shard can take over"
        The result of function failover_calls should equal 0
      End
    End

    Context "when the time runs out before every pod was asked"
      # three other pods; looking at the first of them takes the whole second
      # the handover has. replica_state runs in a subshell, so the clock the
      # test sets is kept in a file.
      handover_clock() {
        cat "$state_dir/clock"
      }
      start_clock() {
        echo 100 > "$state_dir/clock"
      }
      BeforeEach 'start_clock'
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
        esac
      }
      replica_state() {
        echo "$1" >> "$state_dir/asked"
        echo 101 > "$state_dir/clock"
        echo "other"
      }
      asked_pods() {
        wc -l < "$state_dir/asked" | tr -d ' '
      }

      It "stops asking and reports a timeout, not that no replica answered"
        export CURRENT_SHARD_POD_FQDN_LIST="fdb-shard-abc-0.svc,fdb-shard-abc-1.svc,fdb-shard-abc-2.svc,fdb-shard-abc-3.svc"
        PRIMARY_HANDOVER_TIMEOUT_SECONDS=1
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover did not complete within"
        The output should not include "no replica of this shard can take over"
        The result of function asked_pods should equal 1
      End
    End

    Context "when the failover request is refused"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication") printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n' ;;
          fdb-shard-abc-1.*" cluster failover") echo "ERR Master is down or failed, please use CLUSTER FAILOVER FORCE" ;;
        esac
      }

      It "retries until the timeout and never fails the hook"
        PRIMARY_HANDOVER_TIMEOUT_SECONDS=3
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover did not complete within 3s"
        The result of function failover_calls should equal 3
      End
    End

    Context "when a failover was accepted but does not complete"
      redis_cli_exec() {
        echo "$*" >> "$state_dir/calls"
        case "$1 $3 $4" in
          "localhost info replication") printf 'role:master\nmaster_replid:abc\nmaster_repl_offset:1000\n' ;;
          "localhost cluster nodes") cluster_nodes_reply ;;
          fdb-shard-abc-1.*" info replication") printf 'role:slave\nmaster_link_status:up\nmaster_replid:abc\nslave_repl_offset:1000\n' ;;
          fdb-shard-abc-1.*" cluster failover") echo "OK" ;;
        esac
      }

      It "asks again only after the server has abandoned the first attempt"
        PRIMARY_HANDOVER_TIMEOUT_SECONDS=8
        When call handover_primary_before_stop
        The status should be success
        The output should include "handover did not complete within 8s"
        The result of function failover_calls should equal 2
      End
    End
  End
End
