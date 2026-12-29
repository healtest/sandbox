# AGENTS.md — HealTest Sandbox

`HealTest/sandbox` is the standalone MIT-licensed local demo environment for **HealTest**. It provides an isolated `10.10.10.0/24` 3-router FRRouting (FRR) dual-path BGP Docker lab (`lab-network`), a lightweight HTTP echo/health target container, helper scripts, and (optional Phase 2.5) a 1-command local `kind`/`k3s` Kubernetes demo lab.

*(Phase 2 lab complete: FRR 3-router BGP lab, helper scripts, `demo-app` HTTP target, guided `README.md`, `k8s-kind/` local Kubernetes demo lab `US-P2-40`, and `ci-sandbox.yml` are implemented.)*

## Directory Map
- `LICENSE` — MIT License (preserve untouched).
- `README.md` — ASCII topology diagram, 3-step quickstart, 3 guided demo walkthroughs, and troubleshooting guide.
- `THIRD_PARTY_NOTICES.md` — Documents FRRouting GPL-2.0 strict container-only boundary and Alpine/Go notices.
- `docker-compose.yml` — Isolated `lab-network` (`10.10.10.0/24`) stack:
  - `router-1` (`10.10.10.11`, AS `65001`, loopback `1.1.1.1/32`, `route-map PREFER_PRIMARY` Local-Pref `200` toward `router-2`)
  - `router-2` (`10.10.10.12`, AS `65002`, Primary path advertising `10.10.10.254/32`)
  - `router-3` (`10.10.10.13`, AS `65003`, Backup path advertising `10.10.10.254/32`)
  - `demo-app` (`10.10.10.200:8088`, mapped to `127.0.0.1:${DEMO_APP_PORT:-8088}`, built from `./demo-app`)
  - `edge-firewall` (`10.10.10.254`, `mirror.gcr.io/library/alpine:3.21` forwarding TCP `:8080` → `10.10.10.200:8088` via `socat`)
  - `sandbox-chaos-agent` (`10.10.10.10`, pulls pre-built `ghcr.io/healtest/chaos-agent:${AGENT_VERSION:-latest}` — never builds `../chaos-agent`)
- `frr-config/router-{1,2,3}/{daemons,frr.conf,vtysh.conf}` — FRRouting BGP + IS-IS router configurations.
- `demo-app/` — Minimal pure-Go stdlib multi-arch HTTP `/`, `/health` & `/echo?delay_ms=` target container (`main.go`, `main_test.go`, `go.mod`, `Dockerfile` using `mirror.gcr.io/library/*`).
- `run-lab.sh`, `verify-lab.sh`, `reset-lab.sh`, `telemetry.sh` — Non-interactive lifecycle and verification scripts (including ICMP + HTTP `/health` verification via `10.10.10.254:8080` and `127.0.0.1:8088`).
- `.env.example` — Documented placeholder env vars (`HEALTEST_C2_URL`, `HEALTEST_API_KEY`, `HEALTEST_AGENT_NAME`, `HEALTEST_TARGET_IP`, `ALLOW_INSECURE_WS`, `CA_CERT_PATH`, `DEMO_APP_PORT`, `AGENT_VERSION`, `FRR_VERSION`).
- `k8s-kind/` — 1-command `kind`/`k3s` local cluster demo lab (`kind-config.yaml`, `manifests/demo-workload.yaml` pulling `mirror.gcr.io/library/nginx:1.27-alpine`, `setup-k8s-lab.sh`, `teardown-k8s-lab.sh`, `.env.example`, `README.md`).
- `.github/workflows/ci-sandbox.yml` — `shellcheck` (root + `k8s-kind/*.sh`), `k8s-kind/` YAML & registry validation, `demo-app` Go race tests & Dockerfile registry check, `docker compose config`, and multi-arch manifest checks.

## Setup, Run & Verification Commands
- Configure env: `cp .env.example .env` (set `HEALTEST_C2_URL` and `HEALTEST_API_KEY`)
- Validate Compose config: `HEALTEST_API_KEY=ci-test docker compose config > /dev/null`
- Start, verify, reset, and stop lab:
  - `./run-lab.sh`
  - `./verify-lab.sh`
  - `./reset-lab.sh` (or `./reset-lab.sh --hard`)
  - `docker compose down`
- Lint shell scripts: `shellcheck *.sh k8s-kind/*.sh`
- Local Kubernetes demo lab (`kind` default, or `K8S_RUNTIME=k3s`):
  - `cd k8s-kind && cp .env.example .env && ./setup-k8s-lab.sh`
  - `cd k8s-kind && ./teardown-k8s-lab.sh`
- Test demo app: `cd demo-app && go test ./... && go build ./...`

## Code Style & Conventions
- Shell scripts MUST use `#!/usr/bin/env bash`, `set -euo pipefail`, quote all variables, pass `shellcheck`, and NEVER use TTY-blocking `docker exec -it` flags so scripts work cleanly in non-interactive shells and CI.
- Preserve existing `lab-network` (`10.10.10.0/24`) static IP assignments, container names (`router-1`, `router-2`, `router-3`, `edge-firewall`, `sandbox-chaos-agent`), and BGP ASNs (`65001`–`65003`) so `chaos-agent` FRR commands and docs stay synchronized.
- Use `extra_hosts: ["host.docker.internal:host-gateway"]` in `docker-compose.yml` so containerized `sandbox-chaos-agent` can reach a local C2 server cleanly on Linux and macOS (never default container `C2_URL` to `ws://127.0.0.1:8080/ws/agent`).

## Guardrails & Definition of Done
- **Skills & `ponytail`**: Check available skills before starting a task and load any relevant skill. Use the `ponytail` skill to keep scripts, Dockerfiles, and manifests minimal and direct.
- **Avoid Unauthenticated Docker Hub (`docker.io`) Pulls**: NEVER reference unauthenticated `docker.io` images (`alpine:latest`, `frrouting/frr:latest`, `nginx:alpine`). Use `ghcr.io/healtest/chaos-agent:${AGENT_VERSION:-latest}`, `quay.io/frrouting/frr:<pinned>`, and `mirror.gcr.io/library/*`.
- **Multi-Arch (`linux/amd64` + `linux/arm64`)**: Every image and script MUST work identically on `x86_64` workstations and `arm64` hosts (Raspberry Pi 5 / Apple Silicon) with zero paid cloud dependencies. Note that `HealTest/sandbox` is NEVER required on the Pi 5 production/staging deployment.
- **FRRouting GPL-2.0 Separation (`THIRD_PARTY_NOTICES.md`)**: FRRouting runs strictly inside isolated Docker containers defined here and is never linked into HealTest binaries.
- **Public-Ready Confidentiality & Secret Hygiene**: Never commit `.env`, real API keys, hardcoded fallback tokens (e.g., never default `HEALTEST_API_KEY`), kubeconfigs, real public IPs, personal emails, or links to private `HealTest/core`.
- **Keep `AGENTS.md` Dynamic**: Update this file whenever containers, IPs, env vars, helper scripts, or CI checks change.
- **Before Finishing Any Task**: Run `HEALTEST_API_KEY=ci-test docker compose config > /dev/null`, `shellcheck` on all `.sh` files, and `go test ./...` inside `demo-app/` (if present), resolving all errors.

## Git Commit Output Rule
- Whenever you create, edit, or delete files in this repository, do not run `git commit` yourself unless I explicitly ask.
- Instead, always end your reply with one single copy-pasteable bash block containing very small, atomic, finely separated `git add <files> && git commit -m "..."` commands covering all current uncommitted changes.
- Keep each commit strictly focused on one single micro-concern (typically 1–5 closely related files max): separate `docker-compose.yml`, FRR router configs, helper scripts, `demo-app/`, `k8s-kind/`, CI workflows, and documentation into their own commits.
