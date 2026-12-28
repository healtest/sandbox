# Third-Party Open-Source Notices

`HealTest/sandbox` is licensed under the [MIT License](./LICENSE). This repository defines a local Docker Compose demonstration lab that pulls and orchestrates third-party container images. All rights to those upstream projects remain with their respective copyright holders under their original licenses.

## Container Images Used by `docker-compose.yml`

| Component | Image Reference | License | Notes |
| :--- | :--- | :--- | :--- |
| **FRRouting (FRR)** | `quay.io/frrouting/frr:10.3.1` | GPL-2.0-or-later | Multi-arch (`linux/amd64`, `linux/arm64`) BGP/IS-IS routing daemon |
| **Alpine Linux** | `mirror.gcr.io/library/alpine:3.21` | MIT (base) / Upstream package licenses | Minimal Linux container for `edge-firewall` (`iptables`, `iproute2`, `socat`) and `demo-app` runtime |
| **Go Standard Library** | `mirror.gcr.io/library/golang:bookworm` (builder) | BSD-3-Clause | Zero-dependency stdlib HTTP server built for `demo-app` |
| **HealTest Chaos Agent** | `ghcr.io/healtest/chaos-agent` | Apache-2.0 | Open-source edge chaos agent (`github.com/HealTest/chaos-agent`) |

## FRRouting (FRR) GPL-2.0 Container-Only Boundary

- **Component:** FRRouting (FRR) — licensed under **GNU General Public License v2.0 (GPL-2.0-or-later)**.
- **Strict Container & Process Separation:** FRRouting runs solely inside isolated Docker containers (`router-1`, `router-2`, `router-3`) orchestrated by [`docker-compose.yml`](./docker-compose.yml). No HealTest binary statically or dynamically links against FRRouting source code or libraries; `sandbox-chaos-agent` and the sandbox helper scripts communicate with FRRouting strictly via standard CLI subprocess invocations (`docker exec router-1 vtysh ...`). This strict container boundary preserves the MIT license of `HealTest/sandbox` and the Apache-2.0 license of `HealTest/chaos-agent`.

## Alpine Linux & Runtime Packages

The `edge-firewall` container runs Alpine Linux (`mirror.gcr.io/library/alpine:3.21`) and installs `iptables`, `iproute2`, and `socat` from official Alpine repositories at container startup under their respective upstream open-source licenses (including GPL-2.0 for Linux networking utilities and `socat`).

## Upstream License References

Full texts for the SPDX license identifiers referenced above (`MIT`, `Apache-2.0`, `GPL-2.0-or-later`) are available at `https://spdx.org/licenses/`.
