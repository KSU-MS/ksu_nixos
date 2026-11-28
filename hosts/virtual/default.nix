# The car computer as a QEMU VM on the laptop, for when the car isn't around: the same
# system as the boards, with an emulated PCI CAN card (can0) bridged to a SocketCAN
# interface on the laptop, by default kms-vcu's SIL DAQ bus (vcan_daq).
#
#   nix run .#virtual                    # or: nix run .#virtual -- --can vcan0
#
# Foxglove (both loggers), the offload app and SSH are forwarded to localhost; the
# recordings land in a directory on the laptop.
{ config, lib, pkgs, modulesPath, ... }:

let
  hostname = config.networking.hostName;
  forward = port: { from = "host"; host = { address = "127.0.0.1"; inherit port; }; guest.port = port; };
in
{
  imports = [ "${modulesPath}/virtualisation/qemu-vm.nix" ];

  nixpkgs.hostPlatform = "x86_64-linux";
  networking.hostName = "ksu-virtual";

  virtualisation = {
    memorySize = 2048;
    cores = 2;
    # The console is the terminal it runs in; Ctrl-a x quits
    graphics = false;
    forwardPorts = [
      (forward 8765) # Foxglove: the Python logger, or the C++ one alone
      (forward 8766) # Foxglove: the C++ logger beside the Python one
      (forward 3000) # offload app
      { from = "host"; host = { address = "127.0.0.1"; port = 2222; }; guest.port = 22; }
    ];
    sharedDirectories.recordings = {
      source = ''"$KSU_RECORDINGS"'';
      target = "/srv/recordings";
      # Written as the user running QEMU; the guest's nixos is uid 1000 like most laptops'
      securityModel = "none";
    };
  };

  # Under QEMU's user networking: DHCP only, no car network address or gateway
  systemd.network.networks."10-ethernet" = {
    address = lib.mkForce [ ];
    gateway = lib.mkForce [ ];
  };

  # recordings/ and, with both loggers, recordings-cpp/ on the laptop
  ksu.carComputer.recordingsDir = "/srv/recordings/recordings";

  services.getty.autologinUser = "nixos";

  system.build.runVirtual = pkgs.writeShellApplication {
    name = "ksu-virtual";
    runtimeInputs = [ pkgs.iproute2 ];
    text = ''
      usage() {
        cat >&2 <<EOF
      Usage: $0 [--can IF] [QEMU options...]

        --can IF  laptop SocketCAN interface to bridge to the VM's can0
                  (default: vcan_daq, kms-vcu's SIL DAQ bus)

      State goes in \$KSU_VIRTUAL_DIR (default: ~/.local/state/ksu-virtual): the disk
      image, and recordings/ unless \$KSU_RECORDINGS says otherwise.
    EOF
        exit 1
      }

      can=vcan_daq
      while (( $# )); do
        case "$1" in
          --can) [[ $# -ge 2 ]] || usage; can=$2; shift 2 ;;
          -h|--help) usage ;;
          *) break ;;
        esac
      done

      if ! ip link show "$can" &>/dev/null; then
        echo "No CAN interface $can. For kms-vcu's buses: sudo tools/sil/setup_vcan.sh" >&2
        echo "in kms-vcu; for another: --can IF" >&2
        exit 1
      fi

      dir=''${KSU_VIRTUAL_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/ksu-virtual}
      export KSU_RECORDINGS=''${KSU_RECORDINGS:-$dir/recordings}
      export NIX_DISK_IMAGE=''${NIX_DISK_IMAGE:-$dir/${hostname}.qcow2}
      mkdir -p "$dir" "$KSU_RECORDINGS"

      cat >&2 <<EOF
      ${hostname}: can0 is $can. Ctrl-a x quits.
        Foxglove    ws://localhost:8765 (Python logger), ws://localhost:8766 (C++ logger)
        offload     http://localhost:3000
        SSH         ssh -p 2222 nixos@localhost (password nixos)
        recordings  $KSU_RECORDINGS
    EOF

      # A desktop's audio libraries (built against another glibc) break QEMU's
      unset LD_LIBRARY_PATH
      exec ${config.system.build.vm}/bin/run-${hostname}-vm \
        -object can-bus,id=canbus0 \
        -object "can-host-socketcan,id=canhost0,if=$can,canbus=canbus0" \
        -device kvaser_pci,canbus=canbus0 \
        "$@"
    '';
  };

  system.stateVersion = "26.05";
}
