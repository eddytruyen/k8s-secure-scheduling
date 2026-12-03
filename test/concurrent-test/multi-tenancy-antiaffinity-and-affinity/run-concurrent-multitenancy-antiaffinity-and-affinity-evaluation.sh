#!/usr/bin/env bash
# Concurrent counterpart of the antiaffinity-and-affinity KLASTOS harness
# (../../../../klastos/experiment1/multi-tenancy/harness-antiaffinity-and-affinity/) -
# same rationale as ../multi-tenancy-antiaffinity/'s own concurrent script
# (genuine cross-tenant temporal overlap, not sequential isolated classes).
#
# RUN_BASELINE=true adds the reactive Gatekeeper arm of
# ../multi-tenancy-antiaffinity/ (policy-antiaffinity: a validating
# constraint on the Binding rejects a bind that would put two tenants on one
# node), with that directory's config-baseline-concurrent.yaml (the same uc1
# and uc2 pods). The added same-tenant Affinity term (c2, strict: false) has
# no Gatekeeper equivalent, but a baseline has to enforce the same security
# property, not match KLASTOS term for term, and "different tenants never
# share a node" is what the binding check enforces - the same reasoning as
# the sequential ../../run-full-multitenancy-antiaffinity-and-affinity-
# evaluation.sh, which has had this baseline all along. Before 2026-12-03
# this script was KLASTOS-only.
#
# The step loop itself (threshold scaling, watcher start/stop, run.log
# capture, OK/FAILED reporting, final report generation) lives in
# ../lib/common.sh, shared by every concurrent-test variant - only the
# per-arm apply/run/delete sequence below is specific to this one.
#
# Usage:
#   ./run-concurrent-multitenancy-antiaffinity-and-affinity-evaluation.sh
#   N_STEPS="20 100 1000" ./run-concurrent-multitenancy-antiaffinity-and-affinity-evaluation.sh
#   RUN_KLASTOS=false RUN_BASELINE=true ./run-concurrent-multitenancy-antiaffinity-and-affinity-evaluation.sh

set -euo pipefail

N_STEPS="${N_STEPS:-20 100 1000}"
NODES="${NODES:-100}"
KLASTOS_REPO="${KLASTOS_REPO:-$HOME/githubrepos/klastos}"
RUN_BASELINE="${RUN_BASELINE:-false}"
RUN_KLASTOS="${RUN_KLASTOS:-true}"

# ARM=klastospc (campaign arm klastospc): the KLASTOS run uses the pre-compiled isolation harness
# (klastos experiment1/multi-tenancy/harness-isolation-precompiled/: Same + Different, both strict, on the node pool
# label topology.kubernetes.io/tenant, classes named), which UCSS pre-compiles into one pool per tenant. The
# results go to a separate root (...-klastospc-evaluation-<ts>); the step directories keep their names.
# ARM=klastospin (campaign arm klastospin): the same strict isolation rule on the segments of a Manual Reactive NSP
# built from the two node pools (klastos experiment1/multi-tenancy/harness-isolation-segments/), which UCSS v1.12
# pins once a tenant has landed (v1.12 no longer pre-compiles, and pins only on a Reactive NSP key). Results go
# to ...-klastospin-evaluation-<ts>.
ARM="${ARM:-klastos}"
case "$ARM" in klastos|klastospc|klastospin) ;; *) echo "ARM must be klastos, klastospc or klastospin, got $ARM" >&2; exit 1 ;; esac

SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
TEST_DIR=$( cd -- "$SCRIPT_DIR/../.." &> /dev/null && pwd )
HARNESS_DIR="$KLASTOS_REPO/experiment1/multi-tenancy/harness-antiaffinity-and-affinity"
RESULT_ROOT="$TEST_DIR/result/use-case/concurrent-multitenancy-antiaffinity-and-affinity-evaluation-$(date +%Y%m%d-%H%M%S)"
if [ "$ARM" != klastos ] && [ "$RUN_BASELINE" = true ]; then
  echo "ARM=$ARM runs the KLASTOS arm only (RUN_BASELINE=false)" >&2; exit 1
fi
if [ "$ARM" = klastospc ]; then
  HARNESS_DIR="$KLASTOS_REPO/experiment1/multi-tenancy/harness-isolation-precompiled"
  RESULT_ROOT="$TEST_DIR/result/use-case/concurrent-multitenancy-antiaffinity-and-affinity-klastospc-evaluation-$(date +%Y%m%d-%H%M%S)"
elif [ "$ARM" = klastospin ]; then
  HARNESS_DIR="$KLASTOS_REPO/experiment1/multi-tenancy/harness-isolation-segments"
  RESULT_ROOT="$TEST_DIR/result/use-case/concurrent-multitenancy-antiaffinity-and-affinity-klastospin-evaluation-$(date +%Y%m%d-%H%M%S)"
fi
mkdir -p "$RESULT_ROOT"

# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

echo "=== Experiment 1 CONCURRENT evaluation (multi-tenancy, anti-affinity + affinity variant) ==="
echo "Steps (N per class): $N_STEPS"
echo "Run KLASTOS:   $RUN_KLASTOS ($ARM: $HARNESS_DIR)"
echo "Run baseline: $RUN_BASELINE (Gatekeeper, reactive binding check)"
echo "Results:      $RESULT_ROOT"
echo ""

klastos_work() {
  "$HARNESS_DIR/apply-shared-policy.sh"
  "$HARNESS_DIR/apply-class-policy.sh" uc1 "$N"
  "$HARNESS_DIR/apply-class-policy.sh" uc2 "$N"

  "$TEST_DIR/clusterloader" --alsologtostderr --logtostderr=false \
      --enable-prometheus-server=true \
      --tear-down-prometheus-server=false \
      --prometheus-apiserver-scrape-port=6443 \
      --prometheus-pvc-storage-class=standard \
      --prometheus-ready-timeout=0 \
      --log_file="$STEP_DIR/klastos.log" \
      --report-dir="$STEP_DIR/measurements" \
      --testconfig="$SCRIPT_DIR/config-klastos-concurrent.yaml" \
      --nodes="$NODES" --provider=kind --kubeconfig="$HOME/.kube/config" --v=2

  "$HARNESS_DIR/delete-class-policy.sh" uc1
  "$HARNESS_DIR/delete-class-policy.sh" uc2
  "$HARNESS_DIR/delete-shared-policy.sh"
}

baseline_work() {
  POLICY_VARIANT=antiaffinity POLICY=multi-tenancy "$TEST_DIR/update-policy.sh"
  kubectl apply -f "$TEST_DIR/use-case/namespaces.yaml"

  "$TEST_DIR/clusterloader" --alsologtostderr --logtostderr=false \
      --enable-prometheus-server=true \
      --tear-down-prometheus-server=false \
      --prometheus-apiserver-scrape-port=6443 \
      --prometheus-pvc-storage-class=standard \
      --prometheus-ready-timeout=0 \
      --log_file="$STEP_DIR/baseline.log" \
      --report-dir="$STEP_DIR/measurements" \
      --testconfig="$SCRIPT_DIR/../multi-tenancy-antiaffinity/config-baseline-concurrent.yaml" \
      --nodes="$NODES" --provider=kind --kubeconfig="$HOME/.kube/config" --v=2

  kubectl delete -f "$TEST_DIR/use-case/namespaces.yaml"
  DELETE=true POLICY_VARIANT=antiaffinity POLICY=multi-tenancy "$TEST_DIR/update-policy.sh"
}

FAILED=false

for N in $N_STEPS; do
  THRESHOLD=$(concurrent_threshold_for "$N")
  echo "--- Step: N=$N per class (threshold=$THRESHOLD pods/sec, violations=$(concurrent_violations_state)) ---"

  if [ "$RUN_KLASTOS" = true ]; then
    echo "[*] KLASTOS harness (antiaffinity-and-affinity, CONCURRENT), N=$N per class"
    STEP_DIR="$RESULT_ROOT/klastos-n$N"
    if ! concurrent_run_step "$STEP_DIR" "$N" "$THRESHOLD" klastos_work; then
      FAILED=true
    fi
  fi

  if [ "$RUN_BASELINE" = true ]; then
    echo "[*] Gatekeeper baseline (reactive binding-time policy, CONCURRENT), N=$N per class"
    STEP_DIR="$RESULT_ROOT/baseline-n$N"
    if ! concurrent_run_step "$STEP_DIR" "$N" "$THRESHOLD" baseline_work; then
      FAILED=true
    fi
  fi

  if [ "$FAILED" = true ]; then
    echo ""
    echo "Stopping before larger steps — a step failed at N=$N."
    exit 1
  fi
  echo ""
done

concurrent_finalize "$RESULT_ROOT"
