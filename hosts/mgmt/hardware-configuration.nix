# Hardware configuration for mgmt (ThinkStation).
#
# *** DO NOT USE THIS VERBATIM FOR INSTALL *** — deliberately generic so the
# config evaluates on any host for building. After install, regenerate on the
# target:
#   nixos-generate-config --root /mnt
# and copy the generated hardware-configuration.nix into hosts/mgmt/.

{ config, lib, modulesPath, ... }:

{
  imports = [ (modulesPath + "/profiles/minimal.nix") ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  # GPT + ESP mounted at /boot (same layout the install procedure creates), so
  # the loader is systemd-boot, not GRUB on an MBR.
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/boot";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  swapDevices = [ ];

  boot.loader.systemd-boot.enable = lib.mkDefault true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  # DHCP placeholder so the NIC is up during guided install; the real static
  # IP is forced in default.nix.
  networking.useDHCP = lib.mkDefault true;
}