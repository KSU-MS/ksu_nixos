# Where the VectorNav is. Wired direct, it appears as /dev/vectornav (group dialout)
# for whatever reads it; on the breakout its frames arrive over CAN (vectornav_* in
# the DBC) and there is nothing to set up here.
{ config, lib, ... }:

let
  cfg = config.ksu.vectornav;
in
{
  options.ksu.vectornav = {
    connection = lib.mkOption {
      type = lib.types.enum [ "breakout" "usb" "uart" ];
      default = "breakout";
      description = ''
        - breakout: through the breakout MCU, on CAN (the car's current setup)
        - usb: its USB cable, a USB serial adapter
        - uart: a UART on the board's header; set `uart.device`
      '';
    };

    baudRate = lib.mkOption {
      type = lib.types.int;
      default = 115200;
      description = "The sensor's serial baud rate (115200 from the factory), for the reader to use.";
    };

    usb = {
      # Check against `lsusb` with the sensor plugged in.
      vendorId = lib.mkOption {
        type = lib.types.str;
        default = "0403";
      };
      productId = lib.mkOption {
        type = lib.types.str;
        default = "6001";
        description = "USB product ID. The default is an FTDI FT232, as in VectorNav's USB cables.";
      };
      serial = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "The adapter's serial number, to tell it apart from other adapters with the same IDs.";
      };
    };

    uart.device = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "ttyTHS1";
      description = "Kernel name of the UART the sensor is wired to (differs per board).";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.connection == "usb") {
      services.udev.extraRules = ''
        SUBSYSTEM=="tty", ATTRS{idVendor}=="${cfg.usb.vendorId}", ATTRS{idProduct}=="${cfg.usb.productId}"${
          lib.optionalString (cfg.usb.serial != null) '', ATTRS{serial}=="${cfg.usb.serial}"''
        }, SYMLINK+="vectornav", GROUP="dialout", MODE="0660"
      '';
    })

    (lib.mkIf (cfg.connection == "uart") {
      assertions = [{
        assertion = cfg.uart.device != null;
        message = "ksu.vectornav.connection = \"uart\" needs ksu.vectornav.uart.device.";
      }];
      services.udev.extraRules = ''
        SUBSYSTEM=="tty", KERNEL=="${toString cfg.uart.device}", SYMLINK+="vectornav", GROUP="dialout", MODE="0660"
      '';
      # Keep a login prompt off the sensor's port.
      systemd.services."serial-getty@${toString cfg.uart.device}".enable = false;
    })
  ];
}
