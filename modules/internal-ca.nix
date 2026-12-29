# ── Shared internal CA trust ────────────────────────────────────────────────
# Installs the offline Root CA certificate into the system trust store so that
# step-ca's HTTPS endpoint, lego/ACME, and anything that validates internal
# home.arpa certs trust the private PKI. Imported by any host that must trust
# the CA (mgmt itself, and later app-node / media / dev-1 as they get added).
#
# The file is produced ONCE, offline, by `step ca init` / a manually signed
# root (see docs/runs/deco-to-nixos-cutover.md §Bootstrap the internal CA) and
# dropped into /var/lib/secrets/step-ca/root_ca.crt. Until then `pathExists`
# is false, so evaluation and builds succeed with an empty trust store.
{ config, lib, ... }:

let
  rootCa = "/var/lib/secrets/step-ca/root_ca.crt";
in
{
  security.pki.certificateFiles = lib.mkIf (builtins.pathExists rootCa) [ rootCa ];
}
