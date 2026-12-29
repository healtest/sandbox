#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

# Load KEY=VALUE pairs from .env without overriding already-exported variables.
load_env_file() {
    local env_file="$1"
    [[ -f "$env_file" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        [[ "$line" != *=* ]] && continue
        local key="${line%%=*}"
        local val="${line#*=}"
        key="$(printf '%s' "$key" | tr -d '[:space:]')"
        [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
        if [[ -z "${!key+x}" ]]; then
            if (( ${#val} >= 2 )) && { [[ "$val" == \"*\" ]] || [[ "$val" == \'*\' ]]; }; then
                val="${val:1:${#val}-2}"
            fi
            export "${key}=${val}"
        fi
    done < "$env_file"
}

if [[ -f "$DIR/.env" ]]; then
    load_env_file "$DIR/.env"
elif [[ -f "$DIR/../.env" ]]; then
    load_env_file "$DIR/../.env"
fi

K8S_RUNTIME="${K8S_RUNTIME:-kind}"
CLUSTER_NAME="${CLUSTER_NAME:-healtest-demo}"
AGENT_NAMESPACE="${AGENT_NAMESPACE:-healtest-system}"
DEMO_NAMESPACE="healtest-demo"
HELM_RELEASE="${HELM_RELEASE:-healtest-agent}"
ENABLE_POD_NETEM="${ENABLE_POD_NETEM:-true}"
DEMO_HOST_PORT="${DEMO_HOST_PORT:-8089}"

if [[ "$K8S_RUNTIME" != "kind" && "$K8S_RUNTIME" != "k3s" ]]; then
    echo "Error: unsupported K8S_RUNTIME='$K8S_RUNTIME' (expected 'kind' or 'k3s')." >&2
    exit 1
fi

if [[ -z "${HEALTEST_C2_URL:-}" ]]; then
    if [[ "$K8S_RUNTIME" == "k3s" ]]; then
        HEALTEST_C2_URL="ws://127.0.0.1:8080/ws/agent"
    else
        HEALTEST_C2_URL="ws://host.docker.internal:8080/ws/agent"
    fi
fi

if [[ -z "${HEALTEST_API_KEY:-}" || "$HEALTEST_API_KEY" == "<paste-"* ]]; then
    echo "Error: HEALTEST_API_KEY is required." >&2
    echo "Copy k8s-kind/.env.example to k8s-kind/.env (or configure sandbox/.env) and set HEALTEST_API_KEY and HEALTEST_C2_URL." >&2
    exit 1
fi

if [[ -z "${ALLOW_INSECURE_WS:-}" ]]; then
    if [[ "$HEALTEST_C2_URL" == ws://* ]]; then
        ALLOW_INSECURE_WS="true"
    else
        ALLOW_INSECURE_WS="false"
    fi
fi

require_cmd() {
    local cmd="$1"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: required prerequisite '$cmd' is not installed or not in PATH." >&2
        exit 1
    fi
}

echo "=========================================================="
echo "  HealTest: Local Kubernetes Demo Lab ($K8S_RUNTIME)"
echo "=========================================================="

echo "[1/6] Checking prerequisites..."
require_cmd kubectl
require_cmd helm
if [[ "$K8S_RUNTIME" == "kind" ]]; then
    require_cmd docker
    require_cmd kind
else
    require_cmd k3s
    if [[ -z "${KUBECONFIG:-}" && -r /etc/rancher/k3s/k3s.yaml ]]; then
        export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    fi
fi

KUBECTL_ARGS=()
HELM_ARGS=()

echo "[2/6] Preparing cluster '$CLUSTER_NAME' ($K8S_RUNTIME)..."
if [[ "$K8S_RUNTIME" == "kind" ]]; then
    if kind get clusters 2>/dev/null | grep -Fxq "$CLUSTER_NAME"; then
        echo "  [OK] Reusing existing kind cluster '$CLUSTER_NAME'"
    else
        kind create cluster --name "$CLUSTER_NAME" --config "$DIR/kind-config.yaml"
    fi
    KUBECTL_ARGS+=(--context "kind-${CLUSTER_NAME}")
    HELM_ARGS+=(--kube-context "kind-${CLUSTER_NAME}")
else
    if ! kubectl cluster-info >/dev/null 2>&1; then
        echo "Error: k3s cluster is not reachable via kubectl (check KUBECONFIG or start k3s)." >&2
        exit 1
    fi
    echo "  [OK] Connected to local k3s cluster"
fi

echo "[3/6] Deploying 2-replica demo-api workload into namespace '$DEMO_NAMESPACE'..."
kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} apply -f "$DIR/manifests/demo-workload.yaml"
kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} rollout status deployment/demo-api -n "$DEMO_NAMESPACE" --timeout=120s
kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} wait --for=condition=Ready pod -l app=demo-api -n "$DEMO_NAMESPACE" --timeout=120s

echo "[4/6] Creating namespace '$AGENT_NAMESPACE' and agent secrets..."
kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} create namespace "$AGENT_NAMESPACE" --dry-run=client -o yaml | kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} apply -f -

kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} create secret generic healtest-agent-key \
    --namespace "$AGENT_NAMESPACE" \
    --from-literal="HEALTEST_API_KEY=${HEALTEST_API_KEY}" \
    --dry-run=client -o yaml | kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} apply -f -

HELM_PULL_SECRET_ARGS=()
if [[ -n "${GHCR_TOKEN:-}" ]]; then
    if [[ -z "${GHCR_USERNAME:-}" ]]; then
        echo "Error: GHCR_USERNAME must be set whenever GHCR_TOKEN is provided." >&2
        exit 1
    fi
    kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} create secret docker-registry ghcr-pull-secret \
        --namespace "$AGENT_NAMESPACE" \
        --docker-server="ghcr.io" \
        --docker-username="$GHCR_USERNAME" \
        --docker-password="$GHCR_TOKEN" \
        --dry-run=client -o yaml | kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} apply -f -
    HELM_PULL_SECRET_ARGS+=(--set "imagePullSecrets[0].name=ghcr-pull-secret")
    echo "  [OK] Configured private GHCR pull secret 'ghcr-pull-secret'"
fi

TEMP_CHART_DIR=""
cleanup_tmp() {
    if [[ -n "$TEMP_CHART_DIR" && -d "$TEMP_CHART_DIR" ]]; then
        rm -rf "$TEMP_CHART_DIR"
    fi
}
trap cleanup_tmp EXIT

CHART_REF="${HEALTEST_AGENT_CHART:-}"
if [[ -z "$CHART_REF" ]]; then
    LOCAL_SIBLING_CHART="$DIR/../../chaos-agent/deploy/helm/healtest-agent"
    if [[ -f "$LOCAL_SIBLING_CHART/Chart.yaml" ]]; then
        CHART_REF="$LOCAL_SIBLING_CHART"
    else
        require_cmd git
        TEMP_CHART_DIR="$(mktemp -d)"
        echo "  [INFO] Fetching public healtest-agent Helm chart from github.com/HealTest/chaos-agent..."
        git clone --depth 1 https://github.com/HealTest/chaos-agent.git "$TEMP_CHART_DIR/chaos-agent" >/dev/null 2>&1
        CHART_REF="$TEMP_CHART_DIR/chaos-agent/deploy/helm/healtest-agent"
    fi
fi

echo "[5/6] Installing/upgrading '$HELM_RELEASE' Helm chart (scoped to namespace '$DEMO_NAMESPACE')..."
HELM_SET_ARGS=(
    --namespace "$AGENT_NAMESPACE"
    --set "c2.url=${HEALTEST_C2_URL}"
    --set "c2.allowInsecureWs=${ALLOW_INSECURE_WS}"
    --set "c2.existingSecret=healtest-agent-key"
    --set "kubernetes.clusterName=${CLUSTER_NAME}"
    --set "kubernetes.targetNamespaces={${DEMO_NAMESPACE}}"
    --set "rbac.clusterWide=false"
)

if [[ -n "${AGENT_VERSION:-}" ]]; then
    HELM_SET_ARGS+=(--set "image.tag=${AGENT_VERSION}")
fi

if [[ "$ENABLE_POD_NETEM" == "true" ]]; then
    HELM_SET_ARGS+=(
        --set "hostPID=true"
        --set "mountCgroupFs=true"
        --set "securityContext.privileged=true"
    )
fi

helm ${HELM_ARGS[@]+"${HELM_ARGS[@]}"} upgrade --install "$HELM_RELEASE" "$CHART_REF" \
    "${HELM_SET_ARGS[@]}" \
    ${HELM_PULL_SECRET_ARGS[@]+"${HELM_PULL_SECRET_ARGS[@]}"}

echo "[6/6] Waiting for healtest-agent DaemonSet pod to become Ready..."
kubectl ${KUBECTL_ARGS[@]+"${KUBECTL_ARGS[@]}"} rollout status daemonset \
    -n "$AGENT_NAMESPACE" \
    -l "app.kubernetes.io/instance=${HELM_RELEASE}" \
    --timeout=120s

if [[ "$K8S_RUNTIME" == "kind" ]] && command -v curl >/dev/null 2>&1; then
    if curl -sf --max-time 3 "http://127.0.0.1:${DEMO_HOST_PORT}/healthz" | grep -q '"status":"ok"'; then
        echo "  [OK] Demo API reachable at http://127.0.0.1:${DEMO_HOST_PORT}/healthz"
    else
        echo "  [WARN] http://127.0.0.1:${DEMO_HOST_PORT}/healthz did not answer yet; check pod status with kubectl."
    fi
fi

echo ""
echo "=========================================================="
echo "  HealTest Kubernetes Demo Lab Ready!"
echo "  • Runtime / Cluster: ${K8S_RUNTIME} (${CLUSTER_NAME})"
echo "  • Target Namespace:  ${DEMO_NAMESPACE} (2/2 demo-api pods Ready)"
echo "  • Agent Namespace:   ${AGENT_NAMESPACE} (least-privilege RBAC)"
echo "  • C2 Target URL:     ${HEALTEST_C2_URL}"
if [[ "$K8S_RUNTIME" == "kind" ]]; then
    echo "  • Demo Health URL:   http://127.0.0.1:${DEMO_HOST_PORT}/healthz"
else
    echo "  • Demo Health URL:   http://127.0.0.1:30088/healthz"
fi
echo ""
echo "  Try these live demos in the HealTest Console:"
echo "  1. Kill a demo-api pod in Topology -> Kubernetes Pods -> watch Kubernetes spin up a replacement in <3s while /healthz stays 200 OK."
echo "  2. Inject +100ms Pod Network Latency -> watch /healthz latency climb and auto-rollback after 15s."
echo ""
echo "  Teardown: ./teardown-k8s-lab.sh"
echo "=========================================================="
