# Jetson Xavier NX with eMMC (P3668-0001) on the devkit carrier, root on an M.2 NVMe.
# JetPack 5, the last to support Xavier.
#
# The eMMC stays NVIDIA's: it holds boot chain B's firmware (chain A is in QSPI),
# which the flash writes with jetpack-nixos's default partition template.
{
  hardware.nvidia-jetpack = {
    som = "xavier-nx-emmc";
    carrierBoard = "devkit";
  };
  ksu.jetson.flashDisk = "nvme0n1";

  networking.hostName = "ksu-xavier-nx";

  system.stateVersion = "26.05";
}
