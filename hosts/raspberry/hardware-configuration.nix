# TEMPLATE — replace with `nixos-generate-config` output from the real Pi 5!
#
# rebuild.sh refuses switch/boot/test/--install while the placeholder UUIDs
# below are present, while still allowing `build` / `dry-build` evaluation.
#
# On the Raspberry Pi 5:
#   sudo nixos-generate-config --show-hardware-config > /tmp/hw.nix
#   cp /tmp/hw.nix ~/base-nix/hosts/raspberry/hardware-configuration.nix
{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "usbhid"
    "usb_storage"
    "uas"
    "sd_mod"
    "pcie-brcmstb"
    "clk-rp1"
    "rp1_pci"
    "pinctrl-rp1"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ ];
  boot.extraModulePackages = [ ];

  # Official NixOS ARM64 SD image layout: ext4 root (NIXOS_SD, containing
  # /boot/extlinux) plus FAT32 Raspberry Pi firmware partition (/boot/firmware).
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/00000000-0000-0000-0000-000000000000";
    fsType = "ext4";
  };

  fileSystems."/boot/firmware" = {
    device = "/dev/disk/by-label/FIRMWARE";
    fsType = "vfat";
    options = [ "nofail" "noauto" ];
  };

  swapDevices = [ ];

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";
}
