---
title: "Deco → NixOS cutover: PKI bootstrap, client trust, and ISP swap"
date: 2026-12-29T20:30:00Z
project: "nix-config"
agent: "pi"
type: "run"
status: "draft"
tags: ["networking", "step-ca", "cutover", "acme", "pki"]
---

# Deco → NixOS cutover: PKI bootstrap, client trust, and ISP swap

Operational runbook for the parts of the `192.168.99.0/24` build that are **not**
in the physical bench guide. The bench itself (switch bring-up, `ethtool -p`
NIC discovery, `edge-router`/`mgmt` install, AP factory reset + adoption,
Proxmox/VM move, and the single-cable ISP swap) is in
[networking-setup.md](../networking-setup.md); the design and address plan is
[planes.md](../planes.md). Read those first, then come back here for the PKI.

![Deco → NixOS parallel build and cutover](../diagrams/deco-cutover.svg)

## 0. What this adds on top of the bench

- An **internal ACME CA** (`step-ca` on `mgmt:8444`) so nginx and the UIs get
  proper `*.home.arpa` TLS without a public CA.
- **Client trust** — how each device (NixOS, Fedora, macOS, iOS) trusts the
  internal root so it stops complaining about home.arpa certs.
- **Runtime secrets** that must exist on disk before `nixos-rebuild switch`
  but are never in `/nix/store`.

## 1. One-time: offline Root + Intermediate CA

Do this once, on `mgmt`, before the step-ca service can start. The key material
lands in `/var/lib/secrets/step-ca/` (public crts) and stays out of the store;
`services.step-ca.settings` already points at these exact paths.

```sh
sudo mkdir -p /var/lib/secrets/step-ca
sudo chown -R step-ca:step-ca /var/lib/secrets/step-ca
cd /var/lib/secrets/step-ca

# 1. Offline root (10-year) — keep root_ca.key somewhere air-gapped, ideally.
sudo step certificate create "Home Lab Root CA" root_ca.crt root_ca.key \
  --profile root-ca --not-after 87600h --no-password --insecure

# 2. Intermediate (5-year), signed by the root. step-ca runs with its password
#    in the file below; use a real passphrase here.
sudo step certificate create "Home Lab Intermediate CA" intermediate_ca.crt intermediate_ca.key \
  --ca root_ca.crt --ca-key root_ca.key \
  --profile intermediate-ca --not-after 43800h \
  --san ca.home.arpa --san mgmt.home.arpa
#   (prompts for the intermediate key password — write it to `password`)
printf '%s\n' '<the passphrase>' | sudo tee password >/dev/null
sudo chmod 640 intermediate_ca.key password
sudo chown step-ca:step-ca intermediate_ca.key password
```

> **Name-constraining the intermediate to `.home.arpa`** is optional hardening:
> `step certificate create` accepts `--template <file>` where the template can
> set `subject.nameConstraints`. For a single-home-lab CA the plain
> intermediate above is fine; add the constraint if the CA ever signs beyond
> home.arpa. See smallstep's "basic crypto operations" docs.

The `docker`-free equivalent for `--no-password`/offline root is what matters:
`root_ca.crt` is public (installed via `modules/internal-ca.nix`),
`root_ca.key` must leave the box. `intermediate_ca.key` is encrypted with the
passphrase in `password` (which `services.step-ca.intermediatePasswordFile`
reads).

After the files exist, `nixos-rebuild switch --flake …#mgmt` again so
`modules/internal-ca.nix` picks up `root_ca.crt` (it's guarded by
`builtins.pathExists`, so it was a no-op until now).

## 2. Verify step-ca + ACME

```sh
systemctl status step-ca
step ca health         # or: curl -k https://192.168.99.10:8444/health
step ca bootstrap --ca-url https://192.168.99.10:8444 --fingerprint <root fingerprint>
openssl x509 -in /var/lib/secrets/step-ca/root_ca.crt -noout -fingerprint -sha256
```

Then trigger nginx's ACME issuance:

```sh
sudo systemd-run --on-active=1 systemctl start acme-unifi.home.arpa.service
# repeat for grafana/prometheus/loki.home.arpa, or just re-switch
```

## 3. Runtime secrets (never in the store)

| File | Used by | Content |
| --- | --- | --- |
| `/var/lib/secrets/step-ca/password` | `step-ca` | intermediate key passphrase |
| `/var/lib/secrets/unpoller/unifi-password` | `unpoller` | read-only UniFi API user password |
| `/var/lib/secrets/heartbeat-url` | WAN heartbeat timer (opt-in) | `https://…/ping` URL |

Create the unpoller one after making a read-only UniFi user:

```sh
sudo mkdir -p /var/lib/secrets/unpoller
printf '%s\n' '<unifi read-only password>' | sudo tee /var/lib/secrets/unpoller/unifi-password >/dev/null
sudo chown unifi-poller:unifi-poller /var/lib/secrets/unpoller/unifi-password
sudo chmod 600 /var/lib/secrets/unpoller/unifi-password
```

`unpoller` also has to trust UniFi's self-signed `8443` cert (or the controller
must present a step-ca cert) — confirm at bench time; if the module exposes no
`insecure_skip_verify`, import the UniFi cert into the unpoller user's trust.

## 4. Client CA trust

Once `root_ca.crt` exists, install it on everything that talks to a
`*.home.arpa` name:

| OS | Command |
| --- | --- |
| NixOS | import `modules/internal-ca.nix` (mgmt already does); re-switch |
| Fedora | `sudo trust anchor --store <root_ca.crt>` then `sudo update-ca-trust` |
| macOS | `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain <root_ca.crt>` |
| iOS | AirDrop the `.crt`, install the profile, then Settings → General → About → Certificate Trust Settings → enable full trust for "Home Lab Root CA" |

## 5. Cutover checklist (condensed)

Full commands live in `networking-setup.md`; this is the order:

1. Bench the TL-SG108PE (`192.168.99.2`), cable the lab.
2. Build + boot `edge-router`, discover NICs (`ethtool -p`), install.
3. Install `mgmt`; do §1–§4 here (CA + secrets + trust) **before** trusting the
   UI URLs with a browser.
4. Fill Kea reservations (MACs), flip `internalDns.enable = true`.
5. Adopt the 3 AP AC Pros, move Proxmox + VMs.
6. Stage-2 cutover: bridge the modem, move the ISP cable to N18 P1, power off
   the Deco.
7. Post-cutover: re-point `home/configs/ssh.nix` and any stale `192.168.68.x`.

## 6. Telemetry gotchas

- **Unbound exporter is TLS-always.** It talks Unbound's remote-control
  protocol on `:8953` using the certs `unbound-pre-start` generates under
  `/var/lib/unbound/` (`unbound_server.pem`, `unbound_control.pem/key`). Leave
  `services.unbound.settings.remote-control` on its TLS default; if you set
  `control-use-cert = no`, every scrape becomes a TLS handshake on a plaintext
  socket and Unbound resets it (`Failed to scrape socket: connection reset by
  peer`). Quick check: `curl -s localhost:9167/metrics | grep '^unbound_'` —
  empty output plus `journalctl -u prometheus-unbound-exporter` saying
  `Failed to scrape socket` means the two sides disagree on TLS.
- **Exporter module defaults are real paths.** `services.prometheus.exporters.unbound`
  defaults `ca`/`certificate`/`key` to the `/var/lib/unbound/...` certs — don't
  null them, or the exporter falls back to its own `/etc/unbound/...` defaults
  and crash-loops with `Unbound Exporter setup failed: open
  /etc/unbound/unbound_server.pem`.
- **Kea exporter needs `/run/kea`.** `kea-dhcp4-server` fails config load on
  first boot unless `/run/kea` (750, owned by `kea`) exists — hence
  `systemd.services.kea-dhcp4-server.serviceConfig.RuntimeDirectory = "kea"`. The
  exporter reads `/run/kea/kea-dhcp4.socket`.
- Prometheus scrape jobs (`edge-router-node`, `edge-router-unbound`,
  `edge-router-kea`, `unpoller`, `blackbox-*`) and the alert rules live in
  `hosts/mgmt/default.nix` + `hosts/mgmt/prometheus-rules.yml`.

## Values still needing bench discovery

| Value | Where | How |
| --- | --- | --- |
| `edge-router` `wan` + `lanPorts` NIC names | `hosts/edge-router/default.nix` | `ethtool -p` |
| `mgmt` NIC name | `hosts/mgmt/default.nix` | `ip link` |
| VM MACs (`media`; confirm `dev-1`/`app-node`) | `staticLeases.*.mac` | `qm config` |
| AP MACs | `staticLeases.ap-*.mac` | AP label |
| step-ca root fingerprint | ACME bootstrap + `step ca bootstrap` | §2 |
