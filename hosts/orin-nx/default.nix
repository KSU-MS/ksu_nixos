# Jetson Orin NX 16GB (P3767-0000) on the devkit carrier (P3768), root on the NVMe.
{ lib, ... }:
{
  hardware.nvidia-jetpack = {
    som = "orin-nx";
    carrierBoard = "devkit";
  };
  ksu.jetson.flashDisk = "nvme0n1";

  # The JetPack 6 kernel leaves out the USB CAN adapters (the Xavier's has them).
  boot.kernelPatches = [{
    name = "usb-can-adapters";
    patch = null;
    structuredExtraConfig = with lib.kernel; {
      CAN_KVASER_USB = module;
      CAN_GS_USB = module;
    };
  }];

  networking.hostName = "ksu-orin-nx";

  system.stateVersion = "26.05";
}
