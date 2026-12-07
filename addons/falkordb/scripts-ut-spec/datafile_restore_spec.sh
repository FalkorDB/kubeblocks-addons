#!/bin/bash
# shellcheck disable=SC2034

# restore.sh and restore-cluster-users.sh run top to bottom, so these cases
# build each one the way the falkordb ActionSets do (restore.sh after
# switch-data-dir.sh) and run it against a stub datasafed that serves files
# from a local directory.
#
# A restore pod can be killed after its restore script finished, since its
# restore-manager container outlives it, or part way through. Its Job then runs
# the same script on the same volume, and that retry has to succeed.
Describe "FalkorDB datafile restore scripts"
  setup() {
    # Resolved before the scripts change into the work directory.
    dp_dir="$(cd ../dataprotection && pwd)"
    work_dir="$(mktemp -d)"
    stub_dir="$work_dir/bin"
    mkdir -p "$stub_dir" "$work_dir/remote" "$work_dir/data"

    # `datasafed list <path>` and `datasafed pull [-d <decoder>] <remote> <local>|-`
    # over the directory $STUB_REMOTE; STUB_PULL_RC makes pull fail after it
    # wrote what it pulled, and STUB_PULL_PARTIAL makes it write the first half
    # of the file and fail, as a pod killed part way through a pull would.
    cat > "$stub_dir/datasafed" <<'EOF'
#!/bin/bash
echo "$*" >> "$STUB_DATASAFED_LOG"
cmd=$1; shift
case "$cmd" in
list)
  [ -e "$STUB_REMOTE/$1" ] && echo "$1"
  exit 0
  ;;
pull)
  [ "$1" = "-d" ] && shift 2
  if [ -n "$STUB_PULL_PARTIAL" ]; then
    head -c $(($(wc -c < "$STUB_REMOTE/$1") / 2)) "$STUB_REMOTE/$1"
    exit 1
  elif [ "$2" = "-" ]; then
    cat "$STUB_REMOTE/$1"
  else
    cp "$STUB_REMOTE/$1" "$2"
  fi
  exit "${STUB_PULL_RC:-0}"
  ;;
esac
EOF
    chmod +x "$stub_dir/datasafed"

    export DP_DATASAFED_BIN_PATH="$stub_dir"
    export PATH="$stub_dir:$PATH"
    export DP_BACKUP_BASE_PATH=/
    export DP_BACKUP_NAME=fdb-backup
    export DATA_DIR="$work_dir/data"
    export STUB_REMOTE="$work_dir/remote"
    export STUB_DATASAFED_LOG="$work_dir/datasafed.log"
    : > "$STUB_DATASAFED_LOG"
    unset DP_RESTORE_KEY_PATTERNS STUB_PULL_RC STUB_PULL_PARTIAL REBUILD_CLUSTER_INSTANCE

    # The backup.sh tar of a replication pod, which the stub serves undecoded.
    mkdir -p "$work_dir/backup/appendonlydir"
    echo "rdb" > "$work_dir/backup/dump.rdb"
    # mostly one big file, so that half the archive stops inside a member:
    # tar pads a small archive with zeros, and its first half would hold them all
    head -c 65536 /dev/zero | tr '\0' 'x' > "$work_dir/backup/temp-big.rdb"
    echo "aof" > "$work_dir/backup/appendonlydir/appendonly.aof.1.base.rdb"
    echo "user default on nopass ~* +@all" > "$work_dir/backup/users.acl"
    (cd "$work_dir/backup" && tar -cf "$STUB_REMOTE/fdb-backup.tar.zst" ./)
    cp "$work_dir/backup/users.acl" "$STUB_REMOTE/users.acl"

    { cat "$dp_dir/switch-data-dir.sh"; echo; cat "$dp_dir/restore.sh"; } > "$work_dir/restore.sh"
  }

  cleanup() {
    rm -rf "$work_dir"
  }

  BeforeEach 'setup'
  AfterEach 'cleanup'

  # tar -v lists members on stdout or stderr depending on the tar.
  run_restore() {
    (cd "$work_dir" && "$SHELLSPEC_SHELL" "$work_dir/restore.sh" 2>&1)
  }

  run_restore_cluster_users() {
    (cd "$work_dir" && "$SHELLSPEC_SHELL" "$dp_dir/restore-cluster-users.sh" 2>&1)
  }

  restore_once() {
    run_restore >/dev/null 2>&1 || true
    : > "$STUB_DATASAFED_LOG"
  }

  restore_cluster_users_once() {
    run_restore_cluster_users >/dev/null 2>&1 || true
    : > "$STUB_DATASAFED_LOG"
  }

  big_file_size() {
    wc -c < "$DATA_DIR/temp-big.rdb" | tr -d ' '
  }

  datasafed_pulls() {
    grep -c '^pull ' "$STUB_DATASAFED_LOG" || true
  }

  Describe "restore.sh"
    It "restores the backup and records which one it restored"
      When run run_restore
      The status should be success
      The output should include "dump.rdb"
      The contents of file "$DATA_DIR/dump.rdb" should equal "rdb"
      The contents of file "$DATA_DIR/.kb-data-protection-done" should equal "fdb-backup"
      The path "$DATA_DIR/.kb-data-protection-done.tmp" should not be exist
      The path "$DATA_DIR/.kb-data-protection" should not be exist
    End

    It "succeeds without restoring again when retried after it finished"
      restore_once
      When run run_restore
      The status should be success
      The output should equal "fdb-backup is already restored to $DATA_DIR"
      The result of function datasafed_pulls should equal 0
      The contents of file "$DATA_DIR/dump.rdb" should equal "rdb"
    End

    It "does not record a restore cut short part way through the archive"
      export STUB_PULL_PARTIAL=1
      When run run_restore
      The status should be failure
      The output should be present
      The path "$DATA_DIR/.kb-data-protection-done" should not be exist
      The path "$DATA_DIR/.kb-data-protection" should be exist
    End

    It "restores again when retried after it was cut short part way through"
      export STUB_PULL_PARTIAL=1
      restore_once
      unset STUB_PULL_PARTIAL
      When run run_restore
      The status should be success
      The output should include "dump.rdb"
      The result of function datasafed_pulls should equal 1
      The contents of file "$DATA_DIR/dump.rdb" should equal "rdb"
      The result of function big_file_size should equal 65536
      The contents of file "$DATA_DIR/.kb-data-protection-done" should equal "fdb-backup"
      The path "$DATA_DIR/.kb-data-protection" should not be exist
    End

    It "does not record a restore that failed"
      export STUB_PULL_RC=42
      When run run_restore
      The status should be failure
      The output should include "dump.rdb"
      The path "$DATA_DIR/.kb-data-protection-done" should not be exist
      The path "$DATA_DIR/.kb-data-protection" should be exist
    End

    It "removes the placeholder when killed after it recorded the restore"
      restore_once
      touch "$DATA_DIR/.kb-data-protection"
      When run run_restore
      The status should be success
      The output should equal "fdb-backup is already restored to $DATA_DIR"
      The path "$DATA_DIR/.kb-data-protection" should not be exist
      The result of function datasafed_pulls should equal 0
    End

    It "refuses a data directory that holds data of its own"
      echo "other" > "$DATA_DIR/dump.rdb"
      When run run_restore
      The status should be failure
      The output should include "is not empty!"
      The result of function datasafed_pulls should equal 0
    End

    It "refuses a data directory restored from another backup"
      restore_once
      export DP_BACKUP_NAME=fdb-backup-2
      When run run_restore
      The status should be failure
      The output should equal "$DATA_DIR holds a restore of fdb-backup, not fdb-backup-2"
      The result of function datasafed_pulls should equal 0
    End

    It "refuses another backup's restore even with its placeholder left behind"
      restore_once
      touch "$DATA_DIR/.kb-data-protection"
      export DP_BACKUP_NAME=fdb-backup-2
      When run run_restore
      The status should be failure
      The output should equal "$DATA_DIR holds a restore of fdb-backup, not fdb-backup-2"
      The result of function datasafed_pulls should equal 0
    End

    It "keeps the placeholder when it cannot record the restore"
      mkdir -p "$DATA_DIR/.kb-data-protection-done.tmp"
      When run run_restore
      The status should be failure
      The output should include "Failed to record the restore in $DATA_DIR/.kb-data-protection-done"
      The path "$DATA_DIR/.kb-data-protection-done" should not be exist
      The path "$DATA_DIR/.kb-data-protection" should be exist
    End

    It "keeps the record under .restore_keys when it restores keys"
      export DP_RESTORE_KEY_PATTERNS='user:*'
      When run run_restore
      The status should be success
      The output should include "dump.rdb"
      The contents of file "$DATA_DIR/.restore_keys/.kb-data-protection-done" should equal "fdb-backup"
      The path "$DATA_DIR/.kb-data-protection-done" should not be exist
    End
  End

  Describe "restore-cluster-users.sh"
    It "restores users.acl and records which backup it restored"
      When run run_restore_cluster_users
      The status should be success
      The contents of file "$DATA_DIR/users.acl" should equal "user default on nopass ~* +@all"
      The contents of file "$DATA_DIR/.kb-data-protection-done" should equal "fdb-backup"
      The path "$DATA_DIR/.kb-data-protection" should not be exist
    End

    It "succeeds without restoring again when retried after it finished"
      export REBUILD_CLUSTER_INSTANCE=true
      restore_cluster_users_once
      When run run_restore_cluster_users
      The status should be success
      The output should equal "fdb-backup is already restored to $DATA_DIR"
      The result of function datasafed_pulls should equal 0
      The path "$DATA_DIR/rebuild.flag" should be exist
    End

    It "restores again when retried after its pull failed"
      export STUB_PULL_RC=42
      restore_cluster_users_once
      unset STUB_PULL_RC
      When run run_restore_cluster_users
      The status should be success
      The result of function datasafed_pulls should equal 1
      The contents of file "$DATA_DIR/.kb-data-protection-done" should equal "fdb-backup"
      The path "$DATA_DIR/.kb-data-protection" should not be exist
    End

    It "removes the placeholder when killed after it recorded the restore"
      restore_cluster_users_once
      touch "$DATA_DIR/.kb-data-protection"
      When run run_restore_cluster_users
      The status should be success
      The output should equal "fdb-backup is already restored to $DATA_DIR"
      The path "$DATA_DIR/.kb-data-protection" should not be exist
    End

    It "keeps the placeholder when it cannot record the restore"
      mkdir -p "$DATA_DIR/.kb-data-protection-done.tmp"
      When run run_restore_cluster_users
      The status should be failure
      The output should include "Failed to record the restore in $DATA_DIR/.kb-data-protection-done"
      The path "$DATA_DIR/.kb-data-protection-done" should not be exist
      The path "$DATA_DIR/.kb-data-protection" should be exist
    End

    It "refuses a data directory restored from another backup"
      restore_cluster_users_once
      export DP_BACKUP_NAME=fdb-backup-2
      When run run_restore_cluster_users
      The status should be failure
      The output should equal "$DATA_DIR holds a restore of fdb-backup, not fdb-backup-2"
      The result of function datasafed_pulls should equal 0
    End
  End
End
