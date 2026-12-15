# shellcheck shell=sh

Describe "FalkorDB readiness probe command contract"
  repo_root() {
    printf "%s" "${SHELLSPEC_CWD:?}"
  }

  chart_path() {
    printf "%s/addons/falkordb" "$(repo_root)"
  }

  helm_not_available() { ! command -v helm >/dev/null 2>&1; }
  Skip if "helm not available" helm_not_available

  # Every pod of a component mounts the same scripts ConfigMap, rendered from
  # the definition the component is moving to, so a pod not replaced yet can
  # run its probe against the scripts of a version from before the readiness
  # script existed. Each server definition's probe has to fall back to the
  # ping script then, and its own scripts template has to ship that script.

  # probe_command <definition template>
  # The script of the first exec readiness probe written as a block ("- |"),
  # as the definition renders it.
  probe_command() {
    helm template test "$(chart_path)" --show-only "templates/$1" | awk '
      /readinessProbe:/ { in_probe = 1; next }
      in_probe && !block && /^ *- \|$/ { match($0, /^ */); indent = RLENGTH; block = 1; next }
      block {
        match($0, /^ */)
        if (NF && RLENGTH <= indent) exit
        print substr($0, indent + 3)
      }'
  }

  # run_probe <definition template> <scripts the pod has...>
  # Runs the rendered command against a scripts directory holding stubs of the
  # named scripts: the readiness stub exits 3, the ping stub exits 0.
  run_probe() {
    template="$1"
    shift
    tmp_scripts=$(mktemp -d -t falkordb-probe-scripts-XXXXXX)
    for script in "$@"; do
      case "$script" in
        falkordb-readiness.sh) printf '#!/bin/bash\necho readiness\nexit 3\n' >"$tmp_scripts/$script" ;;
        *) printf '#!/bin/bash\necho ping\n' >"$tmp_scripts/$script" ;;
      esac
      chmod +x "$tmp_scripts/$script"
    done
    command=$(probe_command "$template") || return 99
    [ -n "$command" ] || { echo "no block readiness probe in $template" >&2; return 99; }
    /bin/bash -c "$(printf '%s\n' "$command" | sed "s|/scripts/|$tmp_scripts/|g")"
  }

  # scripts_template_keys <scripts template>
  scripts_template_keys() {
    helm template test "$(chart_path)" --show-only "templates/$1" |
      sed -n 's/^  \([A-Za-z0-9_.-]*\.sh\): .*$/\1/p'
  }

  cleanup_scripts() {
    [ -n "${tmp_scripts:-}" ] && rm -rf "$tmp_scripts" 2>/dev/null
    true
  }
  AfterEach 'cleanup_scripts'

  Parameters
    cmpd-falkordb.yaml falkordb-scripts-template.yaml
    cmpd-falkordb-cluster.yaml falkordb-cluster-scripts-template.yaml
  End

  It "runs the readiness script when the pod has it ($1)"
    When call run_probe "$1" falkordb-readiness.sh falkordb-ping.sh
    The status should equal 3
    The output should equal "readiness"
  End

  It "falls back to the ping script when the readiness script is gone ($1)"
    When call run_probe "$1" falkordb-ping.sh
    The status should be success
    The output should equal "ping"
  End

  It "ships both scripts in the definition's scripts template ($2)"
    When call scripts_template_keys "$2"
    The status should be success
    The line 1 of output should be present
    The output should include "falkordb-ping.sh"
    The output should include "falkordb-readiness.sh"
  End
End
