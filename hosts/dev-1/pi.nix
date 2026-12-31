{ pkgs, ... }:
# home-manager side of dev-1: only the pi files, so they are declared rather
# than hand-edited on the box. pi-bolt itself is a systemPackage (the remote
# control unit points at /run/current-system/sw/bin/pi-bolt), so it is not
# installed again here.
let
  # Same shared config as the laptop, with pi-curam-security left out.
  piConfig = import ../../pkgs/pi-bolt/pi-config.nix {
    inherit pkgs;
    pi-curam-security = false;
  };
  # Remote control on: the phone drives sessions on this box, and a store-path
  # settings file cannot be edited by `pi-bolt remote-control enable`, so it has
  # to be declared here. The laptop leaves it off.
  settings = piConfig.settings // {
    remoteControl = {
      enabled = true;
    };
  };
in
{
  # `piConfig.homeFiles` adds the hook files shared with the laptop (the
  # fenix-voice watch-policy — outside extensions/ on purpose, see
  # pkgs/pi-bolt/pi-config.nix).
  home.file = piConfig.homeFiles // {
    ".pi/agent/settings.json" = {
      source = (pkgs.formats.json { }).generate "settings.json" settings;
      force = true;
    };

    ".pi/agent/extensions/guardrails.json" = {
      source = (pkgs.formats.json { }).generate "guardrails.json" piConfig.guardrails;
      force = true;
    };

    # The global instructions every session loads — the same file the laptop
    # gets, from home/configs so the two machines cannot drift. `force`: an
    # scp'd copy from before this was declared may already exist on the box.
    ".pi/agent/AGENTS.md" = {
      source = ../../home/configs/pi-agent-AGENTS.md;
      force = true;
    };
  };
}
