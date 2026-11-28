# Everything a car computer does, whatever the board: users, the car network, CAN,
# the logger and the offload app. The hosts in ../hosts only add board support.
{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.ksu.carComputer;

  # ksu-ms-dbc is the source of truth for the vehicles and the bus bitrate.
  vehiclesJson = builtins.fromJSON
    (builtins.readFile "${inputs.ksu-ms-dbc}/gen_tool/vehicles.json");
  vehicleNames = builtins.attrNames vehiclesJson.vehicles;
  defaultVehicle = lib.findFirst
    (name: vehiclesJson.vehicles.${name}.default or false)
    (builtins.head vehicleNames)
    vehicleNames;
  vehicle = vehiclesJson.vehicles.${cfg.vehicle};
  networks = vehiclesJson.networks // (vehicle.networks or { });
  buses = vehiclesJson.buses // (vehicle.buses or { });
in
{
  imports = [
    inputs.data_acq.nixosModules.default
    ./data_offload_app.nix
    ./vectornav.nix
  ];

  options.ksu.carComputer = {
    vehicle = lib.mkOption {
      type = lib.types.enum vehicleNames;
      default = defaultVehicle;
      description = "Car configuration from ksu-ms-dbc's vehicles.json; picks the DBC and the CAN bitrate.";
    };

    canBitrate = lib.mkOption {
      type = lib.types.int;
      default = buses.${networks.daq}.bitrate;
      defaultText = lib.literalMD "the bitrate of the bus carrying the `daq` network in vehicles.json";
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.8/24";
      description = "Static address on the car network. DHCP runs as well, for bench use on another LAN.";
    };

    gateway = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.1";
    };

    recordingsDir = lib.mkOption {
      type = lib.types.str;
      default = "/home/nixos/recordings";
    };

    logger = lib.mkOption {
      type = lib.types.enum [ "python" "cpp" "both" ];
      default = "both";
      description = ''
        Which logger runs. "both" while the C++ one proves itself on the car: the Python
        logger as before, the C++ one on Foxglove port 8766 recording to
        <recordingsDir>-cpp. "cpp" gives it port 8765 and recordingsDir.
      '';
    };

    control.enable = lib.mkEnableOption ''
      ksu_daq_control on the DAQ bus: a torque ceiling for the VCU's supervisor, which only
      ever commands less than the driver asks for (a fixed 240 Nm for now, the VCU's maximum,
      so nothing is taken away)
    '';
  };

  config = {
    boot.zfs.forceImportRoot = false;

    # NTP time sync flag (network time protocol)
    services.timesyncd.enable = false;

    # Disable needing a signature on bins
    nix.settings.require-sigs = false;
    nix.settings.experimental-features = [ "nix-command" "flakes" ];
    # deploy.sh copies store paths as nixos and activates them with sudo.
    nix.settings.trusted-users = [ "nixos" ];
    security.sudo.wheelNeedsPassword = false;

    # User setup
    users.users.root.initialPassword = "root";
    users.users.nixos = {
      isNormalUser = true;
      group = "nixos";
      password = "nixos";
      extraGroups = [ "wheel" "dialout" ];
      openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN7Z5ILsaG1EqdaLHeELPagVTCqCNNUNHLHapRF+Hh/4"
      ];
    };
    users.groups.nixos = { };

    services.openssh.enable = true;
    # <hostname>.local
    services.avahi = {
      enable = true;
      nssmdns4 = true;
      publish = {
        enable = true;
        addresses = true;
      };
    };

    # Git setup
    programs.git = {
      enable = true;
      config = {
        user.name = "";
        user.email = "";
      };
    };

    # Utils and other apps you want
    environment.systemPackages = with pkgs; [
      can-utils
      iperf3
      usbutils
      htop
      vim
    ];

    # Network settings. networkd matches by link type, so no host needs its
    # interface names, and it brings CAN up whenever an adapter appears.
    networking.firewall.enable = false;
    networking.useDHCP = false;
    networking.useNetworkd = true;
    systemd.network = {
      enable = true;
      # Booting must not wait for a network the car may not have.
      wait-online.enable = false;
      networks."10-ethernet" = {
        matchConfig.Type = "ether";
        address = [ cfg.address ];
        gateway = [ cfg.gateway ];
        networkConfig.DHCP = "ipv4";
        linkConfig.RequiredForOnline = "no";
      };
      networks."20-can" = {
        matchConfig.Type = "can";
        canConfig = {
          BitRate = cfg.canBitrate;
          # Come back from bus-off on its own.
          RestartSec = "100ms";
        };
        linkConfig.RequiredForOnline = "no";
      };
    };

    # Serial udev rule for xbee
    services.udev.extraRules = ''
      KERNEL=="ttyUSB*", SUBSYSTEM=="tty", ATTRS{idVendor}=="0403", ATTRS{idProduct}=="6015", SYMLINK+="xboi"
      # Identify
      # Find the ATTRS with this command
      # udevadm info --attribute-walk --name=/dev/*
      # Set perms
      # Symlink it for a consistant name
    '';

    services.data_writer = {
      enable = cfg.logger != "cpp";
      user = "nixos";
      recordingsDir = cfg.recordingsDir;
      dbc = if cfg.vehicle == defaultVehicle
        then "${pkgs.can_pkg}/car.dbc"
        else "${pkgs.can_pkg}/vehicles/car_${cfg.vehicle}.dbc";
    };

    services.ksu_daq = {
      enable = cfg.logger != "python";
      inherit (cfg) vehicle;
      user = "nixos";
      recordingsDir = if cfg.logger == "both" then "${cfg.recordingsDir}-cpp" else cfg.recordingsDir;
      port = if cfg.logger == "both" then 8766 else 8765;
      # On the breakout the VectorNav's time arrives on CAN; over USB or UART it will come
      # through the logger's own VectorNav reader, which doesn't exist yet
      clockFromVectornav.enable = config.ksu.vectornav.connection == "breakout";
    };

    # can0 is the DAQ bus, at its bitrate (canBitrate)
    services.ksu_daq_control = {
      enable = cfg.control.enable;
      inherit (cfg) vehicle;
      user = "nixos";
    };

    services.data_offload_app = {
      enable = true;
      recordingsDir = cfg.recordingsDir;
    };

    warnings = lib.optional (cfg.vehicle != defaultVehicle && cfg.logger != "cpp") ''
      ksu.carComputer.vehicle = "${cfg.vehicle}": the Python logger's protobuf schema is still
      generated from car.dbc (${defaultVehicle}), so frames only ${cfg.vehicle} has are
      decoded but not logged (the C++ logger is built per vehicle).
    '';
  };
}
