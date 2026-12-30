---
title: "Data Plane vs Management Plane — two hosts, one VLAN"
date: 2026-12-29T19:45:00Z
project: "nix-config"
agent: "pi"
type: "spec"
status: "verified"
tags: ["networking", "edge-router", "mgmt", "vlan"]
---

# Data Plane vs Management Plane — two hosts, one VLAN

Home-lab networking design: the **data plane** (routing, DHCP, DNS, NAT) and
the **management plane** (UniFi controller + observability) run on **separate
physical hosts**. Keeps a router rebuild from taking the UniFi controller and
dashboards down, and vice versa.

Everything below lives on one flat VLAN, `192.168.99.0/24`. The build happens
in parallel behind the existing TP-Link Deco mesh (`192.168.68.0/24`) and the
cutover is a single cable move — see the setup guide
[networking-setup.md](networking-setup.md).

![Network architecture — target 192.168.99.0/24 topology](diagrams/network-architecture.svg)

## The two hosts

```
   ISP modem/ONU
        │ WAN (DHCP client)
   ┌────▼─────────────────────────────────────────────────┐
   │ DATA PLANE — edge-router (CWT N18 Mini PC)           │
   │   192.168.99.1 · NAT · Kea DHCP · Unbound DNS        │
   │   node_exporter :9100 · no UniFi/Prometheus here     │
   └────┬─────────────────────────────────────────────────┘
        │ P2 → TL-SG108PE port 5 (P4 = crash-cart, unplugged in normal use)
   ┌────▼─────────────────────────────────────────────────┐
   │ CORE SWITCH — TP-Link TL-SG108PE · 192.168.99.2      │
   │   P1-P3 PoE+ → 3× AP AC Pro · P6 → mgmt · P7 → Proxmox│
   └────┬──────────────────────────────────┬──────────────┘
        │ P6                               │ P7
   ┌────▼─────────────────────┐   ┌────────▼───────────────────┐
   │ MANAGEMENT — mgmt        │   │ COMPUTE — Proxmox host     │
   │ ThinkStation · .10       │   │ .11 (vmbr0)                │
   │ UniFi · Prometheus ·     │   │  media .20 · dev-1 .21    │
   │ Grafana                  │   │  app-node .22              │
   └──────────────────────────┘   └────────────────────────────┘
```

| | `edge-router` | `mgmt` |
| --- | --- | --- |
| Plane | **Data** | **Management** |
| Hardware | CWT N18 Mini PC | ThinkStation |
| IP | WAN: DHCP client · LAN `192.168.99.1/24` | static `192.168.99.10/24` |
| Services | Kea DHCP, Unbound DNS, NAT, node/unbound/kea exporters | UniFi, step-ca, nginx, Prometheus, Loki, Grafana, blackbox, unpoller |
| Config dir | `hosts/edge-router/` | `hosts/mgmt/` |
| Build artifacts | USB ISO (`nix build .#edge-router-iso`) | none (plain `nixos-rebuild`) |

## Hardware inventory

| Device | Model | Role | Address | Notes |
| --- | --- | --- | --- | --- |
| Edge router | CWT N18 Mini PC | Data plane: NAT, DHCP, DNS | `192.168.99.1` | 6-port NIC; P1 WAN, P2 switch uplink, P4 crash-cart. Wiped from the factory OPNsense image. |
| Core switch | TP-Link TL-SG108PE | L2 core, PoE+ for the APs | `192.168.99.2` | Easy Smart managed (VLAN-ready, web UI). P1-P4 PoE+ 802.3af/at, P5-P8 GbE. |
| Management host | ThinkStation | UniFi + step-ca + nginx + Prometheus + Loki + Grafana | `192.168.99.10` | static, switch port 6 |
| Proxmox host | (existing PVE box) | VM host, `vmbr0` | `192.168.99.11` | static, switch port 7 |
| Proxmox VMs | — | `media`, `dev-1`, `app-node` | `192.168.99.20-22` | Kea reservations (static leases) + internal DNS |
| Access points | 3× Ubiquiti UniFi AP AC Pro | Wi-Fi | `192.168.99.30-32` | switch ports 1-3, PoE+ (~9 W each), adopted fresh by `mgmt` |
| Spare (shelf) | TP-Link TL-SG1005P | unmanaged PoE+ | — | not in the active topology |
| **Excluded** | TP-Link TL-RP108GE | Reverse Passive PoE switch | — | **Keep out of the core rack.** It cannot be powered by 802.3af/at and it puts unnegotiated voltage on port 8 — it can damage gear. |

## Physical port map

**edge-router (CWT N18):**

| Port | Interface | Role |
| --- | --- | --- |
| P1 | `wan` (placeholder `enp1s0`) | ISP modem — DHCP client. During the parallel bench: a Deco LAN port. |
| P2 | in `br0` | the single uplink to the core switch (TL-SG108PE port 5) |
| P4 | in `br0` | direct admin / crash-cart port |

> **L2 loop warning:** P2 and P4 are both members of `br0`. **Never** cable
> both to the switch (or to each other) — two bridged ports into the same
> segment is a bridging loop. P4 stays unplugged except for a crash cart.

**TL-SG108PE (Easy Smart, `192.168.99.2`):**

| Port | Link | PoE |
| --- | --- | --- |
| P1 | `ap-1` (`192.168.99.30`) | PoE+ 802.3af/at |
| P2 | `ap-2` (`192.168.99.31`) | PoE+ |
| P3 | `ap-3` (`192.168.99.32`) | PoE+ |
| P4 | spare | PoE+ |
| P5 | `edge-router` P2 (uplink) | no |
| P6 | `mgmt` (`192.168.99.10`) | no |
| P7 | Proxmox host (`192.168.99.11`) | no |
| P8 | spare | no |

## IP allocation

| Range | Use | Assignment |
| --- | --- | --- |
| `192.168.99.1` | `edge-router` LAN gateway | static (config) |
| `192.168.99.2` | TL-SG108PE management | static (switch web UI) |
| `192.168.99.10` | `mgmt` | static (config) |
| `192.168.99.11` | Proxmox host `vmbr0` | static (Proxmox) |
| `192.168.99.20-29` | Proxmox VMs — `.20` media, `.21` dev-1, `.22` app-node | Kea reservation (`dev-1`/`app-node` MACs from `proxmox.nix`; `media` MAC still TODO) |
| `192.168.99.30-32` | `ap-1`…`ap-3` | Kea reservation (MAC still TODO) |
| `192.168.99.50-200` | dynamic pool (phones, laptops, TVs) | Kea |

**Static leases are scaffolded, not armed yet.** `hosts/edge-router/default.nix`
carries a `staticLeases` attrset with `mac = null` on every entry: a `null`
MAC means "not read off the bench yet", so the reservation is skipped and Kea
still starts. Fill in the MAC and the reservation appears with no other edit.
`internalDns.enable` stays `false` for the same reason — flip it once the MACs
are in, and Unbound answers `home.arpa` A/PTR records for `edge-router`,
`switch`, `mgmt`, `proxmox`, `media`, `dev-1`, `app-node`, `ap-1`…`ap-3`, plus
the management service aliases `unifi`, `grafana`, `prometheus`, `loki` and
`ca` (all `192.168.99.10`).

## Services on mgmt (behind nginx TLS)

`mgmt` terminates the `*.home.arpa` names with an nginx reverse proxy, whose
certs are issued by the internal **step-ca** (`192.168.99.10:8444`, ACME):

| Name | Backend | Port |
| --- | --- | --- |
| `unifi.home.arpa` | UniFi Controller | `127.0.0.1:8443` |
| `grafana.home.arpa` | Grafana | `127.0.0.1:3000` |
| `prometheus.home.arpa` | Prometheus | `127.0.0.1:9090` |
| `loki.home.arpa` | Loki | `127.0.0.1:3100` |

Loki listens on `0.0.0.0:3100` for OTLP ingest from `edge-router`'s collector;
Prometheus exposes an OTLP receiver (loopback until `app-node` ships metrics);
`blackbox` (`:9115`) and `unpoller` (`:9130`) feed synthetic probes and UniFi
metrics into Prometheus. Bootstrap + trust steps:
[docs/runs/deco-to-nixos-cutover.md](runs/deco-to-nixos-cutover.md).

## How they talk

- **DNS:** LAN clients get `domain-name-servers = 192.168.99.1` from Kea, so
  everything resolves through Unbound on the router.
- **Telemetry:** the router exports `node` (`:9100`), `unbound` (`:9167`) and
  `kea` (`:9547`) metrics; Prometheus on `mgmt` scrapes all three (the router
  runs **no** Prometheus/Grafana/Loki by design). `blackbox` synthetic probes
  and `unpoller` UniFi metrics round out `mgmt`'s own scrape set, and Loki
  (`:3100`) stores structured logs forwarded by both boxes' OTel collectors.
  Gotcha: the `unbound` exporter speaks **TLS** to Unbound's control socket
  (`:8953`), so `remote-control` must stay on Unbound's TLS default — a
  plaintext channel (`control-use-cert = no`) makes every scrape reset. See
  [Runbook §6](runs/deco-to-nixos-cutover.md#6-telemetry-gotchas).
- **Internal PKI:** `step-ca` on `mgmt:8444` runs an ACME provisioner for
  `home.arpa`; nginx and the observability UI get certs from it, and the root
  is installed system-wide via `modules/internal-ca.nix` once bootstrapped.
- **UniFi adoption:** same broadcast domain, so APs discover the controller
  on `mgmt` via UDP 10001. The router's DHCP doesn't hand out `.10` (it's
  above the `.50-.200` pool), so `mgmt`'s static IP never clashed.
- **Switch management** is the switch's own web UI on `192.168.99.2` — it is
  not managed by Nix (no `services.*` for it), only its address is planned here.

## Build & test loop (dev machine only — never `switch` to this laptop)

```sh
# build the router's USB installer ISO
nix build .#edge-router-iso

# QEMU integration test for the 192.168.99.0/24 design (needs KVM, ~30 s):
# DHCP lease, home.arpa resolution, exporters + blackbox probe
nix build -L .#checks.x86_64-linux.network-integration

# dry-eval any host without applying anything (safe, read-only)
nix eval .#nixosConfigurations.mgmt.config.networking.hostName

# re-render the diagrams in docs/diagrams/ after editing a .d2 source
nix develop -c ./scripts/render-diagrams.sh
```

> The two hosts are added under `nixosConfigurations.{edge-router,mgmt}` and
> the artifacts under `packages.x86_64-linux` in `flake.nix`. Building them
> never touches this development machine — only `nixos-rebuild` on the target
> box does.

## Full bring-up sequence

See the setup guide for the commands, in order:
[networking-setup.md](networking-setup.md).
In outline:

1. **Bench the switch** (`192.168.99.2`) and cable the lab: router P2 → switch
   P5, `mgmt` → P6, Proxmox → P7, APs → P1-P3.
2. **Stage 1 — parallel double-NAT:** ISPs → Deco (`192.168.68.0/24`) → a
   Deco LAN port → router P1 (WAN DHCP). The lab is `192.168.99.0/24` behind
   two NATs; the house stays on the Deco.
3. **Install `edge-router`** from the USB ISO, discover the NIC names, fill
   `wan`/`lanPorts`, then the static lease MACs.
4. **Install `mgmt`** (ThinkStation), factory-reset the 3 APs and adopt them
   into the fresh UniFi controller on `mgmt`.
5. **Move Proxmox + VMs** onto `192.168.99.11` / `.20-.22`.
6. **Stage 2 — single-cable cutover:** move the ISP cable to router P1, put
   the modem in bridge mode, power off the Deco.

![Deco → NixOS parallel build and single-cable cutover](diagrams/deco-cutover.svg)

## Maintenance

```sh
# push config changes to a target host (run on that host, or via ssh)
nixos-rebuild switch --flake /etc/nixos#<edge-router|mgmt>

# rebuild the router ISO after any config change
nix build .#edge-router-iso
```

Repos aside, the two host configs are fully self-documenting with their own
readmes; this file is just the "why two boxes" map for the network.
