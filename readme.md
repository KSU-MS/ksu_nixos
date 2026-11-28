NixOS for the car computers. Every board runs the same thing (`modules/car-computer.nix`):
the ksu_daq logger, the offload app, CAN, the car network and the users. The hosts only
add board support.

| Host | Board | Board support | Root drive |
|---|---|---|---|
| `pi5` | Raspberry Pi 5 | [nixos-raspberrypi](https://github.com/nvmd/nixos-raspberrypi) | SD card |
| `orin-nx` | Jetson Orin NX 16GB, devkit carrier | [jetpack-nixos](https://github.com/anduril/jetpack-nixos), JetPack 6 | NVMe |
| `xavier-nx` | Jetson Xavier NX (eMMC), devkit carrier | jetpack-nixos, JetPack 5 | NVMe (the eMMC keeps NVIDIA's boot chain B) |
| `virtual` | QEMU on a laptop, see [Without the car](#without-the-car) | | disk image on the laptop |

What it sets up:

- **Vehicle:** `ksu.carComputer.vehicle` (default: ksu-ms-dbc's default vehicle) picks the
  DBC and the CAN bitrate from ksu-ms-dbc's `vehicles.json`, the source of truth. Don't
  set a bitrate here.
- **CAN:** any `can*` interface comes up at that bitrate when it appears (systemd-networkd),
  so a USB adapter can be plugged in after boot. The Kvaser USB driver is in every
  board's kernel.
- **Network:** `192.168.1.8/24` on Ethernet, plus DHCP for bench use on another LAN. Each
  board also answers to `<hostname>.local`.
- **Login:** `nixos` / `nixos`, or SSH key. `sudo` needs no password, for `deploy.sh`.
- **VectorNav:** `ksu.vectornav.connection` is `breakout` (default: its frames arrive on
  CAN), `usb` or `uart` (`/dev/vectornav`, see `modules/vectornav.nix`).
- **Loggers:** `ksu.carComputer.logger` is `both` for now: the Python logger records to
  `/home/nixos/recordings` with Foxglove on 8765 (the offload app is on port 3000), and
  the C++ one (ksu_daq `services.ksu_daq`) records to `/home/nixos/recordings-cpp` with
  Foxglove on 8766. `cpp` makes the C++ one the only logger, on 8765 and
  `/home/nixos/recordings`. The C++ one needs a current Foxglove app (`foxglove.sdk.v1`).
- **Controller:** `ksu.carComputer.control.enable` (off by default) runs ksu_daq's
  `ksu_daq_control` on `can0`: a torque ceiling for the VCU's supervisor, which only ever
  commands less than the driver asks for and takes over within 30 ms if it stops.
- **Clock:** with the VectorNav on the breakout, the C++ logger passes its time to chrony,
  which sets the clock at the first GPS fix (the logger starts a new file then). Check on
  the bench that `journalctl -u ksu_daq` doesn't say the time isn't a plausible date; if
  it does, set `services.ksu_daq.clockFromVectornav.epoch = "gps"`.

## Pre-reqs

- for non-nixOs systems that have the nix package manager installed:
    - enable nix flakes (Better tutorial in the ksu_daq repo)
    - install `qemu-user-static qemu-user-binfmt qemu-user curl git` package then in `/etc/nix/nix.conf` add:
        `extra-platforms = aarch64-linux arm-linux`
        `trusted-users = root <your-user-here>`
    and restart
        `nix-daemon.service`
- or use an aarch64 machine, or a remote aarch64 builder in `/etc/nix/machines`. With a
  remote builder, pass `--option extra-platforms i686-linux` so that all aarch64 work
  goes to it: on one NixOS laptop, emulated builds of the Jetson sources failed with
  exit code 255 and no log.

## Binary cache

The Jetson kernels, L4T, the Pi kernel and the offload app take hours to build. Pass
`--accept-flake-config` (or set `accept-flake-config = true`) to download them from
[mathbrook.cachix.org](https://app.cachix.org/cache/mathbrook) and the Pi cache instead.
That takes a nix user in `trusted-users`. A remote builder uses its own nix.conf, so add
the cache there too:

    extra-substituters = https://mathbrook.cachix.org https://nixos-raspberrypi.cachix.org
    extra-trusted-public-keys = mathbrook.cachix.org-1:GH6dm1WHKRf7aFFUKHMTyXHPSiLO0QXR1kNKPKTGySI= nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI=

With a write token (`nix run nixpkgs#cachix -- authtoken <token>`), `deploy.sh` pushes
what it builds, and `./cache-push.sh <store path>...` pushes anything else. Both skip
what cache.nixos.org already has and the raw Jetson disk images.

## First install

- **Pi 5:** write the SD image from `nix build .#packages.aarch64-linux.pi5-sd`. Pis set
  up with the old raspberry-pi-nix image need this once; they can't switch over.
- **Jetsons:** import `nixosModules.jetson-host` on the machine doing the flashing, put
  the module in recovery mode (FC REC to GND at power-on) and cable its USB-C port
  straight to that machine. `lsusb -d 0955:` should show `7323` (Orin NX 16GB) or `7e19`
  (Xavier NX). Then:

      nix build .#flash-orin-nx           # or .#flash-xavier-nx
      sudo ./result/bin/flash-orin-nx-nixos --erase-drive

  This overwrites QSPI (including UEFI variables) and the **whole root drive**. A
  flashing initrd exports the drive over USB, the script writes the image to it, then
  programs QSPI and reboots. If the drive write fails, QSPI is left alone.
  `.#flash-qspi-orin-nx` / `.#flash-qspi-xavier-nx` write the firmware only.

## Without the car

`virtual` is the same system as a QEMU VM on an x86_64 laptop, no root needed. Its `can0`
is an emulated Kvaser PCI card bridged to a SocketCAN interface on the laptop, by default
`vcan_daq`, the DAQ bus of kms-vcu's SIL VCU:

    sudo tools/sil/setup_vcan.sh                 # in kms-vcu, once per boot
    .pio/build/sil/program --healthy-ts          # in kms-vcu
    nix run .#virtual                            # here; -- --can IF for another bus

Foxglove (8765, 8766), the offload app (3000) and SSH (`ssh -p 2222 nixos@localhost`)
are forwarded to localhost; recordings land in `~/.local/state/ksu-virtual/recordings`
(the disk image is there too: delete it for a fresh start). Ctrl-a x quits. The emulated
card drops some frames when the SIL VCU bursts, so watch data with it, but test with
something else:

- the logger alone, natively: `nix run github:KSU-MS/ksu_daq/cpp-logger -- -c vcan_daq`
- automated checks: ksu_daq's `checks.x86_64-linux.vm-test`, all virtual CAN in one VM

## Updating

Over SSH, from this repo:

    ./deploy.sh <host> switch     # TARGET=nixos@192.168.1.8 on the car network

| Change | Command |
|---|---|
| Packages, services, users, files | `switch` |
| Unsure, or network, SSH or firewall | `test`, check it, then `switch` |
| Kernel, initrd, kernel parameters | `boot`, then reboot |
| Bad update, still reachable | `rollback` |

`test` and `switch` revert by themselves after 3 minutes unless a new SSH login works.
`./deploy.sh <host> status` shows generations, failed units and whether a reboot is
needed. A board that doesn't boot can pick an older generation in its boot menu.

## Updating the DBC or ksu_daq

    nix flake update ksu-ms-dbc data_acq
