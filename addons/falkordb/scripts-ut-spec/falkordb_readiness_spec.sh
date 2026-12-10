# shellcheck shell=bash
# shellcheck disable=SC2034

if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "falkordb_readiness_spec.sh skip all cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "FalkorDB Readiness Script Tests"
  Include ../scripts/falkordb-readiness.sh
  Include $common_library_file

  init() {
    ut_mode="true"
  }
  BeforeAll "init"

  cleanup() {
    rm -f $common_library_file
  }
  AfterAll 'cleanup'

  setup_env() {
    export SERVICE_PORT="6379"
    export REDIS_DEFAULT_PASSWORD="testpass"
    export REDIS_CLI_TLS_CMD=""
    export READINESS_STATE_DIR
    READINESS_STATE_DIR=$(mktemp -d)
    REPLICA_CATCH_UP_CHECKS=3
  }

  cleanup_env() {
    rm -rf "$READINESS_STATE_DIR"
    unset SERVICE_PORT REDIS_DEFAULT_PASSWORD REDIS_DEFAULT_USER REDIS_CLI_TLS_CMD READINESS_STATE_DIR REPLICATION_MODE
  }

  marker_exists() {
    [ -f "$READINESS_STATE_DIR/falkordb-replica-caught-up" ]
  }

  marker_missing() {
    ! marker_exists
  }

  primary_info() {
    printf '# Server\r\nrun_id:run1\r\n# Replication\r\nrole:master\r\nconnected_slaves:1\r\nmaster_replid:%s\r\nmaster_repl_offset:%s\r\n# Persistence\r\nloading:%s\r\n' "${1:-abc}" "${2:-1000}" "${3:-0}"
  }

  # usage: replica_info <link status> <replication id> <offset> <loading>
  replica_info() {
    printf '# Server\r\nrun_id:run1\r\n# Replication\r\nrole:slave\r\nmaster_host:10.0.0.9\r\nmaster_port:6379\r\nmaster_link_status:%s\r\nslave_repl_offset:%s\r\nmaster_replid:%s\r\n# Persistence\r\nloading:%s\r\n' "$1" "${3:-0}" "${2:-abc}" "${4:-0}"
  }

  Describe "redis_cli()"
    BeforeEach 'setup_env'
    AfterEach 'cleanup_env'

    redis-cli() {
      echo "args=$* auth=${REDISCLI_AUTH:-none}"
    }

    It "passes the password through the environment, not argv"
      When call redis_cli localhost 6379 ping
      The output should equal "args=-h localhost -p 6379 ping auth=testpass"
    End

    It "sends no credentials without a password"
      unset REDIS_DEFAULT_PASSWORD
      When call redis_cli localhost 6379 ping
      The output should equal "args=-h localhost -p 6379 ping auth=none"
    End

    It "names the account the component is configured with"
      export REDIS_DEFAULT_USER="admin"
      When call redis_cli localhost 6379 ping
      The output should equal "args=--user admin -h localhost -p 6379 ping auth=testpass"
    End

    It "names no account without a password"
      export REDIS_DEFAULT_USER="admin"
      unset REDIS_DEFAULT_PASSWORD
      When call redis_cli localhost 6379 ping
      The output should equal "args=-h localhost -p 6379 ping auth=none"
    End

    It "passes the TLS flags through"
      export REDIS_CLI_TLS_CMD="--tls --insecure"
      When call redis_cli localhost 6379 ping
      The output should include "--tls --insecure -h localhost"
    End
  End

  Describe "replication_info_field()"
    It "reads a field and drops the carriage return"
      When call replication_info_field "$(replica_info up abc 42)" slave_repl_offset
      The output should equal "42"
    End

    It "keeps an IPv6 address whole"
      When call replication_info_field "master_host:fd00::1:2" master_host
      The output should equal "fd00::1:2"
    End

    It "does not match a field that only starts with the name"
      When call replication_info_field "master_replid2:zzz" master_replid
      The output should equal ""
    End
  End

  Describe "primary_is_there()"
    Context "when the primary replied"
      primary_port_open() {
        echo "a primary that replied needs no connection test" >&2
        return 1
      }

      It "is there, whatever it replied"
        When call primary_is_there 10.0.0.9 6379 "LOADING Redis is loading the dataset in memory"
        The status should be success
      End
    End

    Context "when the primary did not reply but accepts a connection"
      primary_port_open() {
        [ "$1 $2" = "10.0.0.9 6379" ]
      }

      It "is there"
        When call primary_is_there 10.0.0.9 6379 ""
        The status should be success
      End
    End

    Context "when the primary did not reply and nothing listens"
      primary_port_open() {
        return 1
      }

      It "is gone"
        When call primary_is_there 10.0.0.9 6379 "Could not connect to Redis at 10.0.0.9:6379: Connection refused"
        The status should be failure
      End
    End
  End

  Describe "primary_port_open()"
    It "fails when nothing listens on the port"
      PRIMARY_CONNECT_TIMEOUT_SECONDS=1
      # port 1 on the loopback: nothing listens there
      When call primary_port_open 127.0.0.1 1
      The status should be failure
    End
  End

  Describe "check_ready()"
    BeforeEach 'setup_env'
    AfterEach 'cleanup_env'

    # nothing listens at the primary's address unless a context says so
    primary_port_open() {
      return 1
    }

    # INFO is answered while the server loads, with the role it will have
    Context "when a primary is loading its data"
      redis_cli() {
        primary_info abc 1000 1
      }

      It "is not ready"
        When call check_ready
        The status should be failure
        The stderr should include "falkordb is loading its data"
      End
    End

    Context "when a replica is loading its data"
      redis_cli() {
        replica_info up abc 1000 1
      }

      It "is not ready, even with its link up and after it caught up once"
        echo run1 > "$READINESS_STATE_DIR/falkordb-replica-caught-up"
        When call check_ready
        The status should be failure
        The stderr should include "falkordb is loading its data"
      End

      # a full sync in the same run of the server: the next probe may find the
      # link up again, and must not take the old marker for it
      It "forgets that it had caught up"
        echo run1 > "$READINESS_STATE_DIR/falkordb-replica-caught-up"
        When call check_ready
        The status should be failure
        The stderr should include "falkordb is loading its data"
        Assert marker_missing
      End
    End

    Context "when the reply does not say whether the server is loading"
      redis_cli() {
        printf 'role:master\r\n'
      }

      It "is not ready"
        When call check_ready
        The status should be failure
        The stderr should include "falkordb is loading its data"
      End
    End

    Context "when the role, the loading state and the run id are asked for"
      redis_cli() {
        if [ "$*" != "localhost 6379 info server replication persistence" ]; then
          echo "ERR unexpected command: $*"
          return 0
        fi
        primary_info
      }

      It "reads all three sections in one command"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
      End
    End

    Context "when the server does not answer at all"
      redis_cli() {
        echo "Could not connect to Redis at localhost:6379: Connection refused"
        return 1
      }

      It "is not ready"
        When call check_ready
        The status should be failure
        The stderr should include "Connection refused"
      End
    End

    Context "when the pod is a primary"
      redis_cli() {
        primary_info
      }
      redis_cli_with_timeout() {
        echo "a primary must not probe anything else" >&2
        return 1
      }

      It "is ready"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
      End
    End

    Context "when a custom port is configured"
      redis_cli() {
        if [ "$2" != "16379" ]; then
          echo "WRONG PORT"
          return 0
        fi
        primary_info
      }

      It "uses the configured port"
        export SERVICE_PORT="16379"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
      End
    End

    Context "when the replica has caught up with its primary"
      redis_cli() {
        replica_info up abc 1000
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }

      It "is ready and remembers it"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
        Assert marker_exists
      End
    End

    Context "when the link is up but the replica is still receiving the backlog"
      redis_cli() {
        replica_info up abc 400
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }

      It "is not ready"
        When call check_ready
        The status should be failure
        The stderr should include "has not caught up with its primary 10.0.0.9:6379"
        Assert marker_missing
      End
    End

    Context "when the replica reaches the sampled offset on a later look"
      redis_cli() {
        looks=$(($(cat "$READINESS_STATE_DIR/looks" 2>/dev/null || echo 0) + 1))
        echo "$looks" > "$READINESS_STATE_DIR/looks"
        # the first look is the one check_ready takes itself
        if [ "$looks" -le 2 ]; then
          replica_info up abc 400
        else
          replica_info up abc 1200
        fi
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }

      It "is ready"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
        Assert marker_exists
      End
    End

    Context "when the replica is on another replication history than the primary"
      redis_cli() {
        replica_info up old 5000
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }

      It "is not ready, the offsets do not compare"
        When call check_ready
        The status should be failure
        The stderr should include "has not caught up"
      End
    End

    Context "when the link drops while the replica is being checked"
      redis_cli() {
        looks=$(($(cat "$READINESS_STATE_DIR/looks" 2>/dev/null || echo 0) + 1))
        echo "$looks" > "$READINESS_STATE_DIR/looks"
        if [ "$looks" -le 1 ]; then
          replica_info up abc 400
        else
          replica_info down abc 400
        fi
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }

      It "is not ready"
        When call check_ready
        The status should be failure
        The stderr should include "has not caught up"
      End
    End

    Context "when the replica caught up once since the server started"
      redis_cli() {
        replica_info up abc 400
      }
      redis_cli_with_timeout() {
        echo "a replica that caught up once must not sample its primary again" >&2
        return 1
      }

      It "stays ready while it is a little behind under load"
        echo run1 > "$READINESS_STATE_DIR/falkordb-replica-caught-up"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
      End
    End

    Context "when the link is back up after it was seen down, with a backlog still to receive"
      redis_cli() {
        if [ -f "$READINESS_STATE_DIR/link-is-back" ]; then
          replica_info up abc 400
        else
          replica_info down abc 400
        fi
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }
      primary_port_open() {
        return 0
      }
      link_drops_then_returns() {
        echo run1 > "$READINESS_STATE_DIR/falkordb-replica-caught-up"
        check_ready >/dev/null 2>&1
        touch "$READINESS_STATE_DIR/link-is-back"
        check_ready
      }

      It "is not ready on the strength of the earlier catch-up"
        When call link_drops_then_returns
        The status should be failure
        The stderr should include "has not caught up with its primary"
      End
    End

    Context "when a primary that caught up as a replica earlier answers"
      redis_cli() {
        primary_info
      }

      It "is ready and forgets the earlier catch-up"
        echo run1 > "$READINESS_STATE_DIR/falkordb-replica-caught-up"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
        Assert marker_missing
      End
    End

    Context "when the marker was left by an earlier run of the server"
      redis_cli() {
        replica_info up abc 400
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }

      It "has to catch up again"
        echo "an-earlier-run" > "$READINESS_STATE_DIR/falkordb-replica-caught-up"
        When call check_ready
        The status should be failure
        The stderr should include "has not caught up with its primary"
      End
    End

    Context "when the replica caught up"
      redis_cli() {
        replica_info up abc 1000
      }
      redis_cli_with_timeout() {
        primary_info abc 1000
      }
      marker_content() {
        cat "$READINESS_STATE_DIR/falkordb-replica-caught-up"
      }

      It "remembers it under the run id of the server"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready"
        The result of function marker_content should equal "run1"
      End
    End

    Context "when the link is up and the primary's offset cannot be read"
      redis_cli() {
        replica_info up abc 1000
      }
      redis_cli_with_timeout() {
        echo "NOPERM this user has no permissions to run the 'info' command"
      }

      It "is not ready, the primary is there"
        When call check_ready
        The status should be failure
        The stderr should include "could not read the offset of the primary"
      End
    End

    Context "when the link still shows up but the primary does not answer"
      redis_cli() {
        replica_info up abc 1000
      }
      redis_cli_with_timeout() {
        return 124
      }

      It "is ready, and does not remember it as caught up"
        When call check_ready
        The status should be success
        The output should include "is unreachable, reporting ready"
        Assert marker_missing
      End
    End

    Context "when the link is up and the primary is too busy to be sampled"
      redis_cli() {
        replica_info up abc 400
      }
      redis_cli_with_timeout() {
        return 124
      }
      primary_port_open() {
        return 0
      }

      It "is not ready: the offset was never compared"
        When call check_ready
        The status should be failure
        The stderr should include "could not read the offset of the primary 10.0.0.9:6379: no reply in time"
        Assert marker_missing
      End
    End

    Context "when the link is down and the primary is too busy to answer"
      redis_cli() {
        replica_info down abc 0
      }
      redis_cli_with_timeout() {
        return 124
      }
      primary_port_open() {
        return 0
      }

      It "is not ready: a busy primary is not a primary that is gone"
        When call check_ready
        The status should be failure
        The stderr should include "replica is not in sync with its primary 10.0.0.9:6379"
      End
    End

    Context "when the replica is syncing from a primary that answers"
      redis_cli() {
        replica_info down abc 0
      }
      redis_cli_with_timeout() {
        echo "PONG"
      }

      It "is not ready"
        When call check_ready
        The status should be failure
        The stderr should include "replica is not in sync with its primary 10.0.0.9:6379"
      End

      It "is not ready even after it caught up once, and has to catch up again"
        echo run1 > "$READINESS_STATE_DIR/falkordb-replica-caught-up"
        When call check_ready
        The status should be failure
        The stderr should include "replica is not in sync"
        Assert marker_missing
      End
    End

    Context "when the link is down and the primary is loading"
      redis_cli() {
        replica_info down abc 0
      }
      redis_cli_with_timeout() {
        echo "LOADING Redis is loading the dataset in memory"
        return 1
      }

      It "is not ready, the primary is there"
        When call check_ready
        The status should be failure
        The stderr should include "replica is not in sync"
      End
    End

    Context "when REPLICATION_MODE is follower and the source answers but the link is down"
      redis_cli() {
        replica_info down abc 0
      }
      redis_cli_with_timeout() {
        echo "a pod that follows an outside primary must not be held back by it" >&2
        echo "PONG"
      }

      It "is ready as soon as the server answers"
        export REPLICATION_MODE="follower"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready (REPLICATION_MODE is follower)"
        The stderr should equal ""
      End
    End

    Context "when REPLICATION_MODE is fenced"
      redis_cli() {
        replica_info down abc 0
      }

      It "is ready as soon as the server answers"
        export REPLICATION_MODE="fenced"
        When call check_ready
        The status should be success
        The output should include "FalkorDB is ready (REPLICATION_MODE is fenced)"
      End
    End

    Context "when REPLICATION_MODE is set and the server is loading"
      redis_cli() {
        replica_info down abc 0 1
      }

      It "is still not ready"
        export REPLICATION_MODE="follower"
        When call check_ready
        The status should be failure
        The stderr should include "falkordb is loading its data"
      End
    End

    Context "when the link is down and the primary is unreachable"
      redis_cli() {
        replica_info down abc 0
      }
      redis_cli_with_timeout() {
        echo "Could not connect to Redis at 10.0.0.9:6379: Connection refused"
        return 1
      }

      It "is ready, so that the next pod of the shard is created"
        When call check_ready
        The status should be success
        The output should include "primary 10.0.0.9:6379 is unreachable, reporting ready"
      End
    End

    Context "when the probe of the primary times out"
      redis_cli() {
        replica_info down abc 0
      }
      redis_cli_with_timeout() {
        return 124
      }

      It "treats the primary as unreachable"
        When call check_ready
        The status should be success
        The output should include "is unreachable, reporting ready"
      End
    End
  End
End
