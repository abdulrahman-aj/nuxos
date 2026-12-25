# Lets the weekly fstrim through the disk encryption, which blocks it by default. An SSD that is
# never told what was deleted gets slower and wears out sooner. The price: whoever holds the disk
# can see which parts are empty, so how full it is, but not what's on it. To turn it off, set
# boot.initrd.luks.devices."NAME".allowDiscards = false with the name in hardware-configuration.nix.
# A device formatted with `cryptsetup --integrity`, which the installer never makes, needs that line:
# it can't be trimmed, and doesn't unlock when asked to allow it.
{ lib, ... }:
{
  # Inside the option's type, so that it reaches a device of any name.
  options.boot.initrd.luks.devices = lib.mkOption {
    type = with lib.types; attrsOf (submodule { config.allowDiscards = lib.mkDefault true; });
  };
}
