# HealTest Local Kubernetes Demo Lab (`kind` / `k3s`)

A 1-command local Kubernetes sandbox for evaluating **HealTest's optional Kubernetes Agent Mode** at €0 on `linux/amd64` workstations (`kind`) or `linux/arm64` hosts including **Raspberry Pi 5** (`kind` or lightweight `k3s`)—with zero cloud dependencies and zero unauthenticated `docker.io` pulls.

## What Gets Deployed

- **Cluster:** Lightweight single-node `kind` cluster (`healtest-demo`) mapping NodePort `30088` → `127.0.0.1:8089` (or reuses your local `k3s` cluster when `K8S_RUNTIME=k3s`).
- **Demo Workload (`namespace: healtest-demo`):** A 2-replica `demo-api` Deployment (`mirror.gcr.io/library/nginx:1.27-alpine`) exposing `/healthz` with readiness/liveness probes and a `NodePort` Service (`30088`).
- **Chaos Agent (`namespace: healtest-system`):** The official Apache-2.0 [`healtest-agent`](https://github.com/HealTest/chaos-agent) Helm chart running `ghcr.io/healtest/chaos-agent` in opt-in Kubernetes mode (`AGENT_MODE=kubernetes`), strictly RBAC-scoped to `healtest-demo` with outbound WebSocket transport to your HealTest C2 server.

## Prerequisites

- **For `kind` (default):** Docker Engine, [`kind`](https://kind.sigs.k8s.io/), [`kubectl`](https://kubernetes.io/docs/tasks/tools/), and [`helm`](https://helm.sh/) v3
- **For `k3s` (recommended on Raspberry Pi 5):** [`k3s`](https://k3s.io/), `kubectl`, and `helm` v3
- A running HealTest control plane and an `agent`-scoped API key (`ht_live_...`)

## 1-Command Startup & Teardown

### 1. Configure `.env`

```bash
cd k8s-kind
cp .env.example .env
```

Edit `.env` and set:
- `HEALTEST_C2_URL` — `ws://host.docker.internal:8080/ws/agent` (local `kind` on macOS/Docker Desktop), `ws://<docker-host-ip>:8080/ws/agent` (Linux `kind`), `ws://127.0.0.1:8080/ws/agent` (local `k3s`), or `wss://<your-c2-host>/ws/agent` (TLS C2)
- `HEALTEST_API_KEY` — your `ht_live_...` (`agent`-scoped) API key
- `GHCR_USERNAME` + `GHCR_TOKEN` *(optional — required only while `ghcr.io/healtest/chaos-agent` is private; uses a read-only `read:packages` GitHub PAT)*

### 2. Boot the Demo Lab

```bash
./setup-k8s-lab.sh
```

The script boots/reuses the cluster, deploys 2/2 `demo-api` pods in `healtest-demo`, creates `healtest-agent-key` (and optional `ghcr-pull-secret`) in `healtest-system`, installs the `healtest-agent` Helm chart scoped to `healtest-demo`, and waits until the DaemonSet pod is `Ready`.

Verify the demo service locally:

```bash
curl -sf http://127.0.0.1:8089/healthz
```

### 3. Teardown Cleanly

```bash
./teardown-k8s-lab.sh
```

Removes the Helm release and deletes the `healtest-demo` `kind` cluster (or deletes `healtest-system` and `healtest-demo` namespaces on `k3s`).

---

## Guided Demo Walkthroughs

### Demo 1 — Live Pod Kill Self-Healing (<3s)

1. Start a live probe loop in one terminal:
   ```bash
   while true; do
     printf '%s  ' "$(date +%H:%M:%S)"
     curl -s -o /dev/null -w 'HTTP %{http_code}  %{time_total}s\n' http://127.0.0.1:8089/healthz
     sleep 1
   done
   ```
2. Open HealTest **Network Map (`/topology`) → Kubernetes Pods** and click one of the `demo-api-*` pods in `healtest-demo`.
3. Hold **Kill Pod** in the node inspector drawer (or use **Chaos Studio → Kubernetes Pod Chaos**).
4. Watch the pod terminate while Kubernetes schedules a replacement pod in `<3s`, and confirm `/healthz` continues returning `HTTP 200` via the surviving replica.

### Demo 2 — Pod Network Latency (+100ms) & Auto-Rollback

1. Keep the `/healthz` curl loop running.
2. Click a `demo-api-*` pod in **Network Map → Kubernetes Pods** and trigger **Pod Latency (+100ms)** (15s safety fuse).
3. Observe `/healthz` response time climb by ~100ms on requests routed to the impaired pod, then automatically return to baseline after 15 seconds (or immediately via **Restore Pod**).

---

## Raspberry Pi 5 (`arm64`) `k3s` Tips

`k3s` uses significantly less memory than running nested Docker nodes in `kind` on a Raspberry Pi 5:

1. Ensure cgroup memory controllers are enabled in `/boot/firmware/cmdline.txt` (`cgroup_memory=1 cgroup_enable=memory`).
2. Install `k3s` (without Traefik if you only need NodePort):
   ```bash
   curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--disable=traefik" sh -
   ```
3. Run the lab targeting `k3s`:
   ```bash
   K8S_RUNTIME=k3s HEALTEST_C2_URL="ws://127.0.0.1:8080/ws/agent" ./setup-k8s-lab.sh
   curl -sf http://127.0.0.1:30088/healthz
   ```
4. Tear down namespaces cleanly when done:
   ```bash
   K8S_RUNTIME=k3s ./teardown-k8s-lab.sh
   ```

## Troubleshooting

- **`ImagePullBackOff` on `ghcr.io/healtest/chaos-agent`:** While GHCR packages are private, set `GHCR_USERNAME` and a read-only `read:packages` `GHCR_TOKEN` in `.env` and re-run `./setup-k8s-lab.sh` so `ghcr-pull-secret` is created in `healtest-system`.
- **Agent cannot reach local C2 from `kind` on Linux:** Docker Engine on Linux may not map `host.docker.internal` automatically inside `kind` nodes. Find the `kind` bridge gateway (`docker network inspect kind -f '{{(index .IPAM.Config 0).Gateway}}'`) and set `HEALTEST_C2_URL=ws://<gateway-ip>:8080/ws/agent` (ensuring your C2 server listens on `0.0.0.0:8080`).
- **Need unprivileged Pod-Kill-only mode:** Set `ENABLE_POD_NETEM=false` in `.env` to keep `privileged: false`, `hostPID: false`, and `mountCgroupFs: false`.
- **Inspect agent logs:**
  ```bash
  kubectl --context kind-healtest-demo -n healtest-system logs -l app.kubernetes.io/instance=healtest-agent --tail=50
  ```
