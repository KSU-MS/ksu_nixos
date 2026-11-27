# Extends the jetpack-nixos flashing initrd to export the Jetson's root drive
# (ksu.jetson.flashDisk) to the host over USB, as the OE4T flash initrd does.
# QSPI is programmed once the host ejects it.
{ config, ... }:
let
  disk = config.ksu.jetson.flashDisk;
in
{
  hardware.nvidia-jetpack.flashScriptOverrides = {
    initrdFlashCompletionTimeoutSeconds = 3600;

    additionalInitrdFlashNixosModules =
      { lib, pkgs, ... }:
      {
        boot.initrd.kernelModules = [
          "nvme"
          "usb_f_mass_storage"
        ];

        boot.initrd.systemd.services = {
          # Replaces the serial-only gadget. The ACM function must stay first:
          # the host finds the serial port by interface number 00.
          jetson-usb-gadget = {
            path = [ pkgs.coreutils ];
            script = lib.mkForce ''
              for _ in $(seq 60); do
                [ -b /dev/${disk} ] && break
                sleep 1
              done
              if [ ! -b /dev/${disk} ]; then
                echo "No ${disk} drive found" >&2
                exit 1
              fi

              g=/sys/kernel/config/usb_gadget/g.1
              mkdir "$g"
              echo 0x1d6b > "$g/idVendor"
              echo 0x0104 > "$g/idProduct"
              echo 0xef > "$g/bDeviceClass"
              echo 0x02 > "$g/bDeviceSubClass"
              echo 0x01 > "$g/bDeviceProtocol"

              mkdir "$g/strings/0x409"
              echo NixOS > "$g/strings/0x409/manufacturer"
              echo serial > "$g/strings/0x409/product"
              echo 0 > "$g/strings/0x409/serialnumber"

              mkdir "$g/functions/acm.usb0" "$g/functions/mass_storage.usb0"
              lun="$g/functions/mass_storage.usb0/lun.0"
              echo 1 > "$lun/removable"
              printf '%-8s%-16s' NIXOSFLS ${disk} > "$lun/inquiry_string"
              echo /dev/${disk} > "$lun/file"

              mkdir -p "$g/configs/c.1/strings/0x409"
              echo c > "$g/configs/c.1/strings/0x409/configuration"
              ln -s "$g/functions/acm.usb0" "$g/configs/c.1/"
              ln -s "$g/functions/mass_storage.usb0" "$g/configs/c.1/"

              for udc in /sys/class/udc/*; do
                basename "$udc" > "$g/UDC"
                break
              done
            '';
          };

          jetson-wait-disk = {
            requiredBy = [ "jetson-flash.service" ];
            before = [ "jetson-flash.service" ];
            requires = [ "jetson-usb-gadget.service" ];
            after = [ "jetson-usb-gadget.service" ];
            serviceConfig = {
              Type = "oneshot";
              TimeoutStartSec = "infinity";
            };
            path = [ pkgs.coreutils ];
            script = ''
              # The backing file is cleared when the host ejects the disk.
              while [ -n "$(cat /sys/kernel/config/usb_gadget/g.1/functions/mass_storage.usb0/lun.0/file)" ]; do
                sleep 1
              done
            '';
          };
        };
      };
  };
}
