# Hardware support any NuxOS machine gets. Tried on one AMD desktop (graphics, USB Wi-Fi,
# suspend). Untested on hardware: the driver-scoped Wi-Fi power saving setting, Bluetooth
# (pairing, audio), rtkit, UPower, fingerprint readers, iPhones, and from desktop.nix the Wi-Fi
# hotspot and suspending on battery.
{ lib, pkgs, ... }:
{
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;
  hardware.enableRedistributableFirmware = true;
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;
  hardware.cpu.intel.updateMicrocode = lib.mkDefault true;
  # AMD needs only amdgpu, the firmware and Mesa (RADV). Intel GPUs also want the
  # VA-API driver for video decode.
  hardware.graphics.extraPackages = [ pkgs.intel-media-driver ];

  # Dux's Bluetooth menu talks to BlueZ; PipeWire's WirePlumber picks up Bluetooth audio.
  hardware.bluetooth.enable = lib.mkDefault true;
  # Realtime scheduling for PipeWire, the battery state Dux's bar reads, and the backend of
  # its power profile selector. Turn the last one off to use TLP or auto-cpufreq.
  security.rtkit.enable = lib.mkDefault true;
  services.upower.enable = lib.mkDefault true;
  services.power-profiles-daemon.enable = lib.mkDefault true;
  # For Dux's lock screen, which has a PAM file of its own. For sudo and login too, set
  # services.fprintd.enablePam = true. The keyring then stays locked after a login by finger.
  services.fprintd = { enable = lib.mkDefault true; enablePam = lib.mkDefault false; };
  # Pairs iPhones and iPads over USB. Without that, the kernel gets no internet from one that shares
  # its connection, and gvfs can't open its files. Dux Files doesn't show them, but `gio` can.
  services.usbmuxd.enable = lib.mkDefault true;

  # USB Wi-Fi and mobile adapters that first show up as a storage device holding their
  # Windows driver, such as the Realtek RTL8852CU (0bda:1a2b).
  hardware.usb-modeswitch.enable = lib.mkDefault true;
  # Power saving drops the RTL8852CU's association. Scoped to its driver, so other
  # Wi-Fi keeps NetworkManager's default (2 = disable).
  networking.networkmanager.settings."connection-rtw89-8852cu" = {
    match-device = "driver:rtw89_8852cu";
    "wifi.powersave" = 2;
  };

  # Lofree keyboards pose as Apple's, and hid_apple doesn't know them as clones, so F1-F12 would be
  # media keys. The option is for the whole driver: an Apple keyboard beside a Lofree gets F keys, too.
  # Only from the kernel's default, 3, so a host can set another value. hid-apple.c knows clones by
  # name: remove this once it lists the Flow84, too.
  services.udev.extraRules = ''
    ACTION=="add|bind", SUBSYSTEM=="hid", DRIVER=="apple", ENV{HID_NAME}=="*Lofree*", ATTR{[module/hid_apple]parameters/fnmode}=="3", ATTR{[module/hid_apple]parameters/fnmode}="2"
  '';
}
