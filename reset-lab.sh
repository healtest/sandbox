#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
cd "$DIR"

HARD_RESET=false
for arg in "$@"; do
    case "$arg" in
        --hard)
            HARD_RESET=true
            ;;
        -h|--help)
            echo "Usage: $0 [--hard]"
            echo "  (default)  Restore BGP neighbors on router-1, flush tc/iptables rules in sandbox-chaos-agent, and verify."
            echo "  --hard     Recreate the full Compose stack (docker compose down && docker compose up -d) and verify."
            exit 0
            ;;
        *)
            echo "Error: unknown option '$arg'" >&2
            echo "Usage: $0 [--hard]" >&2
            exit 1
            ;;
    esac
done

if [[ "$HARD_RESET" == "true" ]]; then
    echo "=== Hard-resetting HealTest Sandbox (recreating containers) ==="
    docker compose down
    docker compose up --build -d
    "$DIR/verify-lab.sh"
    exit 0
fi

echo "=== Soft-resetting HealTest Sandbox ==="

echo "[1/3] Restoring BGP neighbors on router-1 (AS 65001)..."
docker exec router-1 vtysh \
    -c "configure terminal" \
    -c "router bgp 65001" \
    -c "no neighbor 10.10.10.12 shutdown" \
    -c "no neighbor 10.10.10.13 shutdown"

echo "[2/3] Flushing active tc qdiscs and iptables OUTPUT rules in sandbox-chaos-agent..."
default_iface=$(docker exec sandbox-chaos-agent ip route show default 2>/dev/null | awk '{print $5}' | head -n1 || true)
if [[ -n "$default_iface" ]]; then
    docker exec sandbox-chaos-agent tc qdisc del dev "$default_iface" root 2>/dev/null || true
fi
docker exec sandbox-chaos-agent tc qdisc del dev eth0 root 2>/dev/null || true
docker exec sandbox-chaos-agent iptables -F OUTPUT 2>/dev/null || true
docker exec sandbox-chaos-agent iptables -t nat -F OUTPUT 2>/dev/null || true

echo "[3/3] Re-verifying baseline BGP convergence and health..."
"$DIR/verify-lab.sh"
