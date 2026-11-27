# NixOS module for the machine that flashes the Jetsons (nixosModules.jetson-host).
{ pkgs, ... }:
{
  environment.systemPackages = [
    pkgs.dtc
    pkgs.picocom
    pkgs.usbutils
  ];

  users.groups.plugdev = { };

  services.udev.extraRules = ''
    # Orin NX/Nano (7323, 7423, 7523, 7623) and Xavier NX (7e19) modules in USB recovery mode (APX)
    SUBSYSTEM=="usb", ATTR{idVendor}=="0955", ATTR{idProduct}=="7[0-6]23|7e19", GROUP="plugdev", MODE="0660"
    # The drive exported by the flashing initrd: keep automounters away.
    SUBSYSTEM=="block", ENV{ID_VENDOR}=="NIXOSFLS", ENV{UDISKS_AUTO}="0"
  '';
}
