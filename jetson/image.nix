# Raw disk image (NVMe or eMMC): an ESP and an ext4 root that grows to fill the drive on
# first boot. Written by flash-all.nix, or with dd to a drive in another machine.
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  inherit (config.system.build) toplevel;
  efiArch = pkgs.stdenv.hostPlatform.efiArch;
  closure = pkgs.closureInfo { rootPaths = [ toplevel ]; };

  # The first generation's entry; nixos-rebuild manages the ESP after that.
  bootEntry = pkgs.writeText "nixos-image.conf" ''
    title NixOS (flashed image)
    version 0
    linux /EFI/nixos/image-kernel.efi
    initrd /EFI/nixos/image-initrd.efi
    options init=${toplevel}/init ${toString config.boot.kernelParams}
  '';
in
{
  imports = [ "${modulesPath}/image/repart.nix" ];

  image.repart = {
    name = config.networking.hostName;
    partitions = {
      "10-esp" = {
        contents = {
          "/EFI/BOOT/BOOT${lib.toUpper efiArch}.EFI".source =
            "${config.systemd.package}/lib/systemd/boot/efi/systemd-boot${efiArch}.efi";
          "/EFI/systemd/systemd-boot${efiArch}.efi".source =
            "${config.systemd.package}/lib/systemd/boot/efi/systemd-boot${efiArch}.efi";
          "/EFI/nixos/image-kernel.efi".source =
            "${config.system.build.kernel}/${config.system.boot.loader.kernelFile}";
          "/EFI/nixos/image-initrd.efi".source =
            "${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile}";
          "/loader/entries/nixos-image.conf".source = bootEntry;
        };
        repartConfig = {
          Type = "esp";
          Format = "vfat";
          Label = "ESP";
          SizeMinBytes = "512M";
          SizeMaxBytes = "512M";
        };
      };
      "20-root" = {
        storePaths = [ toplevel ];
        contents."/nix-path-registration".source = "${closure}/registration";
        repartConfig = {
          Type = "root-arm64";
          Format = "ext4";
          Label = "nixos";
          Minimize = "guess";
        };
      };
    };
  };

  boot.initrd.systemd.enable = true;
  boot.initrd.systemd.repart.enable = true;
  boot.initrd.supportedFilesystems.ext4 = true;
  systemd.repart.partitions."10-esp".Type = "esp";
  systemd.repart.partitions."20-root".Type = "root-arm64";
  fileSystems."/".autoResize = true;

  boot.postBootCommands = ''
    if [ -f /nix-path-registration ]; then
      ${config.nix.package}/bin/nix-store --load-db < /nix-path-registration
      touch /etc/NIXOS
      ${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system --set /run/current-system
      rm -f /nix-path-registration
    fi
  '';
}
