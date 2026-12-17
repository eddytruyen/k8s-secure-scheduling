#!/usr/bin/env bash
# Reproduces the exact manual command sequence used to build the KWOK
# benchmark cluster for Experiment 1's evaluation work this session —
# leaner than setup-kind-kwok-test-cluster.sh, which also does things never
# actually needed here (metrics-server, ingress, a separate generic
# Prometheus-bootstrap pass): no metrics-server, no ingress. Kept as a
# separate script rather than replacing the original, since that one still
# serves other, more general uses of this repo.
#
# gatekeeper-metrics-exporter PodMonitors need the Prometheus-operator CRDs
# (PodMonitor, ServiceMonitor, ...) to already exist - previously these were
# only ever created as a side effect of the first real ClusterLoader2 run
# with --enable-prometheus-server=true (e.g. test/run-use-case-test.sh), so
# applying the PodMonitors needed a manual two-step: run one benchmark pass
# first, then `kubectl apply -f test/env/gatekeeper-metrics-exporter/`.
# BOOTSTRAP_PROMETHEUS=true automates exactly that (see Step 7 below and
# that variable's own comment for the mechanism) - set it to skip the
# manual step entirely. Left false by default since it's a genuinely
# separate concern from standing up the bare cluster.

set -euo pipefail

CONTROL_PLANE_NODES="${CONTROL_PLANE_NODES:-1}"
FAKE_NODES="${FAKE_NODES:-100}"
GATEKEEPER_VERSION="${GATEKEEPER_VERSION:-3.23.1}"
KWOK_VERSION="${KWOK_VERSION:-v0.8.0}"
NODE_IMAGE="${NODE_IMAGE:-kindest/node:v1.29.2}"
CLUSTER_NAME="${CLUSTER_NAME:-secure-sched}"

# ETCD_ON_TMPFS=true (default) puts etcd's data directory on the kind node's
# tmpfs /tmp (kubeadm etcd.local.dataDir=/tmp/etcd) instead of /var/lib/etcd.
# WHY: on this host /var inside the node is a Docker volume on /dev/vdb1, an
# OpenStack-attached network volume. dd oflag=dsync with etcd-sized 2300-byte
# writes measured 3-31 ms per synchronous write on it (and on the root disk,
# vda1, which is OpenStack-backed too), where a local disk takes well under
# 1 ms. That fsync latency produces the ~1 minute etcd stalls (etcd request
# p99 0.02 s -> 2-4 s) seen mid-sweep: outlier repeats, kube-scheduler
# leader-election losses and apiserver /livez failures.
# TRADE-OFF: etcd loses its durability. If the kind node container restarts
# (docker or host reboot) the cluster state is gone and the cluster must be
# rebuilt - fine for a disposable benchmark cluster. It uses RAM (about
# 0.5-1 GB for these runs; the node tmpfs is capped at 50% of host RAM). It
# applies equally to the baseline and KLASTOS arms; state it in the paper's
# setup section. Set ETCD_ON_TMPFS=false to keep etcd on disk.
ETCD_ON_TMPFS="${ETCD_ON_TMPFS:-true}"

# When true, Step 7 bootstraps the Prometheus-operator stack (CRDs,
# operator, Prometheus CR, Grafana) via a throwaway zero-pod ClusterLoader2
# pass (see bootstrap-prometheus-noop.yaml) and applies the
# gatekeeper-metrics-exporter PodMonitors - see the header comment above
# for why this works and what it replaces.
BOOTSTRAP_PROMETHEUS="${BOOTSTRAP_PROMETHEUS:-false}"

# KWOK_NO_DAEMONSETS=true keeps kind's two DaemonSets (kube-proxy, kindnet) off the fake KWOK nodes
# (node affinity: type NotIn [kwok]); they then run only on the real control-plane node.
# WHY: KWOK fakes a Running pod of each DaemonSet on every fake node, so the pod count grows by two per node
# (about 2000 extra pods at 1000 nodes) and Prometheus scrapes every fake kube-proxy. On the 8 GB VM an idle
# 1000-node cluster then left 630 MB free (ramp test 2026-12-17), too little for experiment 15. Default false:
# the clusters of experiments 1-14 had these pods (2 per node, 200 at 100 nodes), so only experiment 15 uses it.
KWOK_NO_DAEMONSETS="${KWOK_NO_DAEMONSETS:-false}"

SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

echo "=== KWOK benchmark cluster (manual sequence) ==="
echo "CLUSTER_NAME=$CLUSTER_NAME  CONTROL_PLANE_NODES=$CONTROL_PLANE_NODES  FAKE_NODES=$FAKE_NODES"
echo "GATEKEEPER_VERSION=$GATEKEEPER_VERSION  KWOK_VERSION=$KWOK_VERSION  NODE_IMAGE=$NODE_IMAGE"
echo "ETCD_ON_TMPFS=$ETCD_ON_TMPFS"
echo ""

# --- Step 1: kind cluster, with the control-plane metrics bind-address
# patches (needed so ClusterLoader2's Prometheus, run later by whichever
# benchmark script, can actually scrape kube-controller-manager/
# kube-scheduler/etcd — they default to 127.0.0.1-only) ---
echo "[*] Create KinD cluster ($CONTROL_PLANE_NODES control-plane node(s), image $NODE_IMAGE)"

nodes_yaml=""
for ((i = 0; i < CONTROL_PLANE_NODES; i++)); do
  nodes_yaml+="- role: control-plane
  image: ${NODE_IMAGE}
"
done

etcd_datadir_yaml=""
if [ "$ETCD_ON_TMPFS" = true ]; then
  etcd_datadir_yaml="      dataDir: /tmp/etcd"
fi

cat <<EOF | kind create cluster --config=- --wait=90s --name "$CLUSTER_NAME"
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
kubeadmConfigPatches:
- |-
  kind: ClusterConfiguration
  controllerManager:
    extraArgs:
      bind-address: 0.0.0.0
  etcd:
    local:
      extraArgs:
        listen-metrics-urls: http://0.0.0.0:2381
${etcd_datadir_yaml}
  scheduler:
    extraArgs:
      bind-address: 0.0.0.0
- |-
  kind: KubeProxyConfiguration
  metricsBindAddress: 0.0.0.0
nodes:
${nodes_yaml}
EOF

kubectl config use-context "kind-${CLUSTER_NAME}"

# --- Step 1a: confirm where etcd actually landed. An unnoticed fallback to
# /var/lib/etcd would bring the stalls back, so fail loudly. ---
if [ "$ETCD_ON_TMPFS" = true ]; then
  etcd_fs=$(docker exec "${CLUSTER_NAME}-control-plane" sh -c 'df --output=fstype /tmp/etcd | tail -n 1' 2>/dev/null || true)
  if [ "$etcd_fs" != "tmpfs" ]; then
    echo "ERROR: ETCD_ON_TMPFS=true but /tmp/etcd is on '${etcd_fs:-missing}', not tmpfs" >&2
    exit 1
  fi
  echo "[*] etcd data directory is on tmpfs (/tmp/etcd)"
fi

# --- Step 1b: widen the kube-apiserver liveness probe so a transient etcd
# fsync stall cannot get a healthy apiserver SIGKILLed mid-sweep (exit 137,
# which is NOT an OOM - see patch-apiserver-probe.sh for the full diagnosis).
# Must run on every rebuild, since each campaign experiment recreates the
# cluster from scratch and kubeadm regenerates the static pod manifest. ---
CLUSTER_NAME="$CLUSTER_NAME" bash "$SCRIPT_DIR/patch-apiserver-probe.sh"
echo ""

# --- Step 2: untaint control-plane node(s) — no real worker nodes exist in
# this topology, so Gatekeeper/monitoring pods need somewhere schedulable ---
echo "[*] Untaint control-plane node(s)"
kubectl taint nodes --all node-role.kubernetes.io/control-plane- 2>&1 || true
echo ""

# --- Step 3: restore the auth-delegator RBAC bindings kind's kubeadm
# bootstrap omits (breaks ClusterLoader2's SchedulingMetrics measurement
# otherwise — see fix-auth-delegator-rbac.yaml's own header) ---
echo "[*] Apply auth-delegator RBAC fix"
kubectl apply -f "$SCRIPT_DIR/fix-auth-delegator-rbac.yaml"
echo ""

# --- Step 4: Gatekeeper, pinned ---
echo "[*] Install Gatekeeper (pinned: $GATEKEEPER_VERSION)"
helm repo add gatekeeper https://open-policy-agent.github.io/gatekeeper/charts >/dev/null 2>&1 || true
helm repo update gatekeeper >/dev/null 2>&1 || true
helm upgrade --install gatekeeper gatekeeper/gatekeeper \
  --version "$GATEKEEPER_VERSION" \
  --namespace gatekeeper-system --create-namespace --wait --timeout 5m
echo ""

# --- Step 5: KWOK, pinned ---
echo "[*] Install KWOK (pinned: $KWOK_VERSION)"
kubectl apply -f "https://github.com/kubernetes-sigs/kwok/releases/download/${KWOK_VERSION}/kwok.yaml"
kubectl apply -f "https://github.com/kubernetes-sigs/kwok/releases/download/${KWOK_VERSION}/stage-fast.yaml"
kubectl -n kube-system rollout status deploy/kwok-controller --timeout=60s
echo ""

# --- Step 5b: kube-proxy and kindnet off the fake nodes (KWOK_NO_DAEMONSETS) ---
if [ "$KWOK_NO_DAEMONSETS" = true ]; then
  echo "[*] Keep the kube-proxy and kindnet DaemonSets off the KWOK nodes"
  for ds in kube-proxy kindnet; do
    kubectl -n kube-system patch daemonset "$ds" --type merge -p \
      '{"spec":{"template":{"spec":{"affinity":{"nodeAffinity":{"requiredDuringSchedulingIgnoredDuringExecution":{"nodeSelectorTerms":[{"matchExpressions":[{"key":"type","operator":"NotIn","values":["kwok"]}]}]}}}}}}}'
    kubectl -n kube-system rollout status daemonset "$ds" --timeout=120s
  done
  echo ""
fi

# --- Step 6: fake nodes ---
if [ "$FAKE_NODES" -gt 0 ]; then
  echo "[*] Create $FAKE_NODES fake KWOK nodes"
  "$SCRIPT_DIR/node.sh" "$FAKE_NODES"
fi
echo ""

if [ "$BOOTSTRAP_PROMETHEUS" = true ]; then
  echo "[*] Bootstrap Prometheus-operator stack (throwaway zero-pod CL2 pass)"
  CL2_PROMETHEUS_NODE_SELECTOR='node-role.kubernetes.io/control-plane: ""'
  CL2_PROMETHEUS_TOLERATE_MASTER=true
  export CL2_PROMETHEUS_NODE_SELECTOR CL2_PROMETHEUS_TOLERATE_MASTER
  "$SCRIPT_DIR/../clusterloader" --alsologtostderr --logtostderr=false \
      --enable-prometheus-server=true \
      --tear-down-prometheus-server=false \
      --prometheus-apiserver-scrape-port=6443 \
      --prometheus-pvc-storage-class=standard \
      --prometheus-ready-timeout=0 \
      --log_file=/tmp/bootstrap-prometheus.log \
      --report-dir=/tmp/bootstrap-prometheus-report \
      --testconfig="$SCRIPT_DIR/bootstrap-prometheus-noop.yaml" \
      --nodes="$FAKE_NODES" --provider=kind --kubeconfig="$HOME/.kube/config" --v=2
  unset CL2_PROMETHEUS_NODE_SELECTOR CL2_PROMETHEUS_TOLERATE_MASTER
  echo ""

  echo "[*] Apply gatekeeper-metrics-exporter PodMonitors"
  kubectl apply -f "$SCRIPT_DIR/gatekeeper-metrics-exporter/"
  echo ""
fi

echo "=== Cluster ready ==="
echo "Verify with: kubectl get nodes"
echo "             kubectl -n gatekeeper-system get pods"
if [ "$BOOTSTRAP_PROMETHEUS" = true ]; then
  echo "             kubectl -n monitoring get pods"
else
  echo ""
  echo "Prometheus-operator CRDs (needed for gatekeeper-metrics-exporter"
  echo "PodMonitors) do not exist yet — run a benchmark pass first, e.g.:"
  echo "  cd ../ && TEST=data-sovereignty NODES=$FAKE_NODES ./run-use-case-test.sh"
  echo "then:"
  echo "  kubectl apply -f $SCRIPT_DIR/gatekeeper-metrics-exporter/"
  echo "or re-run this script with BOOTSTRAP_PROMETHEUS=true to automate both steps."
fi
