{
  description = "NixOS for KSU-MS's car computers (Pi 5, Jetson Orin NX, Jetson Xavier NX) running ksu_daq";

  # Cache to reduce build times dont worry about it
  # mathbrook: the Jetson kernels, L4T and our packages, pushed by cache-push.sh
  nixConfig = {
    extra-substituters = [
      "https://mathbrook.cachix.org"
      "https://nixos-raspberrypi.cachix.org"
    ];
    extra-trusted-public-keys = [
      "mathbrook.cachix.org-1:GH6dm1WHKRf7aFFUKHMTyXHPSiLO0QXR1kNKPKTGySI="
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
    ];
  };

  # All the outside things to fetch from the internet
  inputs = {
    # Pi 5 board support (tstat/raspberry-pi-nix is archived). Its nixpkgs is the one
    # its binary cache is built for, so everything but the Jetsons uses it.
    nixos-raspberrypi.url = "github:nvmd/nixos-raspberrypi/3168358dfabaa7059d6cccd1f460f30f03af41f5";
    nixpkgs.follows = "nixos-raspberrypi/nixpkgs";

    # Jetson board support. It keeps its own nixpkgs, the one it is tested against.
    jetpack.url = "github:anduril/jetpack-nixos/61216b6fc78a0cbb0de2e45adb9c7131afe78d3c";

    # The source of truth for the DBC, the vehicles and the CAN bitrate.
    ksu-ms-dbc = {
      url = "github:KSU-MS/ksu-ms-dbc/vcu-traction-pi";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    data_acq = {
      url = "github:KSU-MS/ksu_daq/cpp-logger";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.can_pkg_flake.follows = "ksu-ms-dbc";
    };

    data_offload_app.url = "github:KSU-ms/data_offload_app";
  };

  outputs = { self, nixpkgs, nixos-raspberrypi, jetpack, ... }@inputs:
    let
      carComputer = [
        ./modules/car-computer.nix
        ({ lib, ... }: { nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux"; })
      ];

      jetsonSystem = host: jetpack.inputs.nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = carComputer ++ [
          jetpack.nixosModules.default
          ./jetson
          host
        ];
      };

      # Wired flashing of a Jetson: the root drive image, then QSPI. Run as root,
      # in recovery mode.
      jetsonFlash = { system, board, recoveryUsbIds, drive }:
        let
          # Same system, with a flashing initrd that also exports the root drive.
          full = system.extendModules { modules = [ ./jetson/flash-initrd.nix ]; };
        in
        jetpack.inputs.nixpkgs.legacyPackages.x86_64-linux.callPackage ./jetson/flash-all.nix {
          inherit board recoveryUsbIds drive;
          inherit (full.config.system.build) flashScript;
          inherit (system.config.system.build) image;
        };
    in
    rec {
      nixosConfigurations = {
        # shoutout to https://github.com/nvmd/nixos-raspberrypi absolute goat
        pi5 = nixos-raspberrypi.lib.nixosSystem {
          specialArgs = { inherit inputs nixos-raspberrypi; };
          modules = carComputer ++ [ ./hosts/pi5 ];
        };
        orin-nx = jetsonSystem ./hosts/orin-nx;
        xavier-nx = jetsonSystem ./hosts/xavier-nx;
        # QEMU on the laptop, beside kms-vcu's SIL; `nix run .#virtual`
        virtual = nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = carComputer ++ [ ./hosts/virtual ];
        };
      };

      # Import on the machine that flashes the Jetsons.
      nixosModules.jetson-host = ./jetson/host.nix;

      packages.x86_64-linux = {
        # Root drive and QSPI over one cable; erases the drive.
        flash-orin-nx = jetsonFlash {
          system = nixosConfigurations.orin-nx;
          board = "orin-nx";
          # Orin NX 16GB, 8GB
          recoveryUsbIds = [ "0955:7323" "0955:7423" ];
          drive = "NVMe drive";
        };
        flash-xavier-nx = jetsonFlash {
          system = nixosConfigurations.xavier-nx;
          board = "xavier-nx";
          recoveryUsbIds = [ "0955:7e19" ];
          drive = "NVMe drive";
        };
        # QSPI firmware only; leaves the root drive alone.
        flash-qspi-orin-nx = nixosConfigurations.orin-nx.config.system.build.flashScript;
        flash-qspi-xavier-nx = nixosConfigurations.xavier-nx.config.system.build.flashScript;

        virtual = nixosConfigurations.virtual.config.system.build.runVirtual;
      };

      packages.aarch64-linux = {
        pi5-sd = nixosConfigurations.pi5.config.system.build.sdImage;
      } // nixpkgs.lib.mapAttrs (_: c: c.config.system.build.toplevel)
        (removeAttrs nixosConfigurations [ "virtual" ]);
    };
}
