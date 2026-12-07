# shellcheck shell=bash

# The datafile restore's prepareData command is switch-data-dir.sh followed by
# restore.sh. switch-data-dir.sh logs with DP_log, which common-scripts.sh
# defines, so the ActionSet has to put common-scripts.sh first. These cases
# take the command from the rendered chart, as the restore pod gets it, and
# run it with a datasafed stub that fails, so restore.sh stops at its first
# pull once the switch has happened.
Describe "FalkorDB datafile restore prepareData with DP_RESTORE_KEY_PATTERNS"
  helm_not_available() { ! command -v helm >/dev/null 2>&1; }
  Skip if "helm not available" helm_not_available

  setup() {
    work_dir="$(mktemp -d)"
    mkdir -p "$work_dir/bin" "$work_dir/data"
    printf '#!/bin/bash\nexit 3\n' > "$work_dir/bin/datasafed"
    chmod +x "$work_dir/bin/datasafed"
    helm template test "${SHELLSPEC_CWD:?}/addons/falkordb" > "$work_dir/render.yaml"
  }

  cleanup() {
    rm -rf "$work_dir"
  }

  BeforeEach 'setup'
  AfterEach 'cleanup'

  # Print the prepareData script of the ActionSet named $1 from the render.
  prepare_data_script() {
    awk -v name="$1" '
      /^---/ { doc = 0; state = 0 }
      $0 == "  name: " name { doc = 1 }
      doc && state == 0 && /^    prepareData:$/ { state = 1; next }
      doc && state == 1 && /^      - \|$/ { state = 2; next }
      doc && state == 2 {
        if ($0 != "" && $0 !~ /^        /) exit
        sub(/^        /, ""); print
      }
    ' "$work_dir/render.yaml"
  }

  run_prepare_data() {
    prepare_data_script "$1" > "$work_dir/prepare-data.sh"
    [ -s "$work_dir/prepare-data.sh" ] || { echo "no prepareData script for $1" >&2; return 99; }
    DATA_DIR="$work_dir/data" DP_RESTORE_KEY_PATTERNS='user:*' \
      DP_DATASAFED_BIN_PATH="$work_dir/bin" DP_BACKUP_NAME=backup \
      PATH="$work_dir/bin:$PATH" bash "$work_dir/prepare-data.sh"
  }

  Parameters
    falkordb-physical-br
    falkordb-physical-br-v2
  End

  It "logs the data directory switch of $1 without a missing DP_log"
    When run run_prepare_data "$1"
    The status should be failure
    The output should include "INFO: DP_RESTORE_KEY_PATTERNS is set, switching data directory to $work_dir/data/.restore_keys"
    The stderr should not include "command not found"
    The path "$work_dir/data/.restore_keys" should be directory
  End
End
