# shellcheck shell=sh
# Helpers the steps of 45-addon-move-back-readiness-script share. Sourced after
# "$E2E_LIB_DIR/falkordb.sh" and 42's move.sh, with NAMESPACE set by chainsaw.
# POSIX sh, like those files.

# How long the copy's readiness probe waits before its first run. It holds the
# first pod replaced, and with it the rollout, until the copy's scripts have
# reached the pod still waiting and that pod's readiness has been checked.
COPY_PROBE_DELAY=240

# Named after this namespace so a rerun never meets a copy still being
# deleted, through a checksum since the name can end up in 63-character label
# values; 0.0.0 keeps the chart's version from prefixing it (KubeBlocks also
# matches a reference by prefix).
copy_suffix() {
  echo "0.0.0-e2e-$(printf '%s' "$NAMESPACE" | cksum | cut -d' ' -f1)"
}

old_servers() {
  echo "falkordb-4-$(copy_suffix)"
}

# Keep the annotations, KubeBlocks only reconciles a definition that carries
# kubeblocks.io/crd-api-version, but drop Helm's so the copy is not taken for
# part of the release.
COPY_METADATA='.metadata = {
    name: $name,
    labels: {"e2e.falkordb.com/copy-of": .metadata.name},
    annotations: ((.metadata.annotations // {})
      | with_entries(select(.key | test("^(meta\\.)?helm\\.sh/") | not)))
  } | del(.status)'

# copy_servers_without_readiness_script <installed servers definition>
# Copies the definition, its scripts template and its ParamConfigRenderer the
# way a version from before the readiness script has them.
copy_servers_without_readiness_script() {
  local servers="$1" suffix scripts scripts_namespace renderer phase
  suffix="$(copy_suffix)"

  scripts="$(kubectl get componentdefinition "$servers" -o jsonpath='{.spec.scripts[0].template}')"
  scripts_namespace="$(kubectl get componentdefinition "$servers" -o jsonpath='{.spec.scripts[0].namespace}')"
  [ -n "$scripts" ] && [ -n "$scripts_namespace" ] ||
    { fdb_fail "$servers names no scripts template"; return 1; }
  kubectl get configmap -n "$scripts_namespace" "$scripts" -o json |
    jq -e '.data | has("falkordb-readiness.sh") and has("falkordb-ping.sh")' >/dev/null ||
    { fdb_fail "$scripts does not hold both falkordb-readiness.sh and falkordb-ping.sh"; return 1; }
  kubectl get configmap -n "$scripts_namespace" "$scripts" -o json |
    jq --arg name "falkordb-scripts-$suffix" --arg namespace "$scripts_namespace" "$COPY_METADATA"'
      | .metadata.namespace = $namespace
      | del(.data["falkordb-readiness.sh"])' |
    # Server-side: the scripts are larger than the annotation a client-side
    # apply would copy them into.
    kubectl apply --server-side --force-conflicts -f - || return 1

  kubectl get componentdefinition "$servers" -o json |
    jq --arg name "$(old_servers)" --arg scripts "falkordb-scripts-$suffix" \
      --argjson delay "$COPY_PROBE_DELAY" "$COPY_METADATA"'
      | .spec.scripts[0].template = $scripts
      | (.spec.runtime.containers[] | select(.name == "falkordb") | .readinessProbe) |= (
          .exec.command = ["sh", "-c", "/scripts/falkordb-ping.sh"]
          | .initialDelaySeconds = $delay)' |
    kubectl apply -f - || return 1
  kubectl wait --for=jsonpath='{.status.phase}'=Available \
    "componentdefinition/$(old_servers)" --timeout=2m || {
    kubectl get componentdefinition "$(old_servers)" -o jsonpath='{.status}{"\n"}' >&2
    fdb_fail "$(old_servers) did not become Available"
    return 1
  }

  # The servers' redis.conf comes from a ParamConfigRenderer that names their
  # definition exactly: without one for the copy, the servers never get a
  # config and never start.
  renderer="$(kubectl get paramconfigrenderers.parameters.kubeblocks.io -o json |
    jq -r --arg def "$servers" '.items[] | select(.spec.componentDef == $def) | .metadata.name' | head -n 1)"
  [ -n "$renderer" ] || { fdb_fail "no ParamConfigRenderer names $servers"; return 1; }
  kubectl get paramconfigrenderers.parameters.kubeblocks.io "$renderer" -o json |
    jq --arg name "falkordb-pcr-$suffix" --arg def "$(old_servers)" "$COPY_METADATA"' | .spec.componentDef = $def' |
    kubectl apply -f - || return 1
  # KubeBlocks 1.2 deprecates ParamConfigRenderer and may leave its status
  # unset: wait for the phase the chart's own renderer has, if it has one.
  phase="$(kubectl get paramconfigrenderers.parameters.kubeblocks.io "$renderer" -o jsonpath='{.status.phase}')"
  if [ -n "$phase" ]; then
    kubectl wait --for=jsonpath='{.status.phase}'="$phase" \
      "paramconfigrenderers.parameters.kubeblocks.io/falkordb-pcr-$suffix" --timeout=2m || {
      fdb_fail "falkordb-pcr-$suffix did not reach $renderer's phase $phase"
      return 1
    }
  fi
  echo "$(old_servers) probes with falkordb-ping.sh and has no falkordb-readiness.sh"
}

delete_copies() {
  local suffix scripts_namespace
  suffix="$(copy_suffix)"
  kubectl delete paramconfigrenderers.parameters.kubeblocks.io "falkordb-pcr-$suffix" \
    --ignore-not-found --wait=false
  kubectl delete componentdefinition "$(old_servers)" --ignore-not-found --wait=false
  scripts_namespace="$(kubectl get configmap -A -l e2e.falkordb.com/copy-of \
    --field-selector "metadata.name=falkordb-scripts-$suffix" \
    -o jsonpath='{.items[0].metadata.namespace}' 2>/dev/null)" || return 0
  [ -z "$scripts_namespace" ] ||
    kubectl delete configmap -n "$scripts_namespace" "falkordb-scripts-$suffix" --ignore-not-found --wait=false
}

# probe_command <pod>: the falkordb container's readiness probe, on one line
probe_command() {
  kubectl get pod -n "$NAMESPACE" "$1" \
    -o jsonpath='{.spec.containers[?(@.name=="falkordb")].readinessProbe.exec.command}' | tr '\n' ' '
}

pod_uid() {
  kubectl get pod -n "$NAMESPACE" "$1" -o jsonpath='{.metadata.uid}'
}

pod_ready() {
  [ "$(kubectl get pod -n "$NAMESPACE" "$1" \
    -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" = True ]
}

# script_gone <pod>: the pod's scripts volume no longer has the readiness script
script_gone() {
  kubectl exec -n "$NAMESPACE" "$1" -c falkordb -- test ! -e /scripts/falkordb-readiness.sh
}
