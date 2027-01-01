# ============================================================================
# Host 1 — Edge Router (CWT N18 Mini PC)
#
# Role / Data Plane: edge firewall, NAT, DHCP (Kea), and recursive DNS
# (Unbound) for the whole 192.168.99.0/24 LAN. This box owns the boundary
# between the internet and everything behind it; it is deliberately kept
# minimal (no Prometheus/Grafana/UniFi here — those live on Host 2, the
# Management Server).
#
# Interface mapping (*** ADJUST TO YOUR HARDWARE *** — run `ip link` on the
# box after boot):
#   wan = enp1s0   the RJ45 port your ISP modem plugs into
#   lan = br0      the bridge (P2 + P4) everything behind the router sits on
# Port mapping (physical → interface) on this board:
#   P1 = WAN (ISP modem; during the parallel bench: a TP-Link Deco LAN port)
#   P2 = single uplink to the core switch (TL-SG108PE port 5)
#   P4 = direct admin / crash-cart port, NOT a second switch uplink
# P2 and P4 are both members of br0, so wiring BOTH to the switch makes a
# layer-2 loop: NEVER plug P2 and P4 into the switch at the same time.
# Interface NAMES below are PLACEHOLDERS. Find the real ones with `ip link`
# + `ethtool -p <iface> 5` at first boot (§Network state in README.md), then
# set wan + lanPorts. Only those two values change.
# ============================================================================

{ lib, pkgs, ... }:

let
  wan = "enp1s0"; # P1 — WAN, ISP uplink (DHCP client; Deco LAN during the bench)
  lan = "br0"; # LAN bridge — carries P2 (switch uplink) + P4 (crash-cart port)
  # Physical LAN ports on this box. *** PLACEHOLDERS *** — see README §Network state.
  lanPorts = [ "enp2s0" "enp4s0" ]; # P2 = core switch, P4 = crash-cart
  gw = "192.168.99.1"; # the router's own LAN address
  lanNet = "192.168.99.0/24";

  # ── Address plan ──────────────────────────────────────────────────────
  # Static on the device itself: nothing below is handed out by DHCP.
  infraHosts = {
    router = gw;
    "edge-router" = gw; # same box, the name the docs and diagrams use
    switch = "192.168.99.2"; # TL-SG108PE (web UI, static)
    mgmt = "192.168.99.10"; # ThinkStation
    proxmox = "192.168.99.11"; # Proxmox host vmbr0
  };

  # Service aliases on the management host (all resolve to its IP). These are
  # the names nginx terminates TLS for and step-ca/Grafana/Loki answer on.
  mgmtServices = {
    unifi = "192.168.99.10";
    grafana = "192.168.99.10";
    prometheus = "192.168.99.10";
    loki = "192.168.99.10";
    ca = "192.168.99.10";
  };

  # DHCP clients that must keep a fixed address. `mac = null` means the MAC has
  # not been read off the bench yet: the entry is skipped, so Kea still starts
  # and the client just takes a pool lease. TODO: fill each MAC (runbook:
  # docs/networking-setup.md §5) and the
  # reservation appears with no other edit.
  staticLeases = {
    media = { ip = "192.168.99.20"; mac = null; }; # TODO MAC — net0 is all-zeros, Proxmox generates it
    dev-1 = { ip = "192.168.99.21"; mac = "02:00:00:00:00:03"; }; # from hosts/dev-1/proxmox.nix net0 — verify `qm config`
    app-node = { ip = "192.168.99.22"; mac = "02:00:00:00:00:02"; }; # from hosts/app-node/proxmox.nix net0 — verify `qm config`
    lisheen = { ip = "192.168.99.23"; mac = "02:AF:8B:54:C7:56"; }; # Home Assistant VM (qm 100)
    ap-1 = { ip = "192.168.99.30"; mac = null; }; # TODO MAC (printed on the AP)
    ap-2 = { ip = "192.168.99.31"; mac = null; }; # TODO MAC (printed on the AP)
    ap-3 = { ip = "192.168.99.32"; mac = null; }; # TODO MAC (printed on the AP)
  };

  # Kea reservations — only the leases whose MAC we actually know.
  reservations = lib.mapAttrsToList (name: lease: {
    hw-address = lease.mac;
    ip-address = lease.ip;
    hostname = name;
  }) (lib.filterAttrs (_: lease: lease.mac != null) staticLeases);

  # ── OPTIONAL internal DNS (hostnames for everything) ──────────────────
  # Flip `enable = true` once the static leases above are filled in (until
  # then a name can point at an address its host has not got). When on:
  #   · Unbound authoritatively answers <name>.home.arpa (A + PTR) for every
  #     host below (static local-data; there is NO automatic DHCP↔name sync).
  #   · Kea tells DHCP clients to search home.arpa, so bare `<name>` resolves.
  #   · Hosts not listed keep working via normal recursive DNS.
  # Known quirks (expect to work them out):
  #   · DHCP clients get dynamic IPs — give stable ones a Kea reservation
  #     (or static IP) or their name won't match a fixed address.
  #   · Kea's `domain-search` option data is best-effort per RFC 3397; if a
  #     client ignores it, use the full `<name>.home.arpa` form instead.
  internalDns = {
    enable = false; # ✗ OFF by default — flip once the MACs are filled in
    domain = "home.arpa"; # RFC 8375 reserved name — the canonical internal TLD
    # "<name>" = "<ip>"   → answers <name>.home.arpa
    hosts = infraHosts // mgmtServices // lib.mapAttrs (_: lease: lease.ip) staticLeases;
  };

  # DHCP options handed to every client (routers + DNS are mandatory; the
  # search domain is opt-in with internal DNS).
  dhcpOptions = [
    { name = "routers"; data = gw; }
    { name = "domain-name-servers"; data = gw; }
  ] ++ lib.optionals internalDns.enable [
    { name = "domain-search"; data = ''"${internalDns.domain}"''; }
  ];
in
{
  imports = [ ./hardware-configuration.nix ];

  # ── Identity ─────────────────────────────────────────────────────────────
  system.stateVersion = "26.05";
  networking.hostName = "edge-router";
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # ── Network state ─────────────────────────────────────────────────────────
  # Scripted networking (NetworkManager deliberately *not* enabled — a router
  # wants deterministic, per-interface config, and NetworkManager would fight
  # Kea/Unbound over interface ownership).
  networking.useDHCP = false; # take control
  networking.interfaces.${wan}.useDHCP = true; # WAN: DHCP client
  # LAN: bridge the two LAN ports (P2 switch uplink, P4 crash cart) into one segment.
  networking.bridges.${lan}.interfaces = lanPorts;
  networking.interfaces.${lan} = {
    useDHCP = false;
    ipv4.addresses = [{ address = gw; prefixLength = 24; }];
  };
  # (The default route comes from the WAN's DHCP lease.)

  # ── IPv4 forwarding + NAT (LAN → WAN masquerade) ─────────────────────────
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
  networking.nat = {
    enable = true;
    externalInterface = wan;
    internalInterfaces = [ lan ];
  };

  # ── Firewall ─────────────────────────────────────────────────────────────
  # Trust the LAN wholesale. That single rule *is* the "open LAN ports for
  # Kea / Unbound / node_exporter" requirement — 67/udp, 53/tcp+udp and
  # 9100/tcp are all reachable from the LAN through it. The default policy
  # continues to drop unsolicited inbound traffic on the WAN interface.
  networking.firewall.enable = true;
  networking.firewall.trustedInterfaces = [ lan ];

  # ── Time (numeric NTP) ───────────────────────────────────────────────────
  # Numeric IPs only: systemd-timesyncd would otherwise resolve a pool
  # hostname through Unbound, which needs correct time to validate DNSSEC —
  # a cold-boot deadlock if the clock is wrong and DNS can't initialise.
  networking.timeServers = [ "1.1.1.1" "1.0.0.1" "216.239.35.0" "216.239.35.4" ];

  # ── DHCP (Kea dhcp4) ─────────────────────────────────────────────────────
  # /run/kea (750, owned by kea) must exist before the server starts, else the
  # control-socket config load fails on first boot (the exporter's own
  # RuntimeDirectory only gets created after Kea has already tried).
  systemd.services.kea-dhcp4-server.serviceConfig.RuntimeDirectory = "kea";
  # The exporter also declares RuntimeDirectory=kea, without a mode — it recreates
  # /run/kea as 0755 and Kea then refuses the control socket ("more relaxed
  # permissions than 750").
  systemd.services.prometheus-kea-exporter.serviceConfig.RuntimeDirectoryMode = "0750";
  services.kea.dhcp4 = {
    enable = true;
    settings = {
      interfaces-config.interfaces = [ lan ];
      lease-database = {
        type = "memfile";
        persist = true;
        name = "/var/lib/kea/dhcp4.leases";
      };
      # authoritative: we own this subnet, so answer immediately (no
      # DHCPDISCOVER delay).
      authoritative = true;
      valid-lifetime = 86400;
      # Unix control socket for the Prometheus kea exporter (:9547).
      control-socket = {
        socket-type = "unix";
        socket-name = "/run/kea/kea-dhcp4.socket";
      };
      subnet4 = [
        ({
          id = 1;
          subnet = lanNet;
          pools = [{ pool = "192.168.99.50 - 192.168.99.200"; }];
          option-data = dhcpOptions;
        }
        // lib.optionalAttrs (reservations != [ ]) { inherit reservations; })
      ];
      loggers = [
        {
          name = "kea-dhcp4";
          # Kea 3.2 rejects a logger with no severity ("illegal severity: 0").
          severity = "INFO";
          output_options = [{ output = "stdout"; }];
        }
      ];
    };
  };

  # ── DNS (Unbound, recursive resolver) ───────────────────────────────────
  services.unbound.enable = true;
  services.unbound.settings.server = {
    # Bind to the LAN gateway so LAN clients can query, and to loopback so the
    # router itself (which points /etc/resolv.conf at 127.0.0.1) can resolve.
    interface = [ gw "127.0.0.1" ];
    access-control = [
      "127.0.0.0/8 allow"
      "${lanNet} allow"
    ];
    # Standard privacy / hardening for a stub-into-recursor box.
    hide-identity = true;
    hide-version = true;
    qname-minimisation = true;
    prefetch = true;
    aggressive-nsec = true;
    # Firefox DoH canary: NXDOMAIN here keeps Firefox from silently switching
    # to DNS-over-HTTPS and bypassing this resolver. Always on, not gated on
    # internalDns (it protects *clients*, not the LAN names).
    local-zone = [ ''"use-application-dns.net." always_nxdomain'' ];
  } // lib.optionalAttrs internalDns.enable {
    # Internal hostnames — authoritative static answers for <name>.<domain>.
    local-zone = [
      ''"use-application-dns.net." always_nxdomain''
      ''"${internalDns.domain}." static''
    ];
    local-data = map (n: ''"${n}.${internalDns.domain}. 3600 IN A ${internalDns.hosts.${n}}"'') (
      builtins.attrNames internalDns.hosts
    );
    # Reverse lookups (192.168.99.x → <name>.home.arpa). Several names share an
    # IP (mgmt + its service aliases), so the first in `hosts` wins the PTR.
    local-data-ptr = lib.mapAttrsToList (n: ip: ''"${ip} ${n}.${internalDns.domain}."''
    ) internalDns.hosts;
  };

  # ── Internal DNS — enable when ready ─────────────────────────────────────
  # (see the `internalDns` block at the top of this file + README §Internal
  # DNS). No other host config changes when you flip it on.

  # Unbound remote control — local TCP on :8953 for the Prometheus exporter.
  # TLS stays ON (unbound's default): unbound-pre-start generates the
  # control/server certs under /var/lib/unbound and the exporter (same user)
  # uses them. A plaintext channel makes the exporter's TLS handshake reset.
  services.unbound.settings.remote-control = {
    control-enable = true;
  };

  # ── Telemetry (pulled by Host 2's Prometheus; nothing installed here) ────
  # Bound to the LAN gateway IP, so reachable across br0 but never from WAN.
  # shortcut: the edge-router trusts the LAN wholesale, so these are LAN-scoped
  # rather than pinned to mgmt's IP specifically; narrowing that means reworking
  # the `trustedInterfaces` model to per-port rules.
  services.prometheus.exporters.node = {
    enable = true;
    listenAddress = gw;
    port = 9100;
    enabledCollectors = [ "systemd" ];
    openFirewall = false; # already reachable via the trusted LAN rule
  };
  services.prometheus.exporters.unbound = {
    enable = true;
    listenAddress = gw;
    port = 9167; # reads remote-control on :8953
    openFirewall = false;
    # Module defaults (ca/cert/key under /var/lib/unbound) are what we want
    # now that the control channel is TLS.
  };
  services.prometheus.exporters.kea = {
    enable = true;
    listenAddress = gw;
    port = 9547;
    targets = [ "/run/kea/kea-dhcp4.socket" ];
    openFirewall = false;
  };

  # ── OTel log shipping (kea/unbound/kernel → Loki on mgmt) ─────────────────
  services.opentelemetry-collector = {
    enable = true;
    package = pkgs.opentelemetry-collector-contrib;
    validateConfigFile = true;
    settings = {
      # each match is a journald field map, not a string (MatchConfig)
      receivers.journald.matches = [
        { _SYSTEMD_UNIT = "kea-dhcp4-server.service"; }
        { _SYSTEMD_UNIT = "unbound.service"; }
        { _TRANSPORT = "kernel"; }
      ];
      extensions.file_storage = {
        directory = "/var/lib/opentelemetry-collector";
        create_directory = true;
      };
      processors.resourcedetection = {
        detectors = [ "system" ];
        system.hostname_sources = [ "os" ];
      };
      exporters.otlphttp = {
        endpoint = "http://192.168.99.10:3100/otlp";
        tls.insecure = true;
      };
      service = {
        extensions = [ "file_storage" ];
        pipelines.logs = {
          receivers = [ "journald" ];
          processors = [ "resourcedetection" ];
          exporters = [ "otlphttp" ];
        };
      };
    };
  };

  # ── Management access (headless box — you need to get back in) ────────────
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      PubkeyAuthentication = true;
    };
    startWhenNeeded = true;
  };

  # ── User ─────────────────────────────────────────────────────────────────
  users.users.drn = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    # Set a real password on first login: `passwd`
    initialPassword = "changeme";
    openssh.authorizedKeys.keys = [
      # dev machine (darrenmeehan@fedora)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK5LOFpTvGdlomaMjY33qWhvybAVYJLZ9efU6wny2NUq hi@drn.ie"
      # ops (home-k8s, same key the app-node workflow uses)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHSmchQ7JS1UcyBy2lMoYuBQs/6H/VgqB+TrArRE6QDW home-k8s"
    ];
  };

  # ── Tooling for diagnosing on the box ─────────────────────────────────────
  environment.systemPackages = with pkgs; [
    vim
    curl
    tcpdump
    mtr
    bind # provides `dig`, `host`
    ripgrep
    git
  ];
}
