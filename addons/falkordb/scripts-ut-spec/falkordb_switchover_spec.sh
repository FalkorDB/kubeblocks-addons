# shellcheck shell=bash
# shellcheck disable=SC2034

if ! validate_shell_type_and_version "bash" 4 &>/dev/null; then
  echo "redis_switchover_spec.sh skip all cases because dependency bash version 4 or higher is not installed."
  exit 0
fi

source ./utils.sh

# The scripts read these at Include time; the examples expect the defaults, so a
# value set in the runner's environment must not reach them.
unset SENTINEL_QUORUM SENTINEL_DOWN_AFTER_MILLISECONDS SENTINEL_FAILOVER_TIMEOUT SENTINEL_PARALLEL_SYNCS

common_library_file="./common.sh"
generate_common_library $common_library_file

Describe "FalkorDB Switchover Script Tests"
  Include ../scripts/falkordb-switchover.sh
  Include $common_library_file

  init() {
    ut_mode="true"
  }
  BeforeAll "init"

  # timeout is an external command, so it could not run the redis-cli stubs
  timeout() { shift; "$@"; }

  # A fake clock that sleeping moves on, so the waits measured against the
  # write pause end at once. sleep takes seconds, with decimals.
  fake_now_ms=1000000000
  now_ms() { echo "$fake_now_ms"; }
  sleep_when_ut_mode_false() {
    local whole="${1%%.*}" frac=0
    [[ "$1" == *.* ]] && frac="${1#*.}000" && frac="${frac:0:3}"
    fake_now_ms=$((fake_now_ms + ${whole:-0} * 1000 + 10#$frac))
  }

  cleanup() {
    rm -f $common_library_file
  }
  AfterAll 'cleanup'

  Describe "Environment Check Tests"
    Context "check_environment_exist()"
      It "should fail when no required variables are set"
        unset SENTINEL_POD_FQDN_LIST REDIS_POD_FQDN_LIST REDIS_COMPONENT_NAME KB_SWITCHOVER_ROLE
        export COMPONENT_REPLICAS="2"
        When call check_environment_exist
        The status should be failure
        The stderr should include "Required environment variable SENTINEL_POD_FQDN_LIST is not set"
        The stdout should equal ""
      End

      It "should succeed with all required variables"
        export SENTINEL_POD_FQDN_LIST="sentinel1,sentinel2"
        export REDIS_POD_FQDN_LIST="redis1,redis2"
        export REDIS_COMPONENT_NAME="redis"
        export KB_SWITCHOVER_ROLE="primary"
        export COMPONENT_REPLICAS="2"
        When call check_environment_exist
        The status should be success
        The stdout should equal ""
        The stderr should equal ""
      End

      It "has nothing to switch over in a deployment that follows a primary outside it"
        export SENTINEL_POD_FQDN_LIST="sentinel1,sentinel2"
        export REDIS_POD_FQDN_LIST="redis1,redis2"
        export REDIS_COMPONENT_NAME="redis"
        # KubeBlocks calls it on the pod that holds the primary role
        export KB_SWITCHOVER_ROLE="primary"
        export COMPONENT_REPLICAS="2"
        export REPLICATION_MODE="fenced"
        When run check_environment_exist
        The status should be success
        The stdout should include "REPLICATION_MODE is fenced"
        The stderr should equal ""
      End

#      It "should exit early when role is not primary"
#        export SENTINEL_POD_FQDN_LIST="sentinel1,sentinel2"
#        export REDIS_POD_FQDN_LIST="redis1,redis2"
#        export REDIS_COMPONENT_NAME="redis"
#        export KB_SWITCHOVER_ROLE="secondary"
#        When call check_environment_exist
#        The status should be success
#        The stdout should include "switchover not triggered for primary, nothing to do"
#        The stderr should equal ""
#      End
    End
  End

  Describe "FalkorDB Operation Tests"
    Context "check_redis_role()"
      setup() {
        export REDIS_DEFAULT_PASSWORD="password123"
      }
      Before 'setup'

      cleanup() {
        unset REDIS_DEFAULT_PASSWORD
      }
      After 'cleanup'

      It "should identify primary role"
        redis-cli() {
          echo "# Replication
role:master
connected_slaves:2"
        }
        When call check_redis_role "localhost" "6379"
        The status should be success
        The output should equal "primary"
        The stderr should equal ""
      End

      It "should identify secondary role"
        redis-cli() {
          echo "# Replication
role:slave
master_host:redis-master"
        }
        When call check_redis_role "localhost" "6379"
        The status should be success
        The output should equal "secondary"
        The stderr should equal ""
      End

      It "should handle redis-cli failure"
        redis-cli() {
          return 1
        }
        When call check_redis_role "localhost" "6379"
        The status should be failure
        The stderr should include "Failed to get role info from localhost"
        The output should equal ""
      End

      It "should handle empty response"
        redis-cli() {
          echo ""
        }
        When call check_redis_role "localhost" "6379"
        The status should be failure
        The output should equal "unknown"
      End
    End

    Context "check_redis_kernel_status()"
      setup() {
        export REDIS_POD_FQDN_LIST="redis1,redis2,redis3"
        export SERVICE_PORT="6379"
      }
      Before 'setup'

      cleanup() {
        unset REDIS_POD_FQDN_LIST
        unset SERVICE_PORT
      }
      After 'cleanup'

      It "should detect single primary correctly"
        check_redis_role() {
          case "$1" in
            "redis1") echo "primary" ;;
            *) echo "secondary" ;;
          esac
        }
        When call check_redis_kernel_status
        The status should be success
        The output should equal "redis1"
        The stderr should equal ""
      End

      It "should fail when multiple primaries detected"
        check_redis_role() {
          echo "primary"
        }
        When call check_redis_kernel_status
        The status should be failure
        The stderr should include "Multiple primaries detected"
        The stdout should equal ""
      End

      It "should fail when no primary found"
        check_redis_role() {
          echo "secondary"
        }
        When call check_redis_kernel_status
        The status should be failure
        The stderr should include "No primary found"
        The stdout should equal ""
      End
    End

    Context "execute_sub_command()"
      It "should succeed with OK response"
        redis-cli() {
          echo "OK"
        }
        When call execute_sub_command "localhost" "6379" "password" "PING"
        The status should be success
        The stdout should include "Command executed successfully"
        The stderr should equal ""
      End

      It "should fail with non-OK response"
        redis-cli() {
          echo "ERROR"
        }
        When call execute_sub_command "localhost" "6379" "password" "PING"
        The status should be failure
        The stderr should include "Command failed"
        The stdout should include "ERROR"
      End

      It "should fail when redis-cli fails"
        redis-cli() {
          return 1
        }
        When call execute_sub_command "localhost" "6379" "password" "PING"
        The status should be failure
        The stderr should include "Command failed"
        The stdout should include "execute_sub_command output:"
      End
    End

    Context "execute_sentinel_failover()"
      setup() {
        export SENTINEL_POD_FQDN_LIST="sentinel1,sentinel2"
        export SENTINEL_SERVICE_PORT="26379"
        export SENTINEL_PASSWORD="sentinel_pass"
      }
      Before 'setup'

      cleanup() {
        unset SENTINEL_POD_FQDN_LIST
        unset SENTINEL_SERVICE_PORT
        unset SENTINEL_PASSWORD
      }
      After 'cleanup'

      It "should succeed with first sentinel"
        execute_sub_command() {
          echo "OK"
          return 0
        }
        When call execute_sentinel_failover "redis"
        The status should be success
        The stdout should include "Sentinel failover started with sentinel1"
        The stderr should equal ""
      End

      It "tries each sentinel once, with no retry delays"
        cmd_log="./failover-cmds"
        execute_sub_command() { echo "$1: $4" >> "$cmd_log"; [ "$1" = "sentinel2" ]; }
        logged_commands() {
          : > "$cmd_log"
          execute_sentinel_failover "redis" >/dev/null
          cat "$cmd_log"
          rm -f "$cmd_log"
        }
        When call logged_commands
        The line 1 of stdout should eq "sentinel1: SENTINEL FAILOVER redis"
        The line 2 of stdout should eq "sentinel2: SENTINEL FAILOVER redis"
        The lines of stdout should eq 2
      End

      It "should fail when all sentinels fail"
        execute_sub_command() {
          return 1
        }
        call_func_with_retry() {
          return 1
        }
        When call execute_sentinel_failover "redis"
        The status should be failure
        The stderr should include "All Sentinel failover attempts failed"
      End
    End
  End

  Describe "Switchover Tests"
    setup() {
      export REDIS_DEFAULT_PASSWORD="redis_pass"
      export SENTINEL_POD_FQDN_LIST="sentinel1,sentinel2"
      export REDIS_POD_FQDN_LIST="redis1,redis2,redis3"
      export KB_SWITCHOVER_CANDIDATE_FQDN="redis2"
      export REDIS_COMPONENT_NAME="redis"
      export SERVICE_PORT="6379"
      export KB_SWITCHOVER_ROLE="primary"
      export SENTINEL_SERVICE_PORT="26379"
      export SENTINEL_PASSWORD="sentinel_pass"
      export COMPONENT_REPLICAS="2"
      MOCK_RESPONSES=()
      RESPONSE_INDEX=0
      redis_template_conf="${SHELLSPEC_TMPBASE:-/tmp}/switchover-redis.conf"
      redis_extra_conf="${SHELLSPEC_TMPBASE:-/tmp}/switchover-extra-redis.conf"
      switchover_lock_file="${SHELLSPEC_TMPBASE:-/tmp}/switchover.lock"
      rm -f "$redis_template_conf" "$redis_extra_conf" "$switchover_lock_file" \
        "$switchover_lock_file.held" "$switchover_lock_file.released"
      priority_unread_pods=()
    }
    Before 'setup'

    cleanup() {
      rm -f "$redis_template_conf" "$redis_extra_conf" "$switchover_lock_file" \
        "$switchover_lock_file.held" "$switchover_lock_file.released"
      unset REDIS_DEFAULT_PASSWORD
      unset SENTINEL_POD_FQDN_LIST
      unset REDIS_POD_FQDN_LIST
      unset KB_SWITCHOVER_CANDIDATE_FQDN
      unset KB_SWITCHOVER_CURRENT_NAME
      unset REDIS_COMPONENT_NAME
      unset SERVICE_PORT
      unset KB_SWITCHOVER_ROLE
      unset SENTINEL_SERVICE_PORT
      unset SENTINEL_PASSWORD
      unset MOCK_RESPONSES
      unset RESPONSE_INDEX
      unset COMPONENT_REPLICAS
    }
    After 'cleanup'

    Context "replicas_caught_up()"
      # REDIS_POD_FQDN_LIST is redis1,redis2,redis3; redis1 is the primary.
      # replica_info holds each replica's INFO replication, "" for unreachable.
      redis_config_get() {
        case "$1" in
          redis1) printf 'role:master\r\nmaster_repl_offset:500\r\n' ;;
          redis2) [ -n "$redis2_info" ] || return 1; printf '%b' "$redis2_info" ;;
          redis3) [ -n "$redis3_info" ] || return 1; printf '%b' "$redis3_info" ;;
        esac
      }
      caught='role:slave\r\nmaster_host:redis1\r\nmaster_port:6379\r\nmaster_link_status:up\r\nslave_repl_offset:500\r\n'

      It "succeeds when every replica has applied the primary's offset"
        redis2_info="$caught"; redis3_info="$caught"
        When call replicas_caught_up "redis1" ""
        The status should be success
      End

      It "fails while a replica still syncs, though the primary would not list it as online"
        redis2_info="$caught"; redis3_info='role:slave\r\nmaster_host:redis1\r\nmaster_port:6379\r\nmaster_link_status:down\r\nslave_repl_offset:0\r\n'
        When call replicas_caught_up "redis1" ""
        The status should be failure
        The stderr should include "replica redis3 is at offset 0 of 500 (link down)"
      End

      It "fails while a replica is behind"
        redis2_info='role:slave\r\nmaster_host:redis1\r\nmaster_port:6379\r\nmaster_link_status:up\r\nslave_repl_offset:480\r\n'; redis3_info="$caught"
        When call replicas_caught_up "redis1" ""
        The status should be failure
        The stderr should include "replica redis2 is at offset 480 of 500"
      End

      It "skips a replica that cannot be reached"
        redis2_info="$caught"; redis3_info=""
        When call replicas_caught_up "redis1" ""
        The status should be success
        The stdout should include "replica redis3 cannot be reached, skipping it"
      End

      It "fails when the candidate cannot be reached"
        redis2_info="$caught"; redis3_info=""
        When call replicas_caught_up "redis1" "redis3"
        The status should be failure
        The stderr should include "the candidate redis3 cannot be reached"
      End

      It "succeeds with a caught-up candidate"
        redis2_info="$caught"; redis3_info="$caught"
        When call replicas_caught_up "redis1" "redis3"
        The status should be success
      End

      It "fails when no replica can be reached"
        redis2_info=""; redis3_info=""
        When call replicas_caught_up "redis1" ""
        The status should be failure
        The stdout should include "skipping it"
        The stderr should include "redis1 has no replica that caught up"
      End

      It "fails when a replica follows another master, whatever its offset"
        redis2_info="$caught"; redis3_info='role:slave\r\nmaster_host:redis2\r\nmaster_port:6379\r\nmaster_link_status:up\r\nslave_repl_offset:900\r\n'
        When call replicas_caught_up "redis1" "" "redis1 6379"
        The status should be failure
        The stderr should include "replica redis3 follows redis2:6379, not redis1"
      End

      It "accepts a replica that follows the address sentinel has for the primary"
        # behind a load balancer the replicas follow its address, not the pod's name
        lb='role:slave\r\nmaster_host:lb-0.example.com\r\nmaster_port:6379\r\nmaster_link_status:up\r\nslave_repl_offset:500\r\n'
        redis2_info="$lb"; redis3_info="$lb"
        When call replicas_caught_up "redis1" "" "lb-0.example.com 6379"
        The status should be success
      End

      It "fails when another pod runs as a master"
        redis2_info="$caught"; redis3_info='role:master\r\nmaster_repl_offset:900\r\n'
        When call replicas_caught_up "redis1" ""
        The status should be failure
        The stderr should include "redis3 is not a replica (role: master)"
      End
    End

    Context "wait_for_sentinel_to_switch_master()"
      It "returns the first primary that differs from the initial one"
        # sentinel1 still names the old primary, sentinel2 has switched
        get_sentinel_master_addr() { if [ "$1" = sentinel2 ]; then echo "redis2 6379"; else echo "redis1 6379"; fi; }
        check_redis_role() { echo "primary"; }
        check_new_primary() {
          wait_for_sentinel_to_switch_master "redis1 6379" && echo "new=$new_primary_host:$new_primary_port"
        }
        When call check_new_primary
        The status should be success
        The stdout should include "new=redis2:6379"
      End

      It "skips a primary a lagging sentinel names that is a replica now"
        # sentinel1 lags and names an earlier primary, sentinel2 the new one
        get_sentinel_master_addr() { if [ "$1" = sentinel2 ]; then echo "redis2 6379"; else echo "redis3 6379"; fi; }
        check_redis_role() { if [ "$1" = "redis2" ]; then echo "primary"; else echo "secondary"; fi; }
        check_new_primary() {
          wait_for_sentinel_to_switch_master "redis1 6379" && echo "new=$new_primary_host:$new_primary_port"
        }
        When call check_new_primary
        The status should be success
        The stdout should include "redis3 6379 as the primary, but it does not run as one"
        The stdout should include "new=redis2:6379"
      End

      It "returns 2 when the failover ended without switching"
        get_sentinel_master_addr() { echo "redis1 6379"; }
        sentinel_may_be_failing_over() { return 1; }
        When call wait_for_sentinel_to_switch_master "redis1 6379"
        The status should eq 2
        The stderr should include "sentinel is no longer failing over and still reports redis1 6379"
      End

      It "returns 1 when the failover is still running at the deadline"
        get_sentinel_master_addr() { echo "redis1 6379"; }
        sentinel_may_be_failing_over() { return 0; }
        check_deadline() {
          local until_ms=$((fake_now_ms + 500)) rc=0
          wait_for_sentinel_to_switch_master "redis1 6379" "$until_ms" || rc=$?
          echo "rc=$rc at +$((fake_now_ms - until_ms + 500))ms"
        }
        When call check_deadline
        The stdout should eq "rc=1 at +500ms"
      End

      It "takes a switch that happens just as the failover ends"
        # no sentinel has switched at the first look; by the second, after the
        # failover has ended, they have
        switched=""
        get_sentinel_master_addr() { if [ -n "$switched" ]; then echo "redis2 6379"; else echo "redis1 6379"; fi; }
        check_redis_role() { echo "primary"; }
        sentinel_may_be_failing_over() { switched=true; return 1; }
        check_new_primary() {
          wait_for_sentinel_to_switch_master "redis1 6379" && echo "new=$new_primary_host:$new_primary_port"
        }
        When call check_new_primary
        The stdout should include "new=redis2:6379"
      End

      It "does not wait for a slow sentinel when another has switched"
        # sentinel1 takes 3 s to answer, sentinel2 answers at once
        get_sentinel_master_addr() {
          if [ "$1" = sentinel1 ]; then sleep 3; echo "redis1 6379"; else echo "redis2 6379"; fi
        }
        check_redis_role() { echo "primary"; }
        # the real clock in ms, as the scripts read it: now_ms is the spec's fake one
        real_ms() {
          if [ -n "${EPOCHREALTIME:-}" ]; then local t="${EPOCHREALTIME/[.,]/}"; echo $((t / 1000)); else date +%s%3N; fi
        }
        timed() {
          local started elapsed
          started=$(real_ms)
          sentinel_reports_new_primary "redis1 6379" >/dev/null || return 1
          elapsed=$(( $(real_ms) - started ))
          echo "switched to $new_primary_host"
          # well short of sentinel1's 3 s, with room for a slow CI runner
          [ "$elapsed" -lt 2000 ] || echo "took ${elapsed}ms"
        }
        When call timed
        The stdout should eq "switched to redis2"
      End
    End

    Context "get_sentinel_down_after_ms()"
      It "prints the down-after-milliseconds the first sentinel that answers has"
        redis_config_get() { [ "$1" = "sentinel2" ] && printf '%s\r\n' name redis flags master down-after-milliseconds 5000; }
        When call get_sentinel_down_after_ms
        The output should eq "5000"
      End

      # SENTINEL SET takes larger values; one would wrap the deadlines
      It "caps a failover-timeout above 2^31-1"
        redis_config_get() { printf '%s\r\n' name redis failover-timeout 99999999999999999999; }
        When call get_sentinel_failover_timeout_ms
        The output should eq "2147483647"
      End

      It "reads the failover-timeout the first sentinel that answers has"
        redis_config_get() { [ "$1" = "sentinel2" ] && printf '%s\r\n' name redis failover-timeout 120000; }
        When call get_sentinel_failover_timeout_ms
        The output should eq "120000"
      End

      It "falls back to the registered failover-timeout when no sentinel can be asked"
        redis_config_get() { return 1; }
        When call get_sentinel_failover_timeout_ms
        The output should eq "60000"
      End

      It "falls back to 30000 when no sentinel can be asked"
        redis_config_get() { return 1; }
        When call get_sentinel_down_after_ms
        The output should eq "30000"
      End

      It "falls back to SENTINEL_DOWN_AFTER_MILLISECONDS when it is set"
        When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=12000; __SOURCED__=1; source ../scripts/falkordb-switchover.sh; echo "$default_down_after_ms"'
        The output should eq "12000"
      End

      It "ignores a SENTINEL_DOWN_AFTER_MILLISECONDS that is not a positive integer"
        When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=abc; __SOURCED__=1; source ../scripts/falkordb-switchover.sh; echo "$default_down_after_ms"'
        The output should eq "30000"
      End

      It "watches a failover for sentinel's default failover-timeout, 60 s, and 15 s more"
        When run "$BASH" -c 'unset SENTINEL_FAILOVER_TIMEOUT; __SOURCED__=1; source ../scripts/falkordb-switchover.sh; echo "$failover_watch_seconds $switchover_lock_wait_seconds"'
        The output should eq "75 625"
      End

      It "watches a failover for SENTINEL_FAILOVER_TIMEOUT and 15 s more, and waits longer for the lock"
        When run "$BASH" -c 'export SENTINEL_FAILOVER_TIMEOUT=180000; __SOURCED__=1; source ../scripts/falkordb-switchover.sh; echo "$failover_watch_seconds $switchover_lock_wait_seconds"'
        The output should eq "195 745"
      End

      # lock_switchover sizes the wait from the values sentinel has: the run
      # that holds the lock pauses and watches for those, not for the env
      It "sizes the lock wait from a down-after-milliseconds and a failover-timeout"
        When call switchover_lock_wait_for 120000 300000
        # 520 s, 120 s of pause, 300 s and 15 s of watch
        The output should eq "955"
      End

      It "ignores a SENTINEL_FAILOVER_TIMEOUT that is not a positive integer"
        When run "$BASH" -c 'export SENTINEL_FAILOVER_TIMEOUT=-1; __SOURCED__=1; source ../scripts/falkordb-switchover.sh; echo "$failover_watch_seconds"'
        The output should eq "75"
      End

      It "ignores a SENTINEL_DOWN_AFTER_MILLISECONDS above 2^31-1"
        When run "$BASH" -c 'export SENTINEL_DOWN_AFTER_MILLISECONDS=2147483648; __SOURCED__=1; source ../scripts/falkordb-switchover.sh; echo "$default_down_after_ms"'
        The output should eq "30000"
      End
    End

    Context "sentinel_may_be_failing_over()"
      It "is true while a sentinel marks the failover in progress"
        redis_config_get() { if [ "$1" = "sentinel2" ]; then printf '%s\n' name redis flags "master,failover_in_progress"; else printf '%s\n' name redis flags master; fi; }
        When call sentinel_may_be_failing_over
        The status should be success
      End

      It "is true when a sentinel cannot be asked"
        redis_config_get() { [ "$1" = "sentinel1" ] && printf '%s\n' name redis flags master; }
        When call sentinel_may_be_failing_over
        The status should be success
      End

      It "is false when every sentinel answers without a failover"
        redis_config_get() { printf '%s\n' name redis flags master; }
        When call sentinel_may_be_failing_over
        The status should be failure
      End
    End

    Context "failover_with_writes_paused()"
      # records every command sent to a pod, in order
      execute_sub_command() { echo "cmd $1: $4"; return 0; }
      call_func_with_retry() { shift 2; "$@"; }
      get_sentinel_master_addr() {
        if [ -n "$failover_started" ]; then echo "redis2 6379"; else echo "redis1 6379"; fi
      }
      execute_sentinel_failover() { failover_started=true; echo "failover"; return 0; }
      replicas_caught_up() { return 0; }
      get_sentinel_down_after_ms() { echo 5000; }
      get_sentinel_failover_timeout_ms() { echo 60000; }
      # the old primary turns into a replica, the new one runs as a master
      check_redis_role() { if [ "$1" = "redis2" ]; then echo "primary"; else echo "secondary"; fi; }

      It "pauses writes, fails over, demotes the old primary and only then unpauses"
        failover_started=""
        When call failover_with_writes_paused "redis1"
        The status should be success
        The line 1 of stdout should eq "cmd redis1: CLIENT PAUSE 5000 WRITE"
        The line 3 of stdout should eq "failover"
        The stdout should include "cmd redis1: REPLICAOF redis2 6379"
        The stdout should include "redis1 is now a replica of redis2:6379"
        The output should match pattern "*REPLICAOF redis2 6379*cmd redis1: CLIENT UNPAUSE*"
      End

      It "unpauses and does not fail over when the replicas do not catch up"
        failover_started=""
        replicas_caught_up() { return 1; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should include "cmd redis1: CLIENT UNPAUSE"
        The stdout should not include "failover"
        The stderr should include "did not catch up"
      End

      It "unpauses without demoting when the failover ends without switching"
        failover_started=""
        execute_sentinel_failover() { return 0; }
        sentinel_may_be_failing_over() { return 1; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should include "cmd redis1: CLIENT UNPAUSE"
        The stdout should not include "REPLICAOF"
        The stderr should include "sentinel is no longer failing over and still reports redis1 6379"
      End

      It "watches on without the pause when sentinel has not switched by its end"
        failover_started=""
        execute_sentinel_failover() { return 0; }
        wait_for_sentinel_to_switch_master() { return 1; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should not include "CLIENT UNPAUSE"
        The stdout should not include "REPLICAOF"
        The stderr should include "sentinel has not switched within the 5000 ms writes may stay paused"
        The stderr should include "still failing over from redis1 6379 after another 75s"
      End

      It "watches past the pause only once it has run out, then demotes at once"
        failover_started=""
        waits_file="./switch-waits"
        : > "$waits_file"
        # Each wait logs its deadline and the time it starts. The first, under
        # the pause, runs to its deadline without a switch; the second sees it.
        wait_for_sentinel_to_switch_master() {
          echo "$2 $fake_now_ms" >> "$waits_file"
          if [ "$(wc -l < "$waits_file")" -eq 1 ]; then
            fake_now_ms=$2
            return 1
          fi
          new_primary_host=redis2; new_primary_port=6379
        }
        handed_over() {
          local started=$fake_now_ms rc=0
          failover_with_writes_paused "redis1" >/dev/null 2>&1 || rc=$?
          echo "rc=$rc"
          while read -r until at; do echo "until +$((until - started)) at +$((at - started))"; done < "$waits_file"
          rm -f "$waits_file"
        }
        When call handed_over
        The line 1 of stdout should eq "rc=0"
        # under the pause, until it ends 5000 ms after it began
        The line 2 of stdout should eq "until +5000 at +0"
        # then without it, from the pause's end, for failover-timeout and 15 s
        The line 3 of stdout should eq "until +80000 at +5000"
      End

      # A sentinel that does not answer must not hold the watch up once the
      # pause has run out, while the old primary takes writes again.
      It "reads the failover-timeout before it pauses writes"
        failover_started=""
        order_file="./switch-order"
        : > "$order_file"
        get_sentinel_failover_timeout_ms() { echo "read failover-timeout" >> "$order_file"; echo 60000; }
        execute_sub_command() { echo "cmd $1: $4" >> "$order_file"; return 0; }
        ordered() { failover_with_writes_paused "redis1" >/dev/null 2>&1; sed -n 1,2p "$order_file"; rm -f "$order_file"; }
        When call ordered
        The line 1 of output should eq "read failover-timeout"
        The line 2 of output should eq "cmd redis1: CLIENT PAUSE 5000 WRITE"
      End

      It "watches a failover that outlasts the pause for the failover-timeout sentinel has"
        get_sentinel_failover_timeout_ms() { echo 120000; }
        failover_started=""
        waits_file="./switch-waits"
        : > "$waits_file"
        # sentinel switches only once the pause has run out
        wait_for_sentinel_to_switch_master() {
          echo "$2 $fake_now_ms" >> "$waits_file"
          if [ -z "$3" ]; then fake_now_ms=$2; return 1; fi
          new_primary_host=redis2; new_primary_port=6379; return 0
        }
        watched() {
          local started=$fake_now_ms
          failover_with_writes_paused "redis1" >/dev/null 2>&1
          sed -n 2p "$waits_file" | { read -r until at; echo "until +$((until - started)) at +$((at - started))"; }
          rm -f "$waits_file"
        }
        When call watched
        # 5000 ms of pause, then 120 s and 15 s more
        The output should eq "until +140000 at +5000"
      End

      It "does not fail over when the replica scan outlasts the pause"
        failover_started=""
        # the scan passes, but only after the pause has run out
        replicas_caught_up() { fake_now_ms=$((fake_now_ms + 6000)); return 0; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should not include "failover"
        The stdout should include "cmd redis1: CLIENT UNPAUSE"
        The stderr should include "did not catch up within 5000 ms"
      End

      # 30 s only bounds the pause: it ends once the old primary is demoted,
      # so a normal switchover pauses writes no longer than with 5 s.
      It "ends a 30 s pause as soon as the old primary is demoted"
        failover_started=""
        get_sentinel_down_after_ms() { echo 30000; }
        sentinel_may_be_failing_over() { return 0; }
        # sentinel reports the new primary 2 s after the failover was asked for
        execute_sentinel_failover() { failover_started=$fake_now_ms; echo "failover"; return 0; }
        get_sentinel_master_addr() {
          if [ -n "$failover_started" ] && [ "$fake_now_ms" -ge $((failover_started + 2000)) ]; then echo "redis2 6379"; else echo "redis1 6379"; fi
        }
        execute_sub_command() {
          case "$4" in
            "CLIENT PAUSE"*) paused_at=$fake_now_ms ;;
            "CLIENT UNPAUSE") echo "unpaused after $((fake_now_ms - paused_at)) ms" ;;
          esac
          echo "cmd $1: $4"
          return 0
        }
        When call failover_with_writes_paused "redis1"
        The status should be success
        The line 1 of stdout should eq "cmd redis1: CLIENT PAUSE 30000 WRITE"
        The stdout should match pattern "*unpaused after 2??? ms*"
        The stderr should not include "has not switched"
      End

      It "pauses writes for the down-after-milliseconds sentinel has"
        failover_started=""
        get_sentinel_down_after_ms() { echo 3000; }
        When call failover_with_writes_paused "redis1"
        The status should be success
        The line 1 of stdout should eq "cmd redis1: CLIENT PAUSE 3000 WRITE"
        The stdout should include "writes paused on redis1 for 3000 ms"
      End

      It "does not switch over while the sentinels disagree on the primary"
        failover_started=""
        get_sentinel_master_addr() { if [ "$1" = sentinel2 ]; then echo "redis3 6379"; else echo "redis1 6379"; fi; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should not include "CLIENT PAUSE"
        The stderr should include "the sentinels disagree on the primary (redis1 6379,redis3 6379)"
      End

      It "checks the candidate has caught up"
        failover_started=""
        KB_SWITCHOVER_CANDIDATE_FQDN="redis3"
        replicas_caught_up() { echo "caught-up check for candidate [$2]"; }
        When call failover_with_writes_paused "redis1"
        The status should be success
        The stdout should include "caught-up check for candidate [redis3]"
        unset KB_SWITCHOVER_CANDIDATE_FQDN
      End

      It "unpauses when the failover cannot be started"
        failover_started=""
        execute_sentinel_failover() { return 1; }
        sentinel_may_be_failing_over() { return 1; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should include "cmd redis1: CLIENT UNPAUSE"
        The stdout should not include "REPLICAOF"
        The stderr should include "sentinel is no longer failing over and still reports redis1 6379"
      End

      It "hands over when the failover request timed out but sentinel switched"
        failover_started=""
        # the sentinel took the request, but the reply did not come in time
        execute_sentinel_failover() { failover_started=true; return 1; }
        When call failover_with_writes_paused "redis1"
        The status should be success
        The stdout should include "the failover request failed, but sentinel switched the primary all the same"
        The output should match pattern "*REPLICAOF redis2 6379*cmd redis1: CLIENT UNPAUSE*"
      End

      It "does not unpause when the request failed and a sentinel may be failing over"
        failover_started=""
        execute_sentinel_failover() { return 1; }
        wait_for_sentinel_to_switch_master() { return 1; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should not include "CLIENT UNPAUSE"
        The stderr should include "sentinel has not switched within the 5000 ms"
      End

      It "does not fail over when writes cannot be paused"
        failover_started=""
        execute_sub_command() { return 1; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should not include "failover"
        The stderr should include "failed to pause writes on redis1"
      End

      It "keeps writes paused and fails when the old primary is still a master"
        failover_started=""
        check_redis_role() { echo "primary"; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should include "cmd redis1: REPLICAOF redis2 6379"
        The stdout should not include "CLIENT UNPAUSE"
        The stderr should include "redis1 is not a replica of redis2:6379 yet"
      End

      It "trusts the role rather than the REPLICAOF reply"
        failover_started=""
        # REPLICAOF answers "OK Already connected to specified master" when Sentinel got there first
        execute_sub_command() { echo "cmd $1: $4"; [[ "$4" != REPLICAOF* ]]; }
        When call failover_with_writes_paused "redis1"
        The status should be success
        The stdout should include "cmd redis1: CLIENT UNPAUSE"
      End

      It "gives up within the pause when the replicas do not catch up"
        failover_started=""
        replicas_caught_up() { return 1; }
        time_taken() {
          local started=$fake_now_ms
          failover_with_writes_paused "redis1" >/dev/null 2>&1
          echo "rc=$? after $((fake_now_ms - started))ms"
        }
        When call time_taken
        The stdout should eq "rc=1 after 5000ms"
      End

      It "fails when no sentinel knows the primary"
        get_sentinel_master_addr() { :; }
        When call failover_with_writes_paused "redis1"
        The status should be failure
        The stdout should not include "CLIENT PAUSE"
        The stderr should include "no sentinel reports the current primary"
      End
    End

    Context "the switchover outcome"
      execute_sub_command() { echo "cmd $1: $4"; return 0; }
      get_sentinel_master_addr() {
        if [ -n "$failover_started" ]; then echo "redis2 6379"; else echo "redis1 6379"; fi
      }
      # sentinel switches 1.5 s after it is asked to
      execute_sentinel_failover() { failover_started=true; fake_now_ms=$((fake_now_ms + 1500)); return 0; }
      replicas_caught_up() { outcome_handover_offset=4242; return 0; }
      get_sentinel_down_after_ms() { echo 5000; }
      get_sentinel_failover_timeout_ms() { echo 60000; }
      check_redis_role() { if [ "$1" = "redis2" ]; then echo "primary"; else echo "secondary"; fi; }
      # the new primary's INFO replication
      redis_config_get() { printf 'role:master\r\nsecond_repl_offset:4243\r\n'; }
      outcome_log() { cat "$switchover_outcome_log"; }
      Before 'failover_started=""; switchover_outcome_log="${SHELLSPEC_TMPBASE:-/tmp}/switchover-outcome.log"; : > "$switchover_outcome_log"'
      After 'rm -f "$switchover_outcome_log"'

      handed_over() {
        failover_with_writes_paused redis1 >/dev/null 2>&1 && emit_switchover_outcome succeeded redis1 >/dev/null
        outcome_log
      }

      It "records the old and new primary, the pause and the offsets of a handover"
        When call handed_over
        The status should be success
        The output should start with 'falkordb-switchover-outcome {"version":1,"result":"succeeded","at":"'
        The output should include '"oldPrimary":"redis1","newPrimary":"redis2","newPrimaryAddress":"redis2:6379"'
        The output should include '"writePauseMs":1500,"writePauseLimitMs":5000,"pauseExpired":false'
        The output should include '"handoverOffset":4242,"newPrimarySecondReplOffset":4243}'
        The output should not include '"reason"'
      End

      # emits the outcome of a handover, with the line in the output
      emitted() { failover_with_writes_paused redis1 >/dev/null 2>&1; emit_switchover_outcome succeeded redis1; }

      It "prints the line in the action's output too"
        When call emitted
        The stdout should start with 'falkordb-switchover-outcome {'
      End

      It "names pods by their pod name rather than their FQDN"
        REDIS_POD_FQDN_LIST="redis1.headless.ns.svc,redis2.headless.ns.svc,redis3.headless.ns.svc"
        get_sentinel_master_addr() {
          if [ -n "$failover_started" ]; then echo "redis2.headless.ns.svc 6379"; else echo "redis1.headless.ns.svc 6379"; fi
        }
        check_redis_role() { if [ "$1" = "redis2.headless.ns.svc" ]; then echo "primary"; else echo "secondary"; fi; }
        named() {
          failover_with_writes_paused redis1.headless.ns.svc >/dev/null 2>&1 &&
            emit_switchover_outcome succeeded redis1.headless.ns.svc >/dev/null
          outcome_log
        }
        When call named
        The output should include '"oldPrimary":"redis1","newPrimary":"redis2","newPrimaryAddress":"redis2.headless.ns.svc:6379"'
      End

      It "records an aborted handover, with no handover offset, when the replicas do not catch up"
        replicas_caught_up() { return 1; }
        aborted() {
          failover_with_writes_paused redis1 >/dev/null 2>&1 || emit_switchover_outcome failed redis1 >/dev/null
          outcome_log
        }
        When call aborted
        The output should include '"result":"failed"'
        The output should include '"writePauseMs":5000,"writePauseLimitMs":5000,"pauseExpired":false,"handoverOffset":null'
        The output should include '"reason":"replicas-not-caught-up"}'
        The output should not include '"newPrimary"'
      End

      It "records a pause that ran out before the old primary was demoted"
        waits=0
        wait_for_sentinel_to_switch_master() {
          waits=$((waits + 1))
          if [ "$waits" -eq 1 ]; then fake_now_ms=$2; return 1; fi
          fake_now_ms=$((fake_now_ms + 2000))
          new_primary_host=redis2; new_primary_port=6379
        }
        late() {
          failover_with_writes_paused redis1 >/dev/null 2>&1 && emit_switchover_outcome succeeded redis1 >/dev/null
          outcome_log
        }
        When call late
        The output should include '"result":"succeeded"'
        # the pause ended when it ran out, not when the old primary was demoted
        The output should include '"writePauseMs":5000,"writePauseLimitMs":5000,"pauseExpired":true'
      End

      It "records a handover whose old primary could not be demoted"
        check_redis_role() { echo "primary"; }
        not_demoted() {
          failover_with_writes_paused redis1 >/dev/null 2>&1 || emit_switchover_outcome failed redis1 >/dev/null
          outcome_log
        }
        When call not_demoted
        The output should include '"result":"failed"'
        # Sentinel switched, so the failed record names the new primary
        The output should include '"newPrimary":"redis2","newPrimaryAddress":"redis2:6379"'
        # writes stay paused until the pause ends on its own, then it takes writes again
        The output should include '"writePauseMs":5000,"writePauseLimitMs":5000,"pauseExpired":true'
        The output should include '"reason":"old-primary-not-demoted"}'
      End

      It "takes a handover as done when sentinel demotes the old primary while writes are still paused"
        # REPLICAOF does not take, but sentinel demotes it on the fourth look;
        # the role is read in a subshell, so the looks are counted in a file
        looks_file="${SHELLSPEC_TMPBASE:-/tmp}/role-looks"
        : > "$looks_file"
        check_redis_role() {
          if [ "$1" = "redis2" ]; then echo "primary"; return; fi
          echo x >> "$looks_file"
          if [ "$(wc -l < "$looks_file")" -ge 4 ]; then echo "secondary"; else echo "primary"; fi
        }
        When call handed_over
        The output should include '"result":"succeeded"'
        The output should include '"pauseExpired":false'
        The output should not include '"reason"'
      End

      It "records a pause that ran out while the old primary was being demoted"
        # sentinel reports the switch 100 ms before the pause ends, and the
        # demotion takes 300 ms
        wait_for_sentinel_to_switch_master() {
          fake_now_ms=$(($2 - 100)); new_primary_host=redis2; new_primary_port=6379
        }
        execute_sub_command() {
          [[ "$4" == REPLICAOF* ]] && fake_now_ms=$((fake_now_ms + 300))
          echo "cmd $1: $4"
        }
        When call handed_over
        The output should include '"result":"succeeded"'
        The output should include '"writePauseMs":5000,"writePauseLimitMs":5000,"pauseExpired":true'
      End

      It "takes the old primary as demoted when it was seen to be a replica, not when the run got to it"
        # seen to be a replica 100 ms before the pause ends; the run resumes after it
        demote_old_primary() { outcome_demoted_ms=$((outcome_pause_deadline_ms - 100)); fake_now_ms=$((outcome_pause_deadline_ms + 500)); }
        When call handed_over
        The output should include '"result":"succeeded"'
        The output should include '"pauseExpired":false'
      End

      Context "when the run is stopped while writes are paused"
        # the preStop hand-over's timeout sends SIGTERM to the run
        stopped() {
          failover_with_writes_paused redis1 >/dev/null 2>&1
          echo "not reached"
        }

        It "records the run as interrupted, and leaves writes paused, when it is stopped before the old primary is demoted"
          execute_sub_command() {
            [[ "$4" == REPLICAOF* ]] && kill -TERM "$BASHPID"
            echo "cmd $1: $4" >> "${SHELLSPEC_TMPBASE:-/tmp}/stopped-cmds"
          }
          # neither REPLICAOF nor sentinel demotes the old primary
          check_redis_role() { echo "primary"; }
          : > "${SHELLSPEC_TMPBASE:-/tmp}/stopped-cmds"
          When run stopped
          The status should eq 143
          The output should eq ""
          The contents of file "$switchover_outcome_log" should start with 'falkordb-switchover-outcome {"version":1,"result":"failed"'
          The contents of file "$switchover_outcome_log" should include '"oldPrimary":"redis1","newPrimary":"redis2"'
          # Sentinel was asked to fail over and the old primary is not yet a replica
          The contents of file "$switchover_outcome_log" should include '"writePauseMs":5000,"writePauseLimitMs":5000,"pauseExpired":true'
          The contents of file "$switchover_outcome_log" should include '"reason":"interrupted"}'
          The contents of file "${SHELLSPEC_TMPBASE:-/tmp}/stopped-cmds" should not include "CLIENT UNPAUSE"
        End

        It "does not take writes as at risk when it is stopped before sentinel is asked to fail over"
          replicas_caught_up() { kill -TERM "$BASHPID"; return 1; }
          When run stopped
          The status should eq 143
          The output should eq ""
          The contents of file "$switchover_outcome_log" should include '"pauseExpired":false'
          The contents of file "$switchover_outcome_log" should include '"reason":"interrupted"}'
          The contents of file "$switchover_outcome_log" should not include '"newPrimary"'
        End

        It "records nothing more when it is stopped after the outcome line went out"
          emitted_then_stopped() {
            failover_with_writes_paused redis1 >/dev/null 2>&1
            emit_switchover_outcome succeeded redis1 >/dev/null
            kill -TERM "$BASHPID"
            echo "not reached"
          }
          When run emitted_then_stopped
          The status should eq 143
          The output should eq ""
          The contents of file "$switchover_outcome_log" should include '"result":"succeeded"'
          The contents of file "$switchover_outcome_log" should not include '"interrupted"'
        End
      End

      It "records the pause's end, not the unpause's, when the unpause fails"
        execute_sub_command() { [ "$4" != "CLIENT UNPAUSE" ]; }
        When call handed_over
        The output should include '"writePauseMs":5000,"writePauseLimitMs":5000,"pauseExpired":false'
      End

      It "records no longer a pause than its limit when the replica scan outlasts it"
        replicas_caught_up() { fake_now_ms=$((fake_now_ms + 6000)); return 0; }
        aborted() {
          failover_with_writes_paused redis1 >/dev/null 2>&1 || emit_switchover_outcome failed redis1 >/dev/null
          outcome_log
        }
        When call aborted
        The output should include '"writePauseMs":5000,"writePauseLimitMs":5000,"pauseExpired":false'
        The output should include '"reason":"replicas-not-caught-up"}'
      End

      It "records nothing for a run that did not pause writes"
        execute_sub_command() { return 1; }
        not_paused() {
          failover_with_writes_paused redis1 >/dev/null 2>&1 || emit_switchover_outcome failed redis1
          outcome_log
        }
        When call not_paused
        The output should eq ""
      End

      It "writes null when the new primary's second_repl_offset cannot be read"
        redis_config_get() { return 1; }
        When call handed_over
        The output should include '"newPrimarySecondReplOffset":null}'
      End

      It "still succeeds when the container's log cannot be written"
        switchover_outcome_log="${SHELLSPEC_TMPBASE:-/tmp}/no-such-dir/outcome.log"
        When call emitted
        The status should be success
        The stdout should start with 'falkordb-switchover-outcome {'
        The stderr should include "could not write the outcome to"
      End

      Context "from a switchover"
        Before 'restore_configured_priorities() { :; }; restore_unread_priorities() { :; }'
        It "records a switchover to a candidate once its result is checked"
          KB_SWITCHOVER_CANDIDATE_FQDN=redis2
          check_redis_role() { case "$1" in redis2) echo "${candidate_role:-secondary}" ;; *) echo "primary" ;; esac; }
          check_redis_kernel_status() { echo "redis1"; }
          set_redis_priorities() { :; }
          recover_redis_priorities() { :; }
          failover_with_writes_paused() {
            outcome_pause_started_ms=1000; outcome_pause_ended_ms=1800; write_pause_ms=5000
            outcome_handover_offset=77; new_primary_host=redis2; new_primary_port=6379
          }
          check_switchover_result() { :; }
          with_candidate() { switchover_with_candidate >/dev/null 2>&1; outcome_log; }
          When call with_candidate
          The output should include '"result":"succeeded"'
          The output should include '"oldPrimary":"redis1","newPrimary":"redis2"'
          The output should include '"writePauseMs":800'
        End

        Context "with the new primary sentinel reported other than the candidate it confirmed"
          Before 'KB_SWITCHOVER_CANDIDATE_FQDN=redis2.headless.ns.svc; REDIS_POD_FQDN_LIST="redis1.headless.ns.svc,redis2.headless.ns.svc,redis3.headless.ns.svc"'
          check_redis_role() { case "$1" in redis2*) echo "secondary" ;; *) echo "primary" ;; esac; }
          check_redis_kernel_status() { echo "redis1.headless.ns.svc"; }
          set_redis_priorities() { :; }
          recover_redis_priorities() { :; }
          check_switchover_result() { :; }
          # each pod's own second_repl_offset
          redis_config_get() {
            case "$1" in redis2*) printf 'second_repl_offset:78\r\n' ;; *) printf 'second_repl_offset:999\r\n' ;; esac
          }
          with_candidate() { switchover_with_candidate >/dev/null 2>&1; outcome_log; }

          It "names the candidate by its pod, its address and its offset, though sentinel knew it by its IP"
            failover_with_writes_paused() {
              outcome_pause_started_ms=1000; outcome_pause_ended_ms=1800; outcome_handover_offset=77
              new_primary_host=10.0.0.2; new_primary_port=6379
            }
            When call with_candidate
            The output should include '"newPrimary":"redis2","newPrimaryAddress":"redis2.headless.ns.svc:6379"'
            The output should include '"newPrimarySecondReplOffset":78'
          End

          It "names the candidate throughout when sentinel first named another replica"
            failover_with_writes_paused() {
              outcome_pause_started_ms=1000; outcome_pause_ended_ms=1800; outcome_handover_offset=77
              new_primary_host=redis3.headless.ns.svc; new_primary_port=6379
            }
            When call with_candidate
            The output should include '"newPrimary":"redis2","newPrimaryAddress":"redis2.headless.ns.svc:6379"'
            The output should include '"newPrimarySecondReplOffset":78'
            The output should not include 'redis3'
          End
        End

        It "records a switchover to a candidate that did not take over as failed"
          KB_SWITCHOVER_CANDIDATE_FQDN=redis2
          check_redis_role() { case "$1" in redis2) echo "secondary" ;; *) echo "primary" ;; esac; }
          set_redis_priorities() { :; }
          recover_redis_priorities() { :; }
          # sentinel first reported redis3; redis4 is the primary in the end
          check_redis_kernel_status() { if [ -n "$switched" ]; then echo "redis4"; else echo "redis1"; fi; }
          failover_with_writes_paused() {
            switched=1
            outcome_pause_started_ms=1000; outcome_pause_ended_ms=1800
            new_primary_host=redis3; new_primary_port=6380
          }
          check_switchover_result() { return 1; }
          with_candidate() { switchover_with_candidate >/dev/null 2>&1; outcome_log; }
          When call with_candidate
          The output should include '"result":"failed"'
          # the primary seen at the end, not the candidate nor sentinel's first report
          The output should include '"newPrimary":"redis4","newPrimaryAddress":"redis4:6379"'
          The output should include '"reason":"candidate-not-promoted"}'
        End

        It "records a candidate it could not confirm as the primary, when no primary can be seen"
          KB_SWITCHOVER_CANDIDATE_FQDN=redis2
          check_redis_role() { case "$1" in redis2) echo "secondary" ;; *) echo "primary" ;; esac; }
          # the old primary before the run; no primary at all once it switched
          check_redis_kernel_status() { [ -z "$switched" ] && echo "redis1"; }
          set_redis_priorities() { :; }
          recover_redis_priorities() { :; }
          failover_with_writes_paused() {
            switched=1
            outcome_pause_started_ms=1000; outcome_pause_ended_ms=1800
            new_primary_host=redis2; new_primary_port=6379
          }
          check_switchover_result() { return 1; }
          with_candidate() { switchover_with_candidate >/dev/null 2>&1; outcome_log; }
          When call with_candidate
          The output should include '"result":"failed"'
          The output should include '"reason":"candidate-unconfirmed"}'
        End

        It "records a switchover with no candidate"
          KB_SWITCHOVER_CANDIDATE_FQDN=""
          check_redis_kernel_status() { echo "redis1"; }
          failover_with_writes_paused() {
            outcome_pause_started_ms=1000; outcome_pause_ended_ms=1250
            new_primary_host=redis3; new_primary_port=6379
          }
          without_candidate() { switchover_without_candidate >/dev/null 2>&1; outcome_log; }
          When call without_candidate
          The output should include '"result":"succeeded","at":"'
          The output should include '"oldPrimary":"redis1","newPrimary":"redis3"'
          The output should include '"writePauseMs":250'
        End

        It "records a failed switchover with no candidate"
          KB_SWITCHOVER_CANDIDATE_FQDN=""
          check_redis_kernel_status() { echo "redis1"; }
          failover_with_writes_paused() { outcome_pause_started_ms=1000; outcome_pause_ended_ms=6000; outcome_reason=sentinel-did-not-switch; return 1; }
          without_candidate() { switchover_without_candidate >/dev/null 2>&1; outcome_log; }
          When call without_candidate
          The output should include '"result":"failed"'
          The output should include '"reason":"sentinel-did-not-switch"}'
        End
      End
    End

    Context "switchover_with_candidate()"
      # the "configured replica-priority" cases cover the restore before a run
      Before 'restore_configured_priorities() { :; }'
      It "should execute successful switchover"
        check_redis_role() {
          if [ "$1" = "redis2" ]; then
            echo "secondary"
          else
            echo "primary"
          fi
        }
        check_redis_kernel_status() { return 0; }
        set_redis_priorities() { return 0; }
        failover_with_writes_paused() { return 0; }
        check_switchover_result() { return 0; }
        recover_redis_priorities() { return 0; }

        When call switchover_with_candidate
        The status should be success
        The stdout should include "All FalkorDB config set replica-priority recovered"
        The stderr should equal ""
      End

      It "should fail when candidate is primary"
        check_redis_role() {
          echo "primary"
        }
        When call switchover_with_candidate
        The status should be failure
        The stderr should include "not in secondary role"
        The stdout should equal ""
      End

      # KubeBlocks may run the action again for an OpsRequest it has already run.
      It "succeeds without failing over again when the candidate is already the only primary"
        check_redis_role() {
          if [ "$1" = "redis2" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        set_redis_priorities() { echo "set_redis_priorities called"; }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_with_candidate
        The status should be success
        The stdout should include "redis2 is already the only primary, nothing to do"
        The stdout should not include "called"
        The stderr should equal ""
      End

      It "does not take the switchover as done while another pod does not answer"
        check_redis_role() {
          case "$1" in
            redis1) return 1 ;;
            redis2) echo "primary" ;;
            *) echo "secondary" ;;
          esac
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_with_candidate
        The status should be failure
        The stderr should include "not in secondary role"
        The stdout should not include "called"
      End

      It "still fails when the candidate is a primary but not the only one"
        check_redis_role() {
          if [ "$1" = "redis3" ]; then
            echo "secondary"
          else
            echo "primary"
          fi
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_with_candidate
        The status should be failure
        The stderr should include "not in secondary role"
        The stdout should not include "called"
      End
    End

    Context "switchover_without_candidate()"
      # the "configured replica-priority" cases cover the restore before a run
      Before 'restore_configured_priorities() { :; }'
      It "should execute successful switchover"
        MOCK_RESPONSES=("redis1" "redis2")
        check_redis_kernel_status() {
          local response=${MOCK_RESPONSES[$RESPONSE_INDEX]}
          RESPONSE_INDEX=$((RESPONSE_INDEX + 1))
          echo "$response"
        }
        failover_with_writes_paused() { return 0;}
        check_switchover_result() { return 0; }
        When call switchover_without_candidate
        The status should be success
      End

      It "should fail when initial status check fails"
        check_redis_kernel_status() {
          return 1
        }
        When call switchover_without_candidate
        The status should be failure
        The stdout should equal ""
      End

      It "should fail when sentinel failover fails"
        check_redis_kernel_status() {
          echo "redis1"
        }
        failover_with_writes_paused() {
          return 1
        }
        When call switchover_without_candidate
        The status should be failure
        The stdout should equal ""
      End

      # KubeBlocks may run the action again for an OpsRequest it has already run.
      It "does not fail over again once the primary has left the pod being switched over"
        export KB_SWITCHOVER_CURRENT_NAME="redis1"
        check_redis_role() {
          if [ "$1" = "redis2" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_without_candidate
        The status should be success
        The stdout should include "redis1 is no longer the primary (redis2 is), nothing to do"
        The stdout should not include "called"
      End

      It "fails over when the pod being switched over is still the primary"
        export KB_SWITCHOVER_CURRENT_NAME="redis1"
        check_redis_role() {
          if [ "$1" = "redis1" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused $1"; }
        When call switchover_without_candidate
        The status should be success
        The stdout should include "failover_with_writes_paused redis1"
      End

      It "does not take the switchover as done while a pod does not answer"
        export KB_SWITCHOVER_CURRENT_NAME="redis1"
        check_redis_role() {
          case "$1" in
            redis1) return 1 ;;
            redis2) echo "primary" ;;
            *) echo "secondary" ;;
          esac
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused $1"; }
        When call switchover_without_candidate
        The status should be success
        The stdout should not include "nothing to do"
        The stdout should include "failover_with_writes_paused redis2"
      End
    End

    # A run that cannot restore the priorities leaves temporary ones, and the next
    # switchover may run on another pod; every run puts the configured one back.
    Context "configured replica-priority"
      It "reads the last value of redis.conf, then of the extra redis.conf"
        printf 'replica-priority 10\nreplica-priority 20\n' > "$redis_template_conf"
        printf 'slave-priority 30\n' > "$redis_extra_conf"
        When call configured_replica_priority
        The stdout should equal "30"
      End

      It "keeps redis.conf's value when the extra redis.conf sets none"
        printf 'replica-priority 0\n' > "$redis_template_conf"
        printf 'maxmemory 1gb\n' > "$redis_extra_conf"
        When call configured_replica_priority
        The stdout should equal "0"
      End

      It "reads a quoted value on a line that ends with CRLF"
        printf 'replica-priority "0"\r\n' > "$redis_template_conf"
        printf "slave-priority '7'\r\n" > "$redis_extra_conf"
        When call configured_replica_priority
        The stdout should equal "7"
      End

      It "reads a quoted value in redis.conf"
        printf 'replica-priority "0"\r\n' > "$redis_template_conf"
        When call configured_replica_priority
        The stdout should equal "0"
      End

      It "is the server's default when no file sets it"
        When call configured_replica_priority
        The stdout should equal "100"
      End

      It "puts the configured value back where a pod has another"
        printf 'replica-priority 0\n' > "$redis_template_conf"
        redis_config_get() {
          case "$1" in
            redis1) printf 'replica-priority\n0\n' ;;
            *) printf 'replica-priority\n100\n' ;;
          esac
        }
        execute_sub_command() { echo "$1 $4"; }
        When call restore_configured_priorities
        The status should be success
        The stdout should not include "redis1 CONFIG SET"
        The stdout should include "redis2 CONFIG SET replica-priority 0"
        The stdout should include "redis3 CONFIG SET replica-priority 0"
      End

      It "leaves a pod that does not answer as it is"
        redis_config_get() {
          [ "$1" = "redis3" ] && return 1
          printf 'replica-priority\n1\n'
        }
        execute_sub_command() { echo "$1 $4"; }
        When call restore_configured_priorities
        The status should be success
        The stdout should include "redis1 CONFIG SET replica-priority 100"
        The stdout should include "redis2 CONFIG SET replica-priority 100"
        The stdout should not include "redis3 CONFIG SET"
        The stderr should include "could not read the replica-priority of redis3"
        The variable 'priority_unread_pods[@]' should equal "redis3"
      End

      It "restores a pod it could not read before taking a repeated switchover as done"
        reads_of_redis1="$SHELLSPEC_TMPBASE/reads_of_redis1"
        echo 0 > "$reads_of_redis1"
        redis_config_get() {
          if [ "$1" = "redis1" ]; then
            local n; n=$(( $(cat "$reads_of_redis1") + 1 )); echo "$n" > "$reads_of_redis1"
            [ "$n" -eq 1 ] && return 1
            printf 'replica-priority\n1\n'
            return 0
          fi
          printf 'replica-priority\n100\n'
        }
        execute_sub_command() { echo "$1 $4"; }
        check_redis_role() {
          if [ "$1" = "redis2" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_with_candidate
        The status should be success
        The stderr should include "could not read the replica-priority of redis1"
        The stdout should include "redis1 CONFIG SET replica-priority 100"
        The stdout should include "redis2 is already the only primary, nothing to do"
        The stdout should not include "failover_with_writes_paused called"
      End

      It "fails, and does not fail over again, while a pod it could not read stays unread"
        export KB_SWITCHOVER_CANDIDATE_FQDN=""
        export KB_SWITCHOVER_CURRENT_NAME="redis1"
        redis_config_get() {
          [ "$1" = "redis3" ] && return 1
          printf 'replica-priority\n100\n'
        }
        check_redis_kernel_status() { echo "redis2"; }
        check_redis_role() {
          if [ "$1" = "redis2" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_without_candidate
        The status should be failure
        The stderr should include "could not restore the configured replica-priority on redis3"
        The stdout should not include "nothing to do"
        The stdout should not include "failover_with_writes_paused called"
      End

      It "fails when a pod that answers cannot be given the configured value"
        redis_config_get() { printf 'replica-priority\n1\n'; }
        call_func_with_retry() { shift 2; "$@"; }
        execute_sub_command() { return 1; }
        When call restore_configured_priorities
        The status should be failure
        The stdout should include "Restoring the configured replica-priority 100 on redis1, which has 1"
      End

      It "restores the priorities before taking a repeated switchover as done"
        redis_config_get() { printf 'replica-priority\n1\n'; }
        execute_sub_command() { echo "$1 $4"; }
        check_redis_role() {
          if [ "$1" = "redis2" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_with_candidate
        The status should be success
        The stdout should include "redis1 CONFIG SET replica-priority 100"
        The stdout should include "redis2 is already the only primary, nothing to do"
        The stdout should not include "failover_with_writes_paused called"
      End

      It "does not fail over while the configured priority cannot be put back"
        redis_config_get() { printf 'replica-priority\n1\n'; }
        call_func_with_retry() { shift 2; "$@"; }
        execute_sub_command() { return 1; }
        failover_with_writes_paused() { echo "failover_with_writes_paused called"; }
        When call switchover_without_candidate
        The status should be failure
        The stdout should include "Restoring"
        The stderr should include "could not restore the configured replica-priority"
        The stdout should not include "failover_with_writes_paused called"
      End
    End

    # set_redis_priorities saves the priorities it finds, so a pod read only then
    # would have its leftover temporary priority saved as the one to restore.
    Context "unread priorities before a switchover with a candidate"
      It "restores a pod it could not read before setting the priorities"
        reads_of_redis3="$SHELLSPEC_TMPBASE/reads_of_redis3"
        echo 0 > "$reads_of_redis3"
        redis_config_get() {
          if [ "$1" = "redis3" ]; then
            local n; n=$(( $(cat "$reads_of_redis3") + 1 )); echo "$n" > "$reads_of_redis3"
            [ "$n" -eq 1 ] && return 1
            printf 'replica-priority\n1\n'
            return 0
          fi
          printf 'replica-priority\n100\n'
        }
        execute_sub_command() { echo "$1 $4"; }
        check_redis_role() {
          if [ "$1" = "redis1" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        check_redis_kernel_status() { echo "redis1"; }
        set_redis_priorities() { echo "set_redis_priorities after restoring"; }
        failover_with_writes_paused() { :; }
        check_switchover_result() { :; }
        recover_redis_priorities() { :; }
        When call switchover_with_candidate
        The status should be success
        The stderr should include "could not read the replica-priority of redis3"
        The line 2 of stdout should equal "redis3 CONFIG SET replica-priority 100"
        The stdout should include "set_redis_priorities after restoring"
      End

      It "does not set the priorities while a pod it could not read stays unread"
        redis_config_get() {
          [ "$1" = "redis3" ] && return 1
          printf 'replica-priority\n100\n'
        }
        check_redis_role() {
          if [ "$1" = "redis1" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        check_redis_kernel_status() { echo "redis1"; }
        set_redis_priorities() { echo "set_redis_priorities called"; }
        When call switchover_with_candidate
        The status should be failure
        The stderr should include "could not restore the configured replica-priority on redis3"
        The stdout should not include "set_redis_priorities called"
      End
    End

    # Before a failover with no candidate, a pod whose priority could not be read
    # is tried again; one that still does not answer does not stop the hand-over.
    Context "unread priorities before a failover with no candidate"
      setup_failover_without_candidate() {
        export KB_SWITCHOVER_CANDIDATE_FQDN=""
        export KB_SWITCHOVER_CURRENT_NAME="redis1"
        reads_of_redis3="$SHELLSPEC_TMPBASE/reads_of_redis3"
        echo 0 > "$reads_of_redis3"
        check_redis_kernel_status() { echo "redis1"; }
        check_redis_role() {
          if [ "$1" = "redis1" ]; then
            echo "primary"
          else
            echo "secondary"
          fi
        }
        failover_with_writes_paused() { echo "failover_with_writes_paused $1"; }
      }
      Before 'setup_failover_without_candidate'

      It "restores a pod that answers on the second try, then fails over"
        redis_config_get() {
          if [ "$1" = "redis3" ]; then
            local n; n=$(( $(cat "$reads_of_redis3") + 1 )); echo "$n" > "$reads_of_redis3"
            [ "$n" -eq 1 ] && return 1
            printf 'replica-priority\n1\n'
            return 0
          fi
          printf 'replica-priority\n100\n'
        }
        execute_sub_command() { echo "$1 $4"; }
        When call switchover_without_candidate
        The status should be success
        The stderr should include "could not read the replica-priority of redis3"
        The stdout should include "redis3 CONFIG SET replica-priority 100"
        The stdout should include "failover_with_writes_paused redis1"
      End

      It "fails over with a warning while a pod still does not answer"
        redis_config_get() {
          [ "$1" = "redis3" ] && return 1
          printf 'replica-priority\n100\n'
        }
        execute_sub_command() { echo "$1 $4"; }
        When call switchover_without_candidate
        The status should be success
        The stderr should include "redis3 still does not answer, leaving its replica-priority as it is"
        The stdout should not include "CONFIG SET"
        The stdout should include "failover_with_writes_paused redis1"
      End

      It "does not fail over when a pod answers but cannot be given the configured value"
        redis_config_get() {
          if [ "$1" = "redis3" ]; then
            local n; n=$(( $(cat "$reads_of_redis3") + 1 )); echo "$n" > "$reads_of_redis3"
            [ "$n" -eq 1 ] && return 1
            printf 'replica-priority\n1\n'
            return 0
          fi
          printf 'replica-priority\n100\n'
        }
        call_func_with_retry() { shift 2; "$@"; }
        execute_sub_command() { return 1; }
        When call switchover_without_candidate
        The status should be failure
        The stdout should include "Restoring the configured replica-priority 100 on redis3"
        The stderr should include "could not restore the configured replica-priority on redis3"
        The stdout should not include "failover_with_writes_paused"
      End

      It "reads each priority with the short timeout"
        read_timeout="$SHELLSPEC_TMPBASE/read_timeout"
        redis_config_get() { printf 'replica-priority\n100\n'; echo "$redis_cli_timeout_seconds" > "$read_timeout"; }
        When call restore_configured_priority_of redis1 100
        The status should be success
        The contents of file "$read_timeout" should equal "1"
      End
    End

    Context "lock_switchover()"
      It "waits while another run holds the lock"
        # the other run holds the lock until it is told to let go
        holds_lock_then_locks() {
          ( exec 8>"$switchover_lock_file"; flock 8; : > "$switchover_lock_file.held"
            sleep 0.5; echo released > "$switchover_lock_file.released" ) &
          until [ -f "$switchover_lock_file.held" ]; do sleep 0.05; done
          lock_switchover
          cat "$switchover_lock_file.released" 2>/dev/null || echo "did not wait"
        }
        no_flock() { ! command -v flock >/dev/null 2>&1; }
        Skip if "flock is not installed" no_flock
        When call holds_lock_then_locks
        The status should be success
        The stdout should equal "released"
      End

      It "fails when another run holds the lock for longer than the wait"
        holds_lock_too_long() {
          ( exec 8>"$switchover_lock_file"; flock 8; : > "$switchover_lock_file.held"; sleep 3 ) &
          until [ -f "$switchover_lock_file.held" ]; do sleep 0.05; done
          # lock_switchover sizes the wait itself, from sentinel
          switchover_lock_wait_for() { echo 1; }
          lock_switchover
        }
        no_flock() { ! command -v flock >/dev/null 2>&1; }
        Skip if "flock is not installed" no_flock
        When call holds_lock_too_long
        The status should be failure
        The stderr should include "still holds"
      End

      It "sizes the wait from the down-after-milliseconds and failover-timeout sentinel has"
        get_sentinel_down_after_ms() { echo 120000; }
        get_sentinel_failover_timeout_ms() { echo 300000; }
        sized() { lock_switchover >/dev/null 2>&1; echo "$switchover_lock_wait_seconds"; }
        no_flock() { ! command -v flock >/dev/null 2>&1; }
        Skip if "flock is not installed" no_flock
        When call sized
        The output should eq "955"
      End

      It "goes on without waiting when flock is not installed"
        command() { [ "$2" = "flock" ] && return 1; builtin command "$@"; }
        When call lock_switchover
        The status should be success
        The stderr should include "flock not found"
      End
    End

    Context "check_switchover_result()"
      It "should succeed when expected master is achieved"
        check_redis_kernel_status() {
          echo "redis2"
        }
        When call check_switchover_result "redis2" ""
        The status should be success
        The stdout should include "Switchover successful: redis2 is now master"
        The stderr should equal ""
      End

      It "should succeed when switched from initial master"
        check_redis_kernel_status() {
          echo "redis2"
        }
        When call check_switchover_result "" "redis1"
        The status should be success
        The stdout should include "Switchover successful: new master is redis2"
        The stderr should equal ""
      End

      It "should fail when neither expected nor initial master specified"
        check_redis_kernel_status() {
          echo "redis2"
        }
        When call check_switchover_result "" ""
        The status should be failure
        The stderr should include "Neither expected_master nor initial_master specified"
        The stdout should equal ""
      End
    End
  End
End