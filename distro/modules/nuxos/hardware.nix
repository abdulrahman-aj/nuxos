# Hardware support any NuxOS machine gets. The live-USB hardware run (RX 9060 XT, 4K at
# 180 Hz, USB Wi-Fi, suspend) passed on the same nixpkgs with the kernel, firmware,
# microcode, graphics and usb_modeswitch settings below, but with Wi-Fi power saving off
# for every adapter. Untested on hardware: the driver-scoped power saving setting,
# Bluetooth (pairing, audio), rtkit and UPower.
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

  # Realtek RTL8852CU USB Wi-Fi (rtw89_8852cu) first shows up as a 0bda:1a2b storage
  # device holding its Windows driver; switch it to Wi-Fi mode.
  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ACTION=="add", ATTR{idVendor}=="0bda", ATTR{idProduct}=="1a2b", \
      RUN+="${pkgs.usb-modeswitch}/bin/usb_modeswitch -K -v 0bda -p 1a2b"
  '';
  # Power saving drops that adapter's association. Scoped to its driver, so other
  # Wi-Fi keeps NetworkManager's default (2 = disable).
  networking.networkmanager.settings."connection-rtw89-8852cu" = {
    match-device = "driver:rtw89_8852cu";
    "wifi.powersave" = 2;
  };
}
