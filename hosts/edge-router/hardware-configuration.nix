# Hardware configuration for the edge-router (CWT N18 Mini PC).
#
# *** DO NOT USE THIS VERBATIM FOR INSTALL *** — it is a deliberately generic
# bootstrap so the router config evaluates on any box (including the CI/dev
# host) for building the ISO. The disk layout is the
# standard NixOS one; the NixOS installer will partition + format the real
# disk at install time.
#
# After installation, regenerate on the target to lock in the real hardware:
#   nixos-generate-config --root /mnt
# then copy the generated hardware-configuration.nix into hosts/edge-router/.

{ config, lib, modulesPath, ... }:

{
  imports = [ (modulesPath + "/profiles/minimal.nix") ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  # The install procedure creates a GPT disk with a FAT32 ESP mounted at /boot
  # (docs/networking-setup.md step 4), so the loader is systemd-boot. GRUB with
  # `device = "/dev/sda"` installs an MBR bootloader the ESP layout never boots.
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/boot";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  boot.loader.systemd-boot.enable = lib.mkDefault true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  swapDevices = [ ];

  # Let any ethernet the box has come up so `ip link` can tell us which port
  # is WAN and which is LAN during the guided setup.
  networking.useDHCP = lib.mkDefault true;
}