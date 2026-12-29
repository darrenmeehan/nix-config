# Taken from https://github.com/timhourigan/nix-config/blob/main/home/configs/vscode.nix

{ pkgs, ... }:

{
  programs.vscode = {
    enable = true;
    package = pkgs.vscode;
    profiles.default = {
      enableUpdateCheck = false;
      enableExtensionUpdateCheck = false;
      extensions = with pkgs.vscode-extensions; [
      # Search with:
      # https://search.nixos.org/packages?channel=unstabletype=packages&query=vscode-extensions
      # Languages
      ms-vscode.makefile-tools # Makefile
      # Markdown
      yzhang.markdown-all-in-one
      bierner.markdown-checkbox
      bierner.markdown-emoji
      # bierner.markdown-preview-github-styles
      # bierner.github-markdown-preview
      bbenoist.nix # Nix
      # Python
      ms-python.python
      ms-python.vscode-pylance
      rust-lang.rust-analyzer # Rust (server from the project devShell, see below)
      mkhl.direnv # loads .envrc into the editor, so rust-analyzer is on PATH
      redhat.vscode-yaml # YAML
      # Git
      eamodio.gitlens
      donjayamanne.githistory
      # donjayamanne.git-extension-pack
      codezombiech.gitignore
      # Github
      # Copilot is built into VS Code now; the standalone extensions were
      # removed from nixpkgs (2026-12-11).
      github.vscode-pull-request-github
      github.vscode-github-actions
      # ziyasal.vscode-open-in-github
      # Languages / Syntax

      golang.go
      visualstudioexptteam.vscodeintellicode
      coolbear.systemd-unit-file
      streetsidesoftware.code-spell-checker
      # Editor appearance
      johnpapa.vscode-peacock
      pkief.material-icon-theme
      dracula-theme.theme-dracula
      editorconfig.editorconfig

      # Formatting
      esbenp.prettier-vscode
      redhat.ansible
      tamasfe.even-better-toml
      # renan-msv.ac3d-syntax
      # maelvalais.autoconf
      mikestead.dotenv
      jnoortheen.nix-ide
      # Spelling
      streetsidesoftware.code-spell-checker
      # Remote
      ms-vscode-remote.remote-containers
      ms-vscode-remote.remote-ssh
      # ms-vscode-remote.remote-wsl
      # ms-vscode-remote.vscode-remote-extensionpack
      # Containers
      ms-azuretools.vscode-docker
      ];
      userSettings = {
      # Rust tooling comes from the project's devShell (direnv), not a global
      # install or the extension's own download. Open the folder, let the direnv
      # extension load .envrc, and this resolves to the flake's rust-analyzer.
      "rust-analyzer.server.path" = "rust-analyzer";
      "rust-analyzer.check.command" = "clippy";
      # Use podman instead of docker
      "dev.containers.dockerPath" = "podman";
      # Material Icons
      "workbench.iconTheme" = "material-icon-theme";
      # No startup splashscreen
      "workbench.startupEditor" = "none";
      # Git config
      "git.confirmSync" = false;
      "git.ignoreRebaseWarning" = true;
      # No confirm on drag and drop
      "explorer.confirmDragAndDrop" = false;
      # No confirm on delete
      "explorer.confirmDelete" = false;
      # Turn off telemetry
      "telemetry.telemetryLevel" = "off";
      # Turn off Redhat telemetry
      "redhat.telemetry.enabled" = false;
      # Turn off auto-updates, let Nix manage
      "update.mode" = "none";
      # Trim newlines at end of file
      "files.trimFinalNewlines" = true;
      # Display trimmed whitespace
      "diffEditor.ignoreTrimWhitespace" = false;
      "files.autoSave" = "afterDelay";
      "[python]" = {
        "editor.formatOnType" = true;
        "editor.formatOnSave" = true;
        "editor.formatOnPaste" = true;
      };
      "cSpell.userWords" = [
        "appender"
        "nixpkgs"
        "nixos"
        "nixpkgs-mozilla"
        "blackbox"
        "cowsay"
        "changeme"
        "darrenmeehan"
        "deadpool"
        "healthcheck"
        "relme"
        "reqwest"
      ];

      "nix.formatterPath" = "nixpkgs-fmt";
      "nixpkgs-fmt" = "";
      "nix.enableLanguageServer" = true;
      "nix.serverPath" = "nixd";
      "nix.serverSettings" = {
        "formatting" = {
          "command" = "nix fmt";
        };
      };
    };
    };
  };
}
