# Raspberry Pi 5, booting from the SD card (nixos-raspberrypi).
{ nixos-raspberrypi, ... }:
{
  imports = with nixos-raspberrypi.nixosModules; [
    raspberry-pi-5.base
    sd-image
  ];

  sdImage.compressImage = false;

  networking.hostName = "Philipp";

  system.stateVersion = "26.05";
}
