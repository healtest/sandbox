#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

BGP_TIMEOUT_SEC="${BGP_TIMEOUT_SEC:-30}"
ROUTE_TIMEOUT_SEC="${ROUTE_TIMEOUT_SEC:-10}"
HTTP_TIMEOUT_SEC="${HTTP_TIMEOUT_SEC:-20}"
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
SERVICES=("router-1" "router-2" "router-3" "demo-app" "edge-firewall" "sandbox-chaos-agent")

check_bgp_established() {
    local json_input="$1"
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$json_input" | jq -e '
            (.ipv4Unicast.peers // .peers // {}) |
            (.["10.10.10.12"].state == "Established") and
            (.["10.10.10.12"].remoteAs == 65002) and
            (.["10.10.10.13"].state == "Established") and
            (.["10.10.10.13"].remoteAs == 65003)
        ' >/dev/null 2>&1
    elif command -v python3 >/dev/null 2>&1; then
        printf '%s' "$json_input" | python3 -c '
import json, sys
data = json.load(sys.stdin)
peers = (data.get("ipv4Unicast") or {}).get("peers") or data.get("peers") or {}
p2 = peers.get("10.10.10.12") or {}
p3 = peers.get("10.10.10.13") or {}
ok = (
    p2.get("state") == "Established"
    and p2.get("remoteAs") == 65002
    and p3.get("state") == "Established"
    and p3.get("remoteAs") == 65003
)
sys.exit(0 if ok else 1)
' >/dev/null 2>&1
    else
        echo "[FAIL] Either jq or python3 is required to parse FRR JSON output." >&2
        exit 1
    fi
}

check_primary_route() {
    local json_input="$1"
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$json_input" | jq -e '
            (.["10.10.10.254/32"] // .["10.10.10.254"] // []) |
            any(.[]; .selected == true and any(.nexthops[]?; .ip == "10.10.10.12" and (.active // true)))
        ' >/dev/null 2>&1
    elif command -v python3 >/dev/null 2>&1; then
        printf '%s' "$json_input" | python3 -c '
import json, sys
data = json.load(sys.stdin)
routes = data.get("10.10.10.254/32") or data.get("10.10.10.254") or []
ok = any(
    r.get("selected") is True
    and any(
        nh.get("ip") == "10.10.10.12" and nh.get("active", True)
        for nh in (r.get("nexthops") or [])
    )
    for r in routes
)
sys.exit(0 if ok else 1)
' >/dev/null 2>&1
    else
        echo "[FAIL] Either jq or python3 is required to parse FRR JSON output." >&2
        exit 1
    fi
}

echo "=== HealTest Sandbox Verification ==="

echo "[1/4] Checking container status..."
for svc in "${SERVICES[@]}"; do
    status=$(docker inspect -f '{{.State.Status}}' "$svc" 2>/dev/null || echo "missing")
    restarting=$(docker inspect -f '{{.State.Restarting}}' "$svc" 2>/dev/null || echo "false")
    if [[ "$status" != "running" || "$restarting" == "true" ]]; then
        echo "[FAIL] Container '$svc' is not healthy (status=$status, restarting=$restarting)." >&2
        { docker logs --tail 20 "$svc" 2>&1 || true; } >&2
        exit 1
    fi
    echo "  [OK] $svc is running"
done

echo "[2/4] Waiting for eBGP sessions on router-1 (AS 65001) to reach Established (timeout ${BGP_TIMEOUT_SEC}s)..."
bgp_ok=false
elapsed=0
while (( elapsed < BGP_TIMEOUT_SEC )); do
    bgp_json=$(docker exec router-1 vtysh -c "show ip bgp summary json" 2>/dev/null || true)
    if [[ -n "$bgp_json" ]] && check_bgp_established "$bgp_json"; then
        bgp_ok=true
        break
    fi
    sleep 1
    elapsed=$((elapsed + 1))
done

if [[ "$bgp_ok" != "true" ]]; then
    echo "[FAIL] BGP peers 10.10.10.12 (AS 65002) and 10.10.10.13 (AS 65003) did not reach Established within ${BGP_TIMEOUT_SEC}s." >&2
    { docker exec router-1 vtysh -c "show ip bgp summary" 2>&1 || true; } >&2
    exit 1
fi
echo "  [OK] Both BGP peers established: 10.10.10.12 (AS 65002) & 10.10.10.13 (AS 65003)"

echo "[3/4] Verifying primary BGP route to 10.10.10.254 prefers 10.10.10.12 (Local-Pref 200)..."
route_ok=false
elapsed=0
while (( elapsed < ROUTE_TIMEOUT_SEC )); do
    route_json=$(docker exec router-1 vtysh -c "show ip route 10.10.10.254 json" 2>/dev/null || true)
    if [[ -n "$route_json" ]] && check_primary_route "$route_json"; then
        route_ok=true
        break
    fi
    sleep 1
    elapsed=$((elapsed + 1))
done

if [[ "$route_ok" != "true" ]]; then
    echo "[FAIL] Active route to 10.10.10.254 does not prefer primary next-hop 10.10.10.12." >&2
    { docker exec router-1 vtysh -c "show ip route 10.10.10.254" 2>&1 || true; } >&2
    exit 1
fi
echo "  [OK] Route 10.10.10.254/32 active via primary next-hop 10.10.10.12"

echo "[4/4] Verifying ICMP/HTTP reachability and sandbox-chaos-agent health..."
if ! docker exec sandbox-chaos-agent ping -c 2 -W 2 10.10.10.254 >/dev/null 2>&1; then
    echo "[FAIL] sandbox-chaos-agent cannot ping edge-firewall (10.10.10.254)." >&2
    exit 1
fi
echo "  [OK] sandbox-chaos-agent reached 10.10.10.254 via ICMP"

http_ok=false
elapsed=0
while (( elapsed < HTTP_TIMEOUT_SEC )); do
    if docker exec sandbox-chaos-agent timeout 3 bash -c '
        exec 3<>/dev/tcp/10.10.10.254/8080
        printf "GET /health HTTP/1.0\r\nHost: 10.10.10.254\r\nConnection: close\r\n\r\n" >&3
        resp=$(cat <&3)
        exec 3>&-
        printf "%s" "$resp" | grep -q "200 OK" && printf "%s" "$resp" | grep -q "\"status\":\"ok\""
    ' >/dev/null 2>&1; then
        http_ok=true
        break
    fi
    sleep 1
    elapsed=$((elapsed + 1))
done

if [[ "$http_ok" != "true" ]]; then
    echo "[FAIL] sandbox-chaos-agent could not reach http://10.10.10.254:8080/health within ${HTTP_TIMEOUT_SEC}s." >&2
    { docker logs --tail 20 edge-firewall 2>&1 || true; } >&2
    { docker logs --tail 20 demo-app 2>&1 || true; } >&2
    exit 1
fi
echo "  [OK] sandbox-chaos-agent reached http://10.10.10.254:8080/health (HTTP 200)"

if command -v curl >/dev/null 2>&1; then
    if ! curl -sf --max-time 3 "http://127.0.0.1:${DEMO_APP_PORT}/health" | grep -q '"status":"ok"'; then
        echo "[FAIL] Host check failed for http://127.0.0.1:${DEMO_APP_PORT}/health." >&2
        exit 1
    fi
    echo "  [OK] Host reached http://127.0.0.1:${DEMO_APP_PORT}/health (HTTP 200)"
fi

restart_count=$(docker inspect -f '{{.RestartCount}}' sandbox-chaos-agent 2>/dev/null || echo "0")
agent_logs=$(docker logs --tail 50 sandbox-chaos-agent 2>&1 || true)

if printf '%s\n' "$agent_logs" | grep -Eq "Connected successfully to C2 Server|Sent registration message"; then
    echo "  [OK] sandbox-chaos-agent connected and registered with HealTest C2"
elif (( restart_count >= 3 )); then
    echo "[FAIL] sandbox-chaos-agent is crash-looping (restarts=$restart_count)." >&2
    printf '%s\n' "$agent_logs" | tail -n 20 >&2
    exit 1
elif printf '%s\n' "$agent_logs" | grep -Eq "Connection failed|connection refused|C2 connection lost|dial tcp"; then
    echo "  [WARN] sandbox-chaos-agent is running, but C2 server is unreachable (start HealTest C2 or verify HEALTEST_C2_URL in .env)."
else
    echo "  [WARN] sandbox-chaos-agent is running, but no C2 registration confirmation seen in recent logs yet."
fi

echo "=== Sandbox Verification PASSED ==="
