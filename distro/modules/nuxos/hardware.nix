# Hardware support any NuxOS machine gets. Tried on one AMD desktop (graphics, USB Wi-Fi,
# suspend). Untested on hardware: the driver-scoped Wi-Fi power saving setting, Bluetooth
# (pairing, audio), rtkit and UPower.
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
  # For Dux's lock screen, which has a PAM file of its own. By default NixOS would also accept a
  # fingerprint for sudo and at login, where the keyring then stays locked without the password.
  services.fprintd = { enable = lib.mkDefault true; enablePam = lib.mkDefault false; };
  # iPhones and iPads over USB, in Dux Files.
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
}
