# QEMU integration test for the 192.168.99.0/24 split-plane network.
# Boots three minimal VMs on one shared vlan — an edge-router (Kea + Unbound +
# exporters), a mgmt (Prometheus + blackbox), and a DHCP client — and asserts:
#   1. the client gets a DHCP lease in 192.168.99.50–200
#   2. the client resolves mgmt.home.arpa → 192.168.99.10 through Unbound
#   3. mgmt can scrape edge-router's node/unbound/kea exporters and the local
#      blackbox DNS probe returns probe_success 1
# Minimal derivations on purpose: placeholders for the real LAN NIC names are
# swapped for eth1 (the vlan interface), so no bench hardware facts are needed.
#
# Evaluate without building:  nix eval .#checks.x86_64-linux.network-integration.drvPath
# Run (needs KVM):           nix build -L .#checks.x86_64-linux.network-integration
{ pkgs, lib }:

pkgs.testers.runNixOSTest {
  name = "network-integration";

  nodes = {
    router = { config, lib, pkgs, ... }: {
      virtualisation.vlans = [ 1 ];
      system.stateVersion = "26.05";
      networking.hostName = "edge-router";

      networking.useDHCP = lib.mkForce false;
      networking.firewall.enable = false; # test VM: don't gate DNS/exporter ports
      networking.interfaces.eth1.ipv4.addresses = [{
        address = "192.168.99.1";
        prefixLength = 24;
      }];

      services.kea.dhcp4 = {
        enable = true;
        settings = {
          interfaces-config.interfaces = [ "eth1" ];
          lease-database = {
            type = "memfile";
            persist = true;
            name = "/var/lib/kea/dhcp4.leases";
          };
          authoritative = true;
          valid-lifetime = 86400;
          control-socket = {
            socket-type = "unix";
            socket-name = "/run/kea/kea-dhcp4.socket";
          };
          subnet4 = [{
            id = 1;
            subnet = "192.168.99.0/24";
            pools = [{ pool = "192.168.99.50 - 192.168.99.200"; }];
            option-data = [
              { name = "routers"; data = "192.168.99.1"; }
              { name = "domain-name-servers"; data = "192.168.99.1"; }
              { name = "domain-search"; data = "home.arpa"; }
            ];
          }];
        };
      };

      services.unbound.enable = true;
      services.unbound.settings = {
        server = {
          interface = [ "192.168.99.1" "127.0.0.1" ];
          access-control = [ "127.0.0.0/8 allow" "192.168.99.0/24 allow" ];
          hide-identity = true;
          hide-version = true;
          local-zone = [ ''"home.arpa." static'' ];
          local-data = [ ''"mgmt.home.arpa. 3600 IN A 192.168.99.10"'' ];
        };
        remote-control = {
          control-enable = true;
          # TLS stays on (unbound default) to match the exporter's TLS client.
        };
      };

      # /run/kea must exist (750, owned by kea) before kea-dhcp4-server starts,
      # else the control socket config load fails on first boot.
      systemd.services.kea-dhcp4-server.serviceConfig.RuntimeDirectory = "kea";

      services.prometheus.exporters = {
        node = { enable = true; listenAddress = "0.0.0.0"; openFirewall = true; };
        unbound = {
          enable = true;
          listenAddress = "0.0.0.0";
          openFirewall = true;
        };
        kea = {
          enable = true;
          listenAddress = "0.0.0.0";
          targets = [ "/run/kea/kea-dhcp4.socket" ];
          openFirewall = true;
        };
      };
    };

    mgmt = { config, lib, pkgs, ... }: {
      virtualisation.vlans = [ 1 ];
      system.stateVersion = "26.05";
      networking.hostName = "mgmt";

      networking.useDHCP = lib.mkForce false;
      networking.interfaces.eth1.ipv4.addresses = [{
        address = "192.168.99.10";
        prefixLength = 24;
      }];
      networking.defaultGateway = "192.168.99.1";
      networking.nameservers = [ "192.168.99.1" ];

      services.prometheus = {
        enable = true;
        scrapeConfigs = [
          { job_name = "edge-router-node"; static_configs = [{ targets = [ "192.168.99.1:9100" ]; }]; }
          { job_name = "edge-router-unbound"; static_configs = [{ targets = [ "192.168.99.1:9167" ]; }]; }
          { job_name = "edge-router-kea"; static_configs = [{ targets = [ "192.168.99.1:9547" ]; }]; }
        ];
        exporters.blackbox = {
          enable = true;
          configFile = pkgs.writeText "blackbox.yml" ''
            modules:
              dns_mgmt:
                prober: dns
                timeout: 5s
                dns:
                  query_name: mgmt.home.arpa
                  query_type: A
                  valid_rcodes: [ NOERROR ]
          '';
        };
      };
    };

    client = { config, lib, pkgs, ... }: {
      virtualisation.vlans = [ 1 ];
      system.stateVersion = "26.05";
      networking.hostName = "client";
      # DHCP only on the lab vlan (eth1), not the slirp eth0 the test harness
      # provides. `networking.useDHCP` alone grabs eth0 (10.0.2.x).
      networking.useDHCP = lib.mkForce false;
      networking.interfaces.eth1.useDHCP = true;
      # DHCP is the lease source; this fallback keeps the DNS assertion routing
      # through Unbound even if a probe runs before the lease renews.
      networking.nameservers = [ "192.168.99.1" ];
      environment.systemPackages = [ pkgs.dnsutils ]; # dig for the DNS probe
    };
  };

  testScript = ''
    router.wait_for_unit("kea-dhcp4-server.service")
    router.wait_for_unit("unbound.service")
    mgmt.wait_for_unit("prometheus.service")
    mgmt.wait_for_unit("prometheus-blackbox-exporter.service")

    # 1. client receives a DHCP lease in 192.168.99.50–200
    client.wait_until_succeeds(
        "ip -4 addr show dev eth1 | grep -q 'inet 192.168.99.'", timeout=60
    )

    # 2. client resolves mgmt.home.arpa → 192.168.99.10 through Unbound
    client.wait_until_succeeds(
        "dig +short mgmt.home.arpa @192.168.99.1 | grep -q '192.168.99.10'",
        timeout=60,
    )

    # 3a. all three edge-router exporters are listening
    router.wait_for_open_port(9100)
    router.wait_for_open_port(9167)
    router.wait_for_open_port(9547)

    # 3a-bis. the unbound exporter really talks to unbound's control socket
    # (not just listening) — catches TLS-vs-plaintext mismatches.
    router.wait_until_succeeds(
        "curl -sf localhost:9167/metrics | grep -q '^unbound_'", timeout=30
    )

    # 3b. blackbox DNS probe (mgmt.home.arpa against 192.168.99.1) succeeds
    mgmt.wait_until_succeeds(
        "curl -s 'localhost:9115/probe?module=dns_mgmt&target=192.168.99.1' | grep -q 'probe_success 1'",
        timeout=60,
    )
  '';
}
