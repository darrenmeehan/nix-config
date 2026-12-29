{ pkgs, ... }:
let
  # nixpkgs wraps pi with nodejs 24.21.0, which predates the Oct 2026 TLS
  # fixes (Plannotator warns). Run the same bundle on nodejs_26 (26.13.0).
  # Drop this wrapper once nixpkgs' `nodejs` is >= 24.22.1.
  pi = pkgs.writeShellScriptBin "pi" ''
    export PI_SKIP_VERSION_CHECK=1 PI_TELEMETRY=0
    export PATH=${pkgs.lib.makeBinPath [ pkgs.ripgrep pkgs.fd ]}:$PATH
    exec ${pkgs.nodejs_26}/bin/node ${pkgs.pi-coding-agent}/lib/node_modules/pi-monorepo/dist/bundle/cli.js "$@"
  '';
in
{
  targets.genericLinux.enable = true;

  # Non-NixOS GPU driver env (mesa/libglvnd/… linked into /run/opengl-driver)
  # is on by default when genericLinux is enabled. Ghostty needs it (EGL), so
  # it is left on. First run per host: `sudo non-nixos-gpu-setup` (installs a
  # Fedora tmpfiles.d rule that recreates /run/opengl-driver at boot).
  targets.genericLinux.gpu.enable = true;

  nixpkgs = {
    config = {
      allowUnfree = true;
    };
  };

  # Let Home Manager install and manage itself
  programs.home-manager.enable = true;

  home = {
    # Home Manager release
    stateVersion = "24.05";

    # Packages to be installed
    packages = with pkgs; [
      # Utils
      age # age-keygen: encryption keys for sops + home-k8s secrets
      awscli2
      bat # `cat` clone
      bitwarden-desktop # Password Manager
      bottom # Display process information (`top` alternative)
      caddy # Web server
      curl # I want a newer version than the one provided by Ubuntu
      dive # Docker image explorer
      dust # Disk space usage (`du` alternative)
      eza # File listing (`ls` alternative)
      fd # Find files/folders (`find` alternative)
      feh # Command line image viewer
      flyctl # Fly.io CLI
      gcc # C compiler
      gitleaks # Git repository secrets checker
      htop # Display process information (`top` alternative)
      jq # Command line JSON parser
      just # Command runner
      loco # Loco CLI
      # sea-orm-cli # Sea ORM CLI
      # Commented out until its build works on the current nixpkgs pin (f4a03c0): it
      # links without -lsqlite3 and the activation build fails with
      # `ld.bfd: cannot find -lsqlite3`. That blocks every home-manager
      # switch, not just the package. Put it back when nixpkgs is bumped or
      # the package is overridden with sqlite in its build inputs.
      sops # Encrypt/decrypt secrets (home-k8s, .sops.yaml)
      fastfetch # System information
      nemo # File manager
      nixfmt # Nix formatter
      # nixfmt-rfc-style new RFC 166-style formatter
      niv # Nix dependency management
      nmap # Network exploration
      ripgrep # Fast grep
      ruff # Fast Python linter
      taskwarrior2 # Task manager
      tig # git text-mode interface
      tcpdump # Network packet analyzer
      tldr # Help pages
      tree # Display directory struture
      wget # Download files

      # For scones.ie
      postgresql_17 # libpq + server; replaces dnf postgresql17
      libpqxx # C++ library for PostgreSQL. Needed for scones.ie for some reason
      sqlite # SQLite database CLI
      # shell doesnt seem to work
      diesel-cli
      # Apps
      # No `tailscale` here: the daemon owns the version. NixOS hosts get the
      # client from `services.tailscale.enable`'s systemPackages; the Fedora
      # laptop gets client+daemon together from dnf
      # (scripts/setup-tailscale.sh). A nix client shadowing the dnf daemon
      # would be a version-mismatched pair.
      filezilla # FTP client
      gimp # Image editor
      libreoffice # Office suite
      meld # Diff tools
      vlc # Media player
      yt-dlp # Download videos from YouTube

      # Fedora tools moved from dnf (previously RPM-installed).
      # The Oct 30 lock still has older wezterm/go; `nix flake update nixpkgs`
      # first if you want the same versions as the RPMs.
      wezterm # was copr wezfurlong/wezterm-nightly
      go_1_27 # was dnf golang 1.27.3
      cmake # 4.4.4, newer than dnf's 4.3.0
      jdk25 # was dnf java-latest-openjdk 27 EA; nixpkgs has 25, no 27 yet
      perl # 5.42.3, older than dnf's 5.44.0 - leave in dnf if you need 5.44
      flex
      bison
      gperf
      ccache
      ninja
      google-chrome # was the google-chrome repo
      zoom-us # was dnf zoom; nixpkgs' `zoom` is a Z-Code game interpreter
      mediawriter # Fedora Media Writer
      libredwg # was copr tadej/libredwg 0.12.4 (fc35, five releases stale)

      # Browsers
      chromium
      # firefox

      # Fonts
      # 2026 nixpkgs: nerdfonts.override is gone; each family is its own
      # package under pkgs.nerd-fonts. No Terminus family exists (dropped).
      nerd-fonts.dejavu-sans-mono
      nerd-fonts.droid-sans-mono
      nerd-fonts.fira-code
      nerd-fonts.hack
      nerd-fonts.jetbrains-mono
      nerd-fonts.liberation
      twitter-color-emoji
      noto-fonts-color-emoji
      powerline-fonts

      podman
      podman-compose

      # LibreCAD — dnf install conflicts with libredwg's dwg2dxf; use Nix
      # instead (2.2.1.x always, no rpm file fights).
      librecad

      # Languages
      # 24.21.0 predates the Oct 2026 TLS fixes; 26.13.0 has them.
      nodejs_26
      # No global rust toolchain: each project gets rustc/cargo/rust-analyzer
      # from its own flake devShell via direnv. See templates/rust.
      nixd
      nixpkgs-fmt

      # Coding agent (pi) — replaces the stray global npm install in
      # ~/.local/lib/node_modules. Extensions still live in ~/.pi/agent/npm/
      # and are updated via `pi update --extensions`.
      pi
      herdr # Agent multiplexer that lives in your terminal

      ansible-lint
      ansible
      # python312 → sphinx 9.2.0 (pulled in by pip's build) needs py3.13+, so
      # track the default python3 instead of naming a version
      (python3.withPackages (ps: with ps; [
        packer
        pip
        tox
        podman
        podman-compose
        podman-desktop
      ]))

      # FIXME How to add this to menus, with icon?
      signal-desktop # Encryted messaging
      spotify
      vim
      wireshark-cli
      wireguard-go
      zola
    ];
  };
  # Allow fontconfig to discover installed fonts and configurations
  fonts.fontconfig.enable = true;

  # Programs and configurations to be installed
  imports = [
    ./configs/alacritty.nix
    ./configs/autojump.nix
    ./configs/bash.nix
    # ./configs/dconf.nix
    ./configs/direnv.nix
    ./configs/firefox.nix
    ./configs/fzf.nix
    ./configs/gh.nix
    ./configs/ghostty.nix
    ./configs/git.nix
    ./configs/neovim.nix
    ./configs/pi-bolt.nix
    ./configs/pi-sdk-peer.nix
    ./configs/podman.nix
    ./configs/polybar.nix
    ./configs/rofi.nix
    ./configs/ssh.nix
    ./configs/starship.nix
    ./configs/tmux.nix
    ./configs/ui-ux-pro-max-skill.nix
    ./configs/vscode.nix
    ./configs/zsh.nix
  ];

  systemd.user.services.polybar = {
    Install.WantedBy = [ "graphical-session.target" ];
  };

}
