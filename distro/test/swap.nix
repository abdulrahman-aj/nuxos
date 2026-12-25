# Hibernating turns compressed swap (zram) off, and resuming turns it on again. This runs the service
# that does both, without hibernating: nothing needs it then, so it stops as soon as it started.
{ lib, ... }: {
  name = "nuxos-swap";
  nodes.machine = {
    imports = [ ../modules/nuxos/swap.nix ];
    swapDevices = lib.mkVMOverride [ { device = "/swapfile"; size = 1024; } ];
    virtualisation.diskSize = 3072;
  };
  testScript = ''
    def zram_returns():
        machine.succeed("systemctl reset-failed; systemctl start nuxos-hibernate-swap.service")
        machine.wait_until_succeeds("systemctl show -P ActiveState nuxos-hibernate-swap.service | grep -E 'inactive|failed'")
        machine.succeed("udevadm settle")
        return "/dev/zram0" in machine.succeed("cat /proc/swaps")

    def udev_rules(rules):
        machine.succeed(f"mkdir -p /run/udev/rules.d; echo '{rules}' >/run/udev/rules.d/99-test.rules",
                        "udevadm control --reload; udevadm trigger --settle /dev/zram0")

    machine.wait_for_unit("multi-user.target")
    machine.wait_until_succeeds("grep /swapfile /proc/swaps && grep /dev/zram0 /proc/swaps")
    # udev holds a device open while it handles an event. This makes it slow, as on a busy computer.
    slow = 'KERNEL=="zram*", PROGRAM="/run/current-system/sw/bin/sleep 0.5"'

    with subtest("zram comes back although udev is slow"):
        udev_rules(slow)
        for _ in range(5):
            assert zram_returns(), "zram is gone"

    with subtest("Control: with systemd's own rule for zram it doesn't"):
        udev_rules(slow + ', OPTIONS+="watch"')
        # Several tries, because sometimes the reset is done before udev opens the device.
        assert not all(zram_returns() for _ in range(20)), "this test can't tell whether the fix works"
  '';
}
