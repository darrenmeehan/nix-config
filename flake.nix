{
  description = "Nix Configuration, including Home-Manager";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nix-colors.url = "github:misterio77/nix-colors";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Rust toolchains for project devShells (templates/rust). Deliberately not a
    # global toolchain: each project's flake takes its own from this overlay.
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The curam engine links rusqlite's bundled sqlite3. nixpkgs-unstable's
    # cargo builds it but fails to link it (`cannot find -lsqlite3`, dynamic
    # `-lsqlite3` with no sqlite in the link path), while this rev builds and
    # runs it: the same nixpkgs curam-security pins in its own flake.lock, so the
    # engine is built in the environment its repo expects. Pinned by rev rather
    # than by branch so a nixos-25.05 advance cannot move the engine's build.
    nixpkgs-curam.url = "github:NixOS/nixpkgs/ac62194c3917d5f474c1a844b6fd6da2db95077d";

    # Declarative secrets at /run/secrets (hevy sync on app-node, future use)
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

  };

  outputs = { self, nixpkgs, home-manager, ... }@inputs: {

    # Install packages in /etc/profiles
    # Necessary to use 'nixos-rebuild build-vm'
    # home-manager.nixosModules.home-manager.useUserPackages = true;
    # Use the global pkgs that is configured via
    # the system level nixpkgs options
    # home-manager.nixosModules.home-manager.useGlobalPkgs = true;

    # NixOS Configurations
    nixosConfigurations = {
      media = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/proxmox-image.nix"
          ./hosts/media
          ./hosts/nix-ld.nix
          ./hosts/media/proxmox.nix
          {
            nixpkgs.hostPlatform = "x86_64-linux";
          }
        ];
      };
      # FIXME I'm not sure how to allow image creation, along with follow up configuration changes
      rocinante = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./hosts/rocinante
          ./hosts/nix-ld.nix
          "${nixpkgs}/nixos/modules/virtualisation/proxmox-image.nix"
          ./hosts/rocinante/proxmox.nix
          #   ./home/home.nix
          home-manager.nixosModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              users.drn = {
                home.homeDirectory = "/home/drn";
                home = {
                  username = "drn";
                  stateVersion = "24.05";
                };
              };
            };
          }
        ];
        specialArgs = {
          # pkgs = pkgs;
          diskSize = 128 * 1024;
          bootSize = 512;
          memorySize = 1024 * 8;
        };
      };
      # Application-agnostic single-node k3s platform (first app: fitness).
      # See hosts/app-node/README.md.
      app-node = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./hosts/app-node
          ./hosts/nix-ld.nix
          inputs.sops-nix.nixosModules.sops
          "${nixpkgs}/nixos/modules/virtualisation/proxmox-image.nix"
          ./hosts/app-node/proxmox.nix
        ];
      };

      # Edge Router (CWT N18 Mini PC) — Data Plane. Firewall/NAT/DHCP/DNS.
      # See hosts/edge-router/README.md.
      edge-router = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./hosts/edge-router
          ./hosts/nix-ld.nix
          ./hosts/edge-router/hardware-configuration.nix
        ];
      };

      # Management Server (ThinkStation) — Management Plane.
      # UniFi + Prometheus + Grafana. See hosts/mgmt/README.md.
      mgmt = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./hosts/mgmt
          ./hosts/nix-ld.nix
          ./hosts/mgmt/hardware-configuration.nix
        ];
      };

      # Media Server (Proxmox VM) — Jellyfin + the *arr stack + Tailscale.
      # See hosts/media/README.md.

      # dev-1 (Proxmox VM) — pi sessions that outlive the laptop, plus the
      # rust / npm / fly / docker dev box. See hosts/dev-1/README.md.
      # Quoted: the attribute name has a hyphen.
      "dev-1" = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./hosts/dev-1
          # Federated docs hub: merges every project's docs/ into one Zola site
          # and serves it on the tailnet. See docs-hub/README.md.
          ./hosts/dev-1/docs-hub.nix
          ./hosts/nix-ld.nix
          "${nixpkgs}/nixos/modules/virtualisation/proxmox-image.nix"
          ./hosts/dev-1/proxmox.nix
          # Only pi's settings + guardrails file are managed here (declared
          # rather than hand-edited); pi-bolt itself is a systemPackage so the
          # remote-control unit's /run/current-system/sw/bin/pi-bolt still
          # resolves. See hosts/dev-1/pi.nix.
          home-manager.nixosModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              users.drn = {
                imports = [
                  ./hosts/dev-1/pi.nix
                  # Identity and gh, shared with the laptop so the two cannot
                  # drift. gh's credential helper takes precedence over the
                  # generic libsecret one for github.com, so the missing keyring
                  # on this headless box never matters.
                  ./hosts/dev-1/git.nix
                  ./home/configs/gh.nix
                  # The laptop's starship prompt. Its bash integration lands in
                  # ~/.bashrc, so bash has to be enabled here — but
                  # home/configs/bash.nix is deliberately not imported: its
                  # aliases send docker to podman and this box runs real Docker.
                  ./home/configs/starship.nix
                ];
                programs.bash.enable = true;
                home = {
                  username = "drn";
                  homeDirectory = "/home/drn";
                  stateVersion = "26.11";
                };
              };
            };
          }
        ];
      };
    };

    # Project scaffolds: `nix flake init -t ~/code/nix-config#rust`
    templates.rust = {
      path = ./templates/rust;
      description = "Rust devShell (rust-overlay: rustc, cargo, rust-analyzer, clippy) for direnv";
    };

    # Home-Manager Configurations (standalone — also the way non-NixOS
    # machines like the Fedora laptop are brought under management)
    homeConfigurations = {
      "mac@personal" = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.x86_64-linux.extend (final: prev: {
          pi-bolt = final.callPackage ./pkgs/pi-bolt/package.nix { };
          pi-extensions = final.callPackage ./pkgs/pi-extensions/default.nix { };
          # Local checkouts pinned by rev, built lazily — see pkgs/curam. Not
          # flake inputs: nix fetches those for every output of the flake, so
          # hosts without the checkouts could not evaluate any configuration.
          curam-membrane = final.callPackage ./pkgs/curam/engine.nix {
            rustPlatform = inputs.nixpkgs-curam.legacyPackages.x86_64-linux.rustPlatform;
          };
          curam-membrane-driver = final.callPackage ./pkgs/curam/driver.nix { };
        });
        modules = [
          ./home/home.nix
          {
            home.username = "mac";
            home.homeDirectory = "/home/mac";
          }
        ];
        # extraSpecialArgs = { inherit nix-colors; };
      };
      "drn@dev" = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.x86_64-linux.extend (final: prev: {
          pi-bolt = final.callPackage ./pkgs/pi-bolt/package.nix { };
          pi-extensions = final.callPackage ./pkgs/pi-extensions/default.nix { };
          # Local checkouts pinned by rev, built lazily — see pkgs/curam. Not
          # flake inputs: nix fetches those for every output of the flake, so
          # hosts without the checkouts could not evaluate any configuration.
          curam-membrane = final.callPackage ./pkgs/curam/engine.nix {
            rustPlatform = inputs.nixpkgs-curam.legacyPackages.x86_64-linux.rustPlatform;
          };
          curam-membrane-driver = final.callPackage ./pkgs/curam/driver.nix { };
        });
        modules = [
          ./home/home.nix
          {
            home.username = "drn";
            home.homeDirectory = "/home/drn";
          }
        ];
      };
      "rocinante" = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.x86_64-linux.extend (final: prev: {
          pi-bolt = final.callPackage ./pkgs/pi-bolt/package.nix { };
          pi-extensions = final.callPackage ./pkgs/pi-extensions/default.nix { };
          # Local checkouts pinned by rev, built lazily — see pkgs/curam. Not
          # flake inputs: nix fetches those for every output of the flake, so
          # hosts without the checkouts could not evaluate any configuration.
          curam-membrane = final.callPackage ./pkgs/curam/engine.nix {
            rustPlatform = inputs.nixpkgs-curam.legacyPackages.x86_64-linux.rustPlatform;
          };
          curam-membrane-driver = final.callPackage ./pkgs/curam/driver.nix { };
        });
        modules = [
          ./home/home.nix
          {
            home.username = "drn";
            home.homeDirectory = "/home/drn";
          }
        ];
      };
      # This Fedora laptop (darrenmeehan@fedora)
      "darrenmeehan@fedora" = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.x86_64-linux.extend (final: prev: {
          pi-bolt = final.callPackage ./pkgs/pi-bolt/package.nix { };
          pi-extensions = final.callPackage ./pkgs/pi-extensions/default.nix { };
          # Local checkouts pinned by rev, built lazily — see pkgs/curam. Not
          # flake inputs: nix fetches those for every output of the flake, so
          # hosts without the checkouts could not evaluate any configuration.
          curam-membrane = final.callPackage ./pkgs/curam/engine.nix {
            rustPlatform = inputs.nixpkgs-curam.legacyPackages.x86_64-linux.rustPlatform;
          };
          curam-membrane-driver = final.callPackage ./pkgs/curam/driver.nix { };
        });
        modules = [
          ./home/home.nix
          # GNOME power/lock policy — only this machine runs GNOME.
          ./home/configs/gnome-laptop.nix
          # Laptop-specific bits: keep the shell env and git auth that this
          # machine already has, instead of throwing them away on switch.
          {
            home.username = "darrenmeehan";
            home.homeDirectory = "/home/darrenmeehan";

            # Preserve the environment the hand-written ~/.bashrc exports
            programs.bash.bashrcExtra = ''
              . /etc/bashrc
              # Up/Down: search history by the current command prefix (type
              # a few chars, then arrow through matches)
              bind '"\e[A": history-search-backward'
              bind '"\e[B": history-search-forward'
              export ANDROID_HOME=/usr/local/android-sdk
              export PATH=$PATH:$ANDROID_HOME/cmdline-tools/latest/bin
              export PATH=$PATH:$ANDROID_HOME/platform-tools
              export CAPACITOR_ANDROID_STUDIO_PATH=$ANDROID_HOME/cmdline-tools/latest/bin
              export FLYCTL_INSTALL="/home/darrenmeehan/.fly"
              export PATH="$FLYCTL_INSTALL/bin:$PATH"
              # No rustup shim on PATH: cargo/rustc/rust-analyzer come from each
              # project's devShell through direnv (see templates/rust).
              export PODMAN_COMPOSE_WARNING_LOGS=false
              # bun (was in the hand-written ~/.bash_profile)
              export BUN_INSTALL="$HOME/.bun"
              export PATH="$BUN_INSTALL/bin:$PATH"
              export PATH="/home/darrenmeehan/.local/bin:$PATH"
            '';

            # Same env for zsh (login shell as of 2026-01); home-switch not
            # sourced from bashrc anymore
            programs.zsh = {
              shellAliases = {
                home-switch = "home-manager switch --flake \"$HOME/code/nix-config#\$USER@\$(hostname)\" -b backup";
                hm = "home-switch";
              };
              envExtra = ''
                export ANDROID_HOME=/usr/local/android-sdk
                export PATH=$PATH:$ANDROID_HOME/cmdline-tools/latest/bin
                export PATH=$PATH:$ANDROID_HOME/platform-tools
                export CAPACITOR_ANDROID_STUDIO_PATH=$ANDROID_HOME/cmdline-tools/latest/bin
                export FLYCTL_INSTALL="/home/darrenmeehan/.fly"
                export PATH="$FLYCTL_INSTALL/bin:$PATH"
                export PODMAN_COMPOSE_WARNING_LOGS=false
                # No rustup shim on PATH — devShells provide the toolchain.
                export BUN_INSTALL="$HOME/.bun"
                export PATH="$BUN_INSTALL/bin:$PATH"
                export PATH="/home/darrenmeehan/.local/bin:$PATH"
              '';
            };
          }
        ];
      };
    };

    # Formatter Configuration
    formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.nixpkgs-fmt;

    # Repo tooling that does not belong in the global profile: `nix develop -c d2`
    # renders docs/diagrams/*.d2 (see scripts/render-diagrams.sh).
    devShells.x86_64-linux.default = nixpkgs.legacyPackages.x86_64-linux.mkShell {
      packages = [ nixpkgs.legacyPackages.x86_64-linux.d2 ];
    };

    # Host 1 (edge-router) build artifacts.
    #   nix build .#edge-router-iso        → bootable USB installer ISO
    packages.x86_64-linux = {

      # Bootable USB installer ISO — built natively by nixpkgs (the old
      # `nixos-generators` input was dropped; `installation-cd-base.nix` is the
      # same base the upstream `install-iso` format wraps).
      edge-router-iso = (nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./hosts/edge-router
          ./hosts/edge-router/hardware-configuration.nix
          "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-base.nix"
          # Silences the 26.11 `boot.zfs.forceImportRoot` default-warning (we
          # don't use ZFS; false is also the new upstream-safe default).
          { boot.zfs.forceImportRoot = false; }
        ];
      }).config.system.build.isoImage;

      # `nix run .#hub-sync` — aggregate every project's docs/ into the Zola hub
      # and build it. The same package the dev-1 timer runs; sources and site
      # config live in ./docs-hub.
      hub-sync = nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/docs-hub.nix { };
    };
  };
}
