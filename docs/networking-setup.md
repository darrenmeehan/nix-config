---
title: "Network setup guide — Deco to NixOS, parallel build + single-cable cutover"
date: 2026-12-29T20:12:06Z
project: "nix-config"
agent: "pi"
type: "spec"
status: "draft"
tags: ["networking", "cutover", "edge-router", "proxmox", "unifi"]
---

# Network setup guide

End-to-end procedure for building the new `192.168.99.0/24` lab **in parallel
with** the live TP-Link Deco mesh (`192.168.68.0/24`), then cutting over with a
single cable move. This is the guide you follow at the bench; the *why* and the
full address/port tables live in [planes.md](planes.md) (design) and the two
host READMEs.

**The only network that must stay up is the Deco.** Everything else — the CWT
N18, the ThinkStation, the Proxmox box, the VMs and the three APs — can be
wiped, reset, or be down for as long as the bench needs.

![Stage 1 parallel double-NAT bench vs Stage 2 single-cable cutover](diagrams/deco-cutover.svg)

## The two stages in one line

- **Stage 1** — double-NAT bench: ISP → Deco → `edge-router` P1 → a full
  `192.168.99.0/24` lab behind two NATs. The house keeps using the Deco; you
  build and verify everything without a change to what anyone else is using.
- **Stage 2** — single-cable cutover: move the ISP cable from the Deco's WAN to
  the router's P1, bridge the modem, power the Deco off.

## Reference

| Doc | What it's for |
| --- | --- |
| [planes.md](planes.md) | hardware inventory, switch port map, IP allocation, "why two planes" |
| [`hosts/edge-router/README.md`](../hosts/edge-router/README.md) | N18 ports, boot menu (F11), partitioning, service ports |
| [`hosts/mgmt/README.md`](../hosts/mgmt/README.md) | ThinkStation install, UniFi/Prometheus/Grafana notes |
| [deco-to-nixos-cutover.md](runs/deco-to-nixos-cutover.md) | internal CA bootstrap, client trust, runtime secrets |
| [`diagrams/network-architecture.svg`](diagrams/network-architecture.svg) | target topology (wiring + logical flows) |

Address plan at a glance (authoritative table is in `planes.md`):

| Host | IP | How |
| --- | --- | --- |
| `edge-router` | `192.168.99.1` | static (config) |
| TL-SG108PE | `192.168.99.2` | static (switch web UI) |
| `mgmt` | `192.168.99.10` | static (config) |
| Proxmox `vmbr0` | `192.168.99.11` | static (`/etc/network/interfaces`) |
| `media` / `dev-1` / `app-node` | `.20` / `.21` / `.22` | Kea reservation |
| `ap-1`..`ap-3` | `.30` / `.31` / `.32` | Kea reservation |
| pool | `.50`–`.200` | Kea dynamic |

## Prerequisites

On the bench, before you start:

- **Hardware:** CWT N18 Mini PC, TP-Link TL-SG108PE, ThinkStation, the Proxmox
  box, 3× UniFi AP AC Pro, a USB stick (wiped), and 7 Ethernet cables.
- **This repo** checked out on your dev machine, `nix` + flakes present, SSH
  access to the Proxmox host.
- **ISP access** to put the modem into bridge mode later (Stage 2).

### Pre-flight: the QEMU integration test

Before touching hardware, run the network integration check — it boots
throwaway VMs (`router`, `mgmt`, `client`) on a virtual vlan and asserts the
whole chain works: client DHCP lease in `.50-.200`, `mgmt.home.arpa` resolving
via Unbound, the `node`/`unbound`/`kea` exporters reachable with real metrics,
and a blackbox DNS probe returning `probe_success 1`.

```sh
nix build -L .#checks.x86_64-linux.network-integration     # needs KVM, ~30 s
```

It uses the same Kea/Unbound/exporter configs as the real hosts (only the
interface name and firewall differ), so a green run means the design is sound
before a single cable is moved. To check it only evaluates (no KVM needed):

```sh
nix eval .#checks.x86_64-linux.network-integration.drvPath
```

> **Never** cable `edge-router` P2 **and** P4 into the switch — both are members
> of `br0`, and two bridged ports into the same segment is a layer-2 loop. P4
> is the crash-cart port and stays unplugged.
>
> **Never** put the TP-Link TL-RP108GE (Reverse Passive PoE switch) in the
> rack: it cannot be powered by 802.3af/at and puts unnegotiated voltage on
> port 8. The unmanaged TL-SG1005P on the shelf is a fine spare.

---

## Stage 1 — parallel double-NAT bench

Nothing here touches `192.168.68.0/24`; the lab is a second NAT behind it.

### 1. Bench the TL-SG108PE (before it is cabled to anything)

1. Factory-reset the switch (front-panel reset, hold ~5 s).
2. Plug a laptop into any port, give it `192.168.0.10/24` (Easy Smart default
   management subnet), browse to `http://192.168.0.1` (`admin`/`admin` — change
   the password).
3. Set the switch's own address to **`192.168.99.2/24`**, gateway
   `192.168.99.1`, name it `core-switch`. Leave VLAN 1 as the only VLAN: this
   design is one flat segment.

   > After saving `.2` you lose the switch from `192.168.0.1` — you will not
   > reach it again until either the router is up on `192.168.99.0/24`, or you
   > put the laptop on a static `192.168.99.x` address.
4. Put the laptop back on DHCP and cable the lab:

   | Switch port | Cable to |
   | --- | --- |
   | P1, P2, P3 | `ap-1`, `ap-2`, `ap-3` (PoE+, ~9 W each — do not cable the APs until step 7) |
   | P5 | `edge-router` **P2** |
   | P6 | `mgmt` |
   | P7 | Proxmox host |
   | P4, P8 | spare |

   The Deco is **not** plugged into the switch — it only feeds the router's WAN
   port.

### 2. Build the router ISO (on the dev machine)

```sh
nix build .#edge-router-iso
ls -l result/iso/*.iso
sudo dd if=result/iso/*.iso of=/dev/sdX bs=4M status=progress && sync   # wipes /dev/sdX
```

### 3. Discover the router's real NIC names

Boot the N18 off the USB stick (hammer **F11** for the boot menu; disable
Secure Boot if the unsigned ISO is refused). On the installer:

```sh
ip link                     # find the 6-port NIC group (enp1s0f0 … enp1s0f5)
ethtool -p enp1s0f0 5       # blink the physical port LED for 5 s
```

Cable only the modem/Deco to **P1** and the switch to **P2**, then blink until
you can map `P1 → <wan iface>` and `P2 → <lan iface>` (P4 → the third, kept as
the crash-cart port). Edit `hosts/edge-router/default.nix`:

```nix
wan = "<P1 interface>";
lanPorts = [ "<P2 interface>" "<P4 interface>" ];
```

Those two lines are the only hardware names the router needs. Commit them.

### 4. Install `edge-router`

```sh
# on the installer: get the config onto the box, then partition + install
git clone https://github.com/darrenmeehan/nix-config /root/nix-config
parted /dev/sda -- mklabel gpt
parted /dev/sda -- mkpart ESP fat32 1MiB 300MiB
parted /dev/sda -- set 1 esp on
parted /dev/sda -- mkpart NixOS ext4 300MiB 100%
mkfs.fat -F32 -n boot /dev/sda1
mkfs.ext4 -L nixos /dev/sda2
mount /dev/disk/by-label/nixos /mnt
mkdir -p /mnt/boot && mount /dev/disk/by-label/boot /mnt/boot
nixos-install --flake /root/nix-config#edge-router --no-root-passwd
```

After reboot: `passwd` for `drn`, regenerate the hardware config
(`nixos-generate-config --root /mnt`, commit it), and give the router its
**WAN**: plug the **Deco LAN port → N18 P1**. The WAN is a DHCP client, so it
takes a `192.168.68.x` address from the Deco and double-NAT works with zero
config.

Check from a laptop plugged into the switch:

```sh
ip addr                       # should get 192.168.99.50-200 from Kea
nslookup example.com 192.168.99.1
curl -I http://example.com    # NAT + the Deco's NAT both work
```

### 5. Fill in the static leases (MAC discovery)

The `staticLeases` table in `hosts/edge-router/default.nix` ships with
`mac = null` for hosts whose MAC is not yet known (null entries are skipped, so
Kea starts happily). `app-node` and `dev-1` already carry their MACs — they
are declared in `hosts/*/proxmox.nix` `net0` — but confirm them on the live VMs
before counting on the reservation:

| Name | Planned IP | MAC source |
| --- | --- | --- |
| `media` | `192.168.99.20` | `qm config <vmid>` → `net0` (image ships all-zeros, so PVE generated it) |
| `dev-1` | `192.168.99.21` | `hosts/dev-1/proxmox.nix` → `net0 = …02:00:00:00:00:03`; confirm with `qm config` |
| `app-node` | `192.168.99.22` | `hosts/app-node/proxmox.nix` → `net0 = …02:00:00:00:00:02`; confirm with `qm config` |
| `ap-1` | `192.168.99.30` | label on the AP underside |
| `ap-2` | `192.168.99.31` | label on the AP underside |
| `ap-3` | `192.168.99.32` | label on the AP underside |

Then flip `internalDns.enable = true` in the same file (Unbound then answers
`router.lan`, `switch.lan`, `mgmt.lan`, `proxmox.lan`, `media.lan`, `dev-1.lan`,
`app-node.lan`, `ap-1.lan`…`ap-3.lan`) and rebuild:

```sh
nixos-rebuild switch --flake /root/nix-config#edge-router
journalctl -u kea-dhcp4 -f
```

### 6. Install `mgmt` (ThinkStation)

Boot any NixOS installer (the `edge-router-iso` builder is a generic installer
image — only the flake attribute differs). Find the ThinkStation's NIC
(`ip link`), set it in `hosts/mgmt/default.nix`, then install the same way as
the router, with `#mgmt`. It pins `192.168.99.10`, gateway + DNS `192.168.99.1`.
Plug it into switch **P6**. The installer needs the router up to fetch: its
stock DHCP takes a temporary pool lease during install, then the box boots onto
the static `.10` — so do this **after** step 4, never before.

```sh
nixos-install --flake /root/nix-config#mgmt --no-root-passwd
```

Grab the generated Grafana admin password once, on the box:

```sh
journalctl -u grafana-secret -b | grep "Grafana admin password"
```

### 7. Factory-reset and adopt the 3 AP AC Pros

1. Factory-reset each AP (paper-clip the reset pinhole ~10 s while powered).
2. Cable them to switch **P1–P3** (PoE+ — the switch powers them; no injectors).
3. Open `https://192.168.99.10:8443`, run the UniFi wizard, adopt all three.
   They pick up `192.168.99.30–32` from the Kea reservations once step 5 is
   committed; before that they land in the `.50–.200` pool, which is fine.
4. Give the lab Wi-Fi its own SSID/passphrase — the Deco is still serving the
   house, so do **not** reuse the same SSID here.

### 8. Move Proxmox and the VMs

1. On Proxmox, set `vmbr0` to static **`192.168.99.11/24`**, gateway
   `192.168.99.1`, DNS `192.168.99.1` (`/etc/network/interfaces`).
2. Re-address `media`, `dev-1`, `app-node` if they were pinned; with
   NetworkManager they just take their Kea reservations after a reboot. Wait for
   `kea-dhcp4` to hand out `.20–.22` (or renew with `nmcli con up`).
3. Rebuild each VM with its existing flake attribute:
   `nixos-rebuild switch --flake /root/nix-config#<media|dev-1|app-node>`.
   `app-node`'s fail2ban allow-list already trusts `192.168.99.0/24`.

### 9. Stage 1 acceptance check

```sh
ping 192.168.99.1 192.168.99.2 192.168.99.10 192.168.99.11
curl -s localhost:9090/targets | grep -o '192.168.99.1:9100'    # on mgmt
curl -I http://example.com                                       # egress works
# on a laptop joined to the lab Wi-Fi: it should get 192.168.99.50-200
```

Stop here and live with it for as long as you like — the house is unaffected.

---

## Stage 2 — final single-cable cutover

Do this when the lab has been stable for a while and you are at the rack.

1. **Put the ISP modem in bridge mode** (or disable its DHCP/NAT/Wi-Fi) so the
   N18 is the only DHCP/DNS/NAT authority. Its WAN becomes a public address.
2. **Move the uplink:** unplug the ISP cable from the Deco's WAN port and plug
   it into the N18 **P1**.
3. **Power off the Deco** (retire it — do not leave it bridged and broadcasting
   the old SSID).
4. On the router, confirm the new lease and that egress works:

   ```sh
   journalctl -u NetworkManager -b | tail -20    # WAN lease
   curl -I http://example.com
   ```

5. Join the house devices to the UniFi SSID. Dynamic clients get
   `192.168.99.50–200`; anything that needs a fixed address gets a Kea
   reservation in `hosts/edge-router/default.nix`.
6. **Post-cutover tidy-up** (the old subnet is now dead):
   - `home/configs/ssh.nix` still points at `192.168.68.131` / `.108` / `.139` —
     move those to the new addresses (or the `.lan` names once
     `internalDns.enable = true`).
   - `hosts/dev-1/README.md` has `192.168.68.<ip>` examples; update when you
     next edit that file.
   - Delete the Deco from anything that referenced it.

### Rollback

There is no dual-controller or OPNsense rollback to perform — both are wiped.
The only rollback is **Stage 1 again**: unplug the ISP cable from the N18 P1,
plug it back into the Deco WAN, power the Deco back up. The house returns to
`192.168.68.0/24` (the N18 stays as an isolated lab box behind it).

### Values still needing bench discovery

| Value | Where it goes | How to get it |
| --- | --- | --- |
| `edge-router` `wan` interface name (P1) | `hosts/edge-router/default.nix` `let` block | `ip link` + `ethtool -p <iface> 5` (step 3) |
| `edge-router` `lanPorts` (P2, P4 interface names) | same | same |
| `mgmt` NIC name | `hosts/mgmt/default.nix` → `networking.interfaces.enp3s0` | `ip link` on the ThinkStation |
| MAC of `media` | `staticLeases.media.mac` | `qm config <vmid>` on Proxmox (image net0 is all-zeros) |
| MAC of `dev-1`, `app-node` (pre-filled, confirm) | `staticLeases.*.mac` | `qm config <vmid>` on Proxmox |
| MAC of `ap-1`, `ap-2`, `ap-3` | `staticLeases.ap-*.mac` | the label on each AP |
| Proxmox `vmbr0` NIC name | `/etc/network/interfaces` on the PVE host | `ip -br link` |
