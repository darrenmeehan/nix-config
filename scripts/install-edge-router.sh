#!/usr/bin/env bash
# Install edge-router on the CWT N18 (docs/networking-setup.md §4).
# WIPES the target disk. Refuses a USB disk (that's the installer stick).
#
# Usage: sudo ./scripts/install-edge-router.sh /dev/sda
set -euo pipefail

DISK="${1:?usage: $0 /dev/sdX}"
FLAKE="${FLAKE:-/root/nix-config}"
HOST="edge-router"

[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }
[ -b "$DISK" ] || { echo "$DISK is not a block device" >&2; exit 1; }
[ -f "$FLAKE/flake.nix" ] || { echo "no flake at $FLAKE" >&2; exit 1; }
[ "$(lsblk -ndo TRAN "$DISK")" != "usb" ] || {
  echo "$DISK is a USB device — that's the installer stick, refusing" >&2; exit 1; }

# nvme0n1 -> nvme0n1p1, sda -> sda1
P=""; [ -d "/sys/block/$(basename "$DISK")/$(basename "$DISK")p1" ] && P="p"
P1="${DISK}${P}1"
P2="${DISK}${P}2"

echo "WIPING $DISK ($(lsblk -ndo MODEL "$DISK" 2>/dev/null || echo unknown))"
echo "  -> partitions: $P1 (ESP)  $P2 (root)"
echo "  -> installing $FLAKE#$HOST"
sleep 5   # Ctrl-C now if this is the wrong disk

export NIX_CONFIG="experimental-features = nix-command flakes"

parted "$DISK" -- mklabel gpt
parted "$DISK" -- mkpart ESP fat32 1MiB 300MiB
parted "$DISK" -- set 1 esp on
parted "$DISK" -- mkpart NixOS ext4 300MiB 100%
partprobe "$DISK" 2>/dev/null || true
udevadm settle 2>/dev/null || sleep 3

mkfs.fat -F32 -n boot "$P1"
mkfs.ext4 -F -L nixos "$P2"

mkdir -p /mnt
mount "$P2" /mnt
mkdir -p /mnt/boot
mount "$P1" /mnt/boot

nixos-install --flake "$FLAKE#$HOST" --no-root-passwd

echo
echo "done. reboot, then: passwd (user drn)"
