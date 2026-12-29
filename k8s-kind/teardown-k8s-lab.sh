#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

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

if [[ "$K8S_RUNTIME" != "kind" && "$K8S_RUNTIME" != "k3s" ]]; then
    echo "Error: unsupported K8S_RUNTIME='$K8S_RUNTIME' (expected 'kind' or 'k3s')." >&2
    exit 1
fi

echo "=========================================================="
echo "  Tearing Down HealTest Kubernetes Demo Lab ($K8S_RUNTIME)"
echo "=========================================================="

if [[ "$K8S_RUNTIME" == "kind" ]]; then
    if command -v kind >/dev/null 2>&1 && kind get clusters 2>/dev/null | grep -Fxq "$CLUSTER_NAME"; then
        if command -v helm >/dev/null 2>&1; then
            echo "[1/2] Uninstalling Helm release '$HELM_RELEASE'..."
            helm --kube-context "kind-${CLUSTER_NAME}" uninstall "$HELM_RELEASE" -n "$AGENT_NAMESPACE" >/dev/null 2>&1 || true
        fi
        echo "[2/2] Deleting kind cluster '$CLUSTER_NAME'..."
        kind delete cluster --name "$CLUSTER_NAME"
    else
        echo "[OK] kind cluster '$CLUSTER_NAME' is already absent."
    fi
else
    if [[ -z "${KUBECONFIG:-}" && -r /etc/rancher/k3s/k3s.yaml ]]; then
        export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    fi
    if command -v helm >/dev/null 2>&1; then
        echo "[1/2] Uninstalling Helm release '$HELM_RELEASE'..."
        helm uninstall "$HELM_RELEASE" -n "$AGENT_NAMESPACE" >/dev/null 2>&1 || true
    fi
    if command -v kubectl >/dev/null 2>&1; then
        echo "[2/2] Removing namespaces '$AGENT_NAMESPACE' and '$DEMO_NAMESPACE'..."
        kubectl delete namespace "$AGENT_NAMESPACE" "$DEMO_NAMESPACE" --ignore-not-found=true --wait=true
    fi
fi

echo "=== HealTest Kubernetes Demo Lab removed cleanly ==="
