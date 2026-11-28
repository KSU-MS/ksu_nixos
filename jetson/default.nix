# What every Jetson car computer shares: jetpack-nixos, UEFI boot with systemd-boot,
# and a root drive written by the one-cable flash (flash-all.nix).
{ config, lib, pkgs, ... }:
{
  # flash-initrd.nix is added by the flake for the full flash only.
  imports = [
    ./image.nix
    ./kernel.nix
  ];

  options.ksu.jetson.flashDisk = lib.mkOption {
    type = lib.types.str;
    example = "nvme0n1";
    description = "Kernel name of the root drive, which the flashing initrd exports over USB.";
  };

  config = {
    hardware.nvidia-jetpack.enable = true;
    hardware.graphics.enable = true;
    nixpkgs.config.allowUnfree = true;

    boot.loader.systemd-boot = {
      enable = true;
      configurationLimit = 10;
      # The flashed image's own entry, superseded by the first deployed generation.
      extraInstallCommands = "${pkgs.coreutils}/bin/rm -f /boot/loader/entries/nixos-image.conf";
    };
    boot.loader.efi.canTouchEfiVariables = true;

    # Labels set in image.nix.
    fileSystems."/" = {
      device = "/dev/disk/by-partlabel/nixos";
      fsType = "ext4";
    };
    fileSystems."/boot" = {
      device = "/dev/disk/by-partlabel/ESP";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };

    # Read logs of failed boots.
    services.journald.extraConfig = ''
      Storage=persistent
      SystemMaxUse=512M
    '';
  };
}
