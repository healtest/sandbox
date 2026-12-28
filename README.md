# HealTest Sandbox

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

A zero-risk, isolated Docker Compose lab (`10.10.10.0/24`) for evaluating **HealTest** against a real 3-router **FRRouting (FRR)** dual-path eBGP topology and a live HTTP echo/health target service (`demo-app`)—without touching production infrastructure. Runs identically on `linux/amd64` and `linux/arm64` (including Apple Silicon and Raspberry Pi 5).

## Overview & Topology

```text
                       ┌────────────────────────────────────┐
                       │      HealTest Control Plane        │
                       │       (C2 Server & Console)        │
                       └─────────────────▲──────────────────┘
                                         │ Outbound ws:// or wss://
                                         │ (/ws/agent + ht_live_... key)
                       ┌─────────────────┴──────────────────┐
                       │        sandbox-chaos-agent         │
                       │            10.10.10.10             │
                       │    (ghcr.io/healtest/chaos-agent)  │
                       └─────────────────┬──────────────────┘
                                         │
 ┌───────────────────────── lab-network (10.10.10.0/24) ─────────────────────────┐
 │                                                                               │
 │                      ┌───────────────────────────────┐                        │
 │                      │           router-1            │                        │
 │                      │   10.10.10.11  |  AS 65001    │                        │
 │                      │   Loopback: 1.1.1.1/32        │                        │
 │                      │   route-map PREFER_PRIMARY    │                        │
 │                      └───────┬───────────────┬───────┘                        │
 │             Primary (LP 200) │               │ Backup (LP 100)                │
 │                              ▼               ▼                                │
 │              ┌───────────────────────┐   ┌───────────────────────┐            │
 │              │       router-2        │   │       router-3        │            │
 │              │ 10.10.10.12 | AS65002 │   │ 10.10.10.13 | AS65003 │            │
 │              │ Loopback: 2.2.2.2/32  │   │ Loopback: 3.3.3.3/32  │            │
 │              │ Adv: 10.10.10.254/32  │   │ Adv: 10.10.10.254/32  │            │
 │              └───────────┬───────────┘   └───────────┬───────────┘            │
 │                          └─────────────┬─────────────┘                        │
 │                                        ▼                                      │
 │                      ┌───────────────────────────────┐                        │
 │                      │         edge-firewall         │                        │
 │                      │         10.10.10.254          │                        │
 │                      │   TCP :8080 ──▶ 10.10.10.200  │                        │
 │                      └───────────────┬───────────────┘                        │
 │                                      ▼                                        │
 │                      ┌───────────────────────────────┐                        │
 │                      │           demo-app            │                        │
 │                      │       10.10.10.200:8088       │                        │
 │                      │   /health  |  /echo?delay_ms  │                        │
 │                      └───────────────┬───────────────┘                        │
 └──────────────────────────────────────┼────────────────────────────────────────┘
                                        │ Host loopback
                                        ▼
                            http://127.0.0.1:8088/health
```

### Lab Inventory

| Container | Static IP | Role / BGP Config |
| :--- | :--- | :--- |
| `sandbox-chaos-agent` | `10.10.10.10` | Pre-built `ghcr.io/healtest/chaos-agent` running ICMP/HTTP probes, `tc`/`iptables` faults, and `vtysh` BGP actions |
| `router-1` | `10.10.10.11` | Edge router (`AS 65001`, loopback `1.1.1.1/32`); `route-map PREFER_PRIMARY` sets `Local-Pref 200` on `10.10.10.12` |
| `router-2` | `10.10.10.12` | Primary transit router (`AS 65002`, loopback `2.2.2.2/32`) advertising `10.10.10.254/32` |
| `router-3` | `10.10.10.13` | Backup transit router (`AS 65003`, loopback `3.3.3.3/32`) advertising `10.10.10.254/32` |
| `edge-firewall` | `10.10.10.254` | Target edge node (`mirror.gcr.io/library/alpine:3.21`) answering ICMP and forwarding `:8080` → `10.10.10.200:8088` |
| `demo-app` | `10.10.10.200` | Minimal non-root Go stdlib HTTP service (`:8088`, mapped to `127.0.0.1:${DEMO_APP_PORT:-8088}`) serving `/`, `/health`, and `/echo` |

## Prerequisites

- **Docker Engine** and **Docker Compose v2** (`linux/amd64` or `linux/arm64`)
- A running **HealTest** control plane and an agent-scoped API key (`ht_live_...`, created under **Settings → Security → API Keys** with `agent` scope)
- `jq` or `python3` installed locally for `./verify-lab.sh` FRR JSON parsing
- **GHCR authentication (while private):** If `ghcr.io/healtest/chaos-agent` is private, authenticate once with a read-only `read:packages` GitHub PAT before running `./run-lab.sh`:
  ```bash
  echo "$GHCR_READ_PAT" | docker login ghcr.io -u <github-user> --password-stdin
  ```

## 3-Step Quickstart

### 1. Configure `.env`

```bash
cp .env.example .env
```

Edit `.env` and set your control-plane URL and agent API key:
- `HEALTEST_C2_URL` — `ws://host.docker.internal:8080/ws/agent` (local C2) or `wss://<your-c2-host>/ws/agent` (remote TLS C2)
- `HEALTEST_API_KEY` — your `ht_live_...` (`agent`-scoped) API key
- `ALLOW_INSECURE_WS` — `true` only for local non-TLS `ws://` development; set `false` when using `wss://`
- `DEMO_APP_PORT` — optional host loopback port for `demo-app` (default `8088`)

### 2. Start the Lab

```bash
./run-lab.sh
```

This builds `demo-app`, boots all 6 containers on `10.10.10.0/24`, waits for both eBGP sessions to reach `Established`, verifies the primary route prefers `10.10.10.12` (`Local-Pref 200`), and confirms HTTP `200 OK` from `demo-app`.

### 3. Verify Health & Live Registration

```bash
./verify-lab.sh
curl -sf http://127.0.0.1:8088/health
```

Open your HealTest console (`/monitor` and `/topology`) and confirm agent **`router-1-probe`** is registered and reporting **`UP`** against `10.10.10.254`.

---

## 3 Guided Demo Walkthroughs

### Demo 1 — Dual-Path BGP Failover

Watch FRRouting converge automatically from Primary (`router-2`, AS `65002`) to Backup (`router-3`, AS `65003`) while `demo-app` stays online.

1. **Before:** Confirm `router-1` routes `10.10.10.254/32` via `10.10.10.12`:
   ```bash
   docker exec router-1 vtysh -c "show ip route 10.10.10.254"
   ```
   In the HealTest console, active next-hop displays **`10.10.10.12`** (`router-2` Primary) with **2** established BGP peers.
2. **During:** In **Chaos Studio** (`/chaos`) or **Overview** (`/monitor`), select agent `router-1-probe` and click **Switch to Backup Router** (`simulate_primary_link_cut`).
   - Verify failover on `router-1`:
     ```bash
     docker exec router-1 vtysh -c "show ip bgp summary"
     docker exec router-1 vtysh -c "show ip route 10.10.10.254"
     ```
   - Expected telemetry: peer `10.10.10.12` enters `Idle (Admin)`, active next-hop shifts immediately to **`10.10.10.13`** (`router-3` Backup), convergence time (ms) is recorded, and `demo-app` remains reachable:
     ```bash
     curl -sf http://127.0.0.1:8088/health
     ```
3. **After:** Click **Restore Traffic** (`restore_traffic`) or **Restore BGP Peer** (`restore_bgp_peer`) in the console (or run `./reset-lab.sh`). Peer `10.10.10.12` re-establishes and `route-map PREFER_PRIMARY` (`Local-Pref 200`) swings traffic back to `router-2`.

### Demo 2 — 20% Packet Loss Impairment (ICMP & HTTP Probes)

Observe real packet degradation against both ICMP and live HTTP endpoints behind the BGP prefix.

1. **Before:** Switch `router-1-probe`'s target in the HealTest console to HTTP probing against `http://10.10.10.254:8080/health` (or keep default ICMP `10.10.10.254`), and confirm steady low-millisecond responses (`HTTP 200 OK`):
   ```bash
   curl -sf "http://127.0.0.1:8088/echo?delay_ms=100"
   ```
2. **During:** In **Chaos Studio** (`/chaos`), trigger **Packet Loss (20%)** (`inject_packet_loss` via `tc netem`).
   - Expected telemetry: live latency/jitter rises with intermittent `DEGRADED`/`DROP` probe samples across ICMP and `http://10.10.10.254:8080/health` as retransmissions occur.
   - Optional inspection inside the agent container:
     ```bash
     docker exec sandbox-chaos-agent tc qdisc show dev eth0
     ```
3. **After:** Click **Clear Packet Loss** (`clear_packet_loss`) or **Restore Traffic** (`restore_traffic`). `tc qdisc` clears cleanly and probes return to steady `UP` / `HTTP 200 OK`.

### Demo 3 — 15-Second Safety Fuse Auto-Rollback

Verify that `sandbox-chaos-agent` automatically restores normal traffic without operator intervention—even if you stop interacting or lose C2 connectivity.

1. **Before:** Confirm baseline latency is `< 5ms` on `/monitor` (or watch live terminal pings with `./telemetry.sh`).
2. **During:** In **Chaos Studio** (`/chaos`), set the **Auto-Stop Timer** to **`15s`** (matching the agent's default `DEFAULT_SAFETY_FUSE_SEC=15`) and click **Inject Latency** (`+100ms` via `tc netem`).
   - Take your hands off the keyboard—do **not** click restore.
   - *(Optional C2-disconnect test)* Stop your local C2 server briefly during the fault; the agent's `DISCONNECT_ROLLBACK_SEC=15` dead-man's switch still clears `tc netem` locally and queues a `RollbackAck` (`reason: "c2_disconnected"`) to deliver on reconnect.
3. **After:** After 15 seconds, latency drops automatically back to `< 5ms`, `tc qdisc show dev eth0` shows no active `netem` rule, and **Activity Logs** (`/logs`) records an automated **`rollback_ack`** entry (`reason=fuse_expired` or `reason=c2_disconnected`, `success=true`).

---

## Helper Scripts & Reset

| Script | Purpose |
| :--- | :--- |
| `./run-lab.sh` | Build `demo-app`, start all 6 lab containers, run `./verify-lab.sh`, and print BGP summary |
| `./verify-lab.sh` | Check all 6 containers, eBGP `Established` peers, primary `10.10.10.12` route, ICMP + HTTP `/health` (`10.10.10.254:8080` & `127.0.0.1:8088`), and C2 registration |
| `./reset-lab.sh` | Soft reset: un-shut BGP neighbors on `router-1`, flush `tc`/`iptables` rules in `sandbox-chaos-agent`, and re-verify |
| `./reset-lab.sh --hard` | Hard reset: recreate all containers (`docker compose down && docker compose up --build -d`) and re-verify |
| `./telemetry.sh` | Standalone terminal ICMP monitor polling `10.10.10.11`–`.13` and `10.10.10.254` every 2s |
| `docker compose down` | Stop and remove all sandbox containers and `lab-network` |

## Troubleshooting

- **`sandbox-chaos-agent` cannot reach local C2 on Linux / Raspberry Pi 5:** `docker-compose.yml` maps `host.docker.internal:host-gateway`. Ensure your local C2 server listens on `0.0.0.0:8080` (not `127.0.0.1` only) or allow traffic from Docker bridge `10.10.10.0/24` through your host firewall (`ufw`/`firewalld`).
- **Agent exits immediately with `refusing unencrypted ws://`:** For local non-TLS C2 testing (`ws://...`), keep `ALLOW_INSECURE_WS=true` in `.env`. For production or TLS-terminated C2 endpoints, switch `HEALTEST_C2_URL` to `wss://...` and set `ALLOW_INSECURE_WS=false`.
- **GHCR pull denied (`unauthorized`):** Run `docker login ghcr.io` using a GitHub PAT with `read:packages` scope, or pin a published tag via `AGENT_VERSION` in `.env`.
- **Leftover faults after an experiment:** Run `./reset-lab.sh` (or `./reset-lab.sh --hard` for a clean rebuild).

## License & FRRouting Notice

- All sandbox scripts, configurations, and `demo-app` source code are licensed under the **[MIT License](./LICENSE)**.
- **FRRouting (FRR)** (`quay.io/frrouting/frr`) is licensed under **GNU General Public License v2.0 (GPL-2.0-or-later)** and runs strictly inside isolated Docker containers (`router-1`, `router-2`, `router-3`). See [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md) for full dependency attributions and container boundary details.
