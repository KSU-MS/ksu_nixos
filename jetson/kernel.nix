# NVIDIA's kernel configs start from the generic arm64 one, and NixOS's common config
# adds more (debug info among it). Leave out what a car computer can't use, mostly to
# cut kernel build time; forced, as the common config sets some of these. Keep
# media/V4L2 (cameras), DRM and anything NVIDIA's own modules need.
{ lib, ... }:
{
  boot.kernelPatches = [{
    name = "car-computer-trims";
    patch = null;
    structuredExtraConfig = with lib.kernel; lib.mapAttrs (_: lib.mkForce) {
      # The biggest share of build time and size; only for debugging crashes with symbols
      DEBUG_INFO = no;
      DEBUG_INFO_BTF = no;
      # Virtualization. KVM stays: it is what selects MMU_NOTIFIER (not settable on
      # its own), which NVIDIA's nvidia-p2p driver needs.
      XEN = no;
      # Desktop NVIDIA GPUs, not the Jetson's
      DRM_NOUVEAU = no;
      # Server networking and filesystems
      INFINIBAND = no;
      BTRFS_FS = no;
      NFS_FS = no;
      NFSD = no;
    };
  }];
}
