#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
cd "$DIR"

if [[ ! -f "$DIR/.env" && -z "${HEALTEST_API_KEY:-}" ]]; then
    echo "Error: $DIR/.env not found." >&2
    echo "Create it first with: cp .env.example .env" >&2
    echo "Then set HEALTEST_API_KEY (and HEALTEST_C2_URL if needed) before re-running ./run-lab.sh." >&2
    exit 1
fi

if [[ -z "${DEMO_APP_PORT:-}" && -f "$DIR/.env" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ "$line" =~ ^[[:space:]]*DEMO_APP_PORT[[:space:]]*=(.*)$ ]]; then
            val="${BASH_REMATCH[1]}"
            val="${val#\"}"
            val="${val%\"}"
            val="${val#\'}"
            val="${val%\'}"
            DEMO_APP_PORT="$val"
        fi
    done < "$DIR/.env"
fi
DEMO_APP_PORT="${DEMO_APP_PORT:-8088}"

echo "=========================================================="
echo "  HealTest: Multi-Hop FRRouting Dual-Path Sandbox Demo   "
echo "=========================================================="
echo ""
echo "[1/3] Starting virtual FRR mesh (router-1, router-2, router-3, edge-firewall, demo-app, sandbox-chaos-agent)..."
docker compose up --build -d

echo ""
echo "[2/3] Verifying BGP convergence and sandbox health..."
"$DIR/verify-lab.sh"

echo ""
echo "[3/3] Current BGP summary and active route on router-1 (AS 65001):"
docker exec router-1 vtysh -c "show ip bgp summary" || true
echo ""
docker exec router-1 vtysh -c "show ip route 10.10.10.254" || true

echo ""
echo "=========================================================="
echo "  Sandbox Ready!"
echo "  • Primary Path: router-2 (10.10.10.12) [Local-Pref: 200]"
echo "  • Backup Path:  router-3 (10.10.10.13) [Local-Pref: 100]"
echo "  • Demo HTTP:    http://10.10.10.254:8080/health (lab)"
echo "                  http://127.0.0.1:${DEMO_APP_PORT:-8088}/health (host)"
echo "=========================================================="
