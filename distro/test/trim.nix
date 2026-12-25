# The weekly fstrim on two encrypted disks, one whose host sets nothing and one whose host turned
# trimming off. It needs no network, so `nix flake check` runs it.
{
  name = "nuxos-trim";
  nodes.machine = { lib, ... }: {
    imports = [ ../modules/nuxos/trim.nix ];
    virtualisation.emptyDiskImages = lib.genList (_: { size = 1024; driveConfig.driveExtraOpts.discard = "unmap"; }) 2;
    virtualisation.fileSystems = lib.genAttrs [ "/default" "/off" ] (path: { device = "/dev/mapper${path}"; fsType = "ext4"; });
    # Encrypted anew at each start with a random key, which spares the test the installer's work.
    # LUKS would only add where the key comes from: the kernel's side, which trims, is the same.
    boot.initrd.luks.devices = lib.mkVMOverride (lib.mapAttrs (_: disk: disk // {
      keyFile = "/dev/urandom";
      crypttabExtraOpts = [ "plain" "cipher=aes-xts-plain64" "size=512" "tmp=ext4" ];
    }) {
      default.device = "/dev/vdb";
      off = { device = "/dev/vdc"; allowDiscards = false; };
    });
  };
  testScript = ''
    machine.wait_for_unit("multi-user.target")


    def size(disk):
        """MiB that the disk's image takes on the host."""
        return (machine.state_dir / f"empty{disk}.qcow2").stat().st_blocks // 2048


    for path in "/default", "/off":
        machine.succeed(f"dd if=/dev/urandom of={path}/file bs=1M count=500 conv=fsync", f"rm {path}/file")
    machine.succeed("sync")
    before = size(0), size(1)
    machine.succeed("systemctl start fstrim.service")
    after = size(0), size(1)
    print(machine.succeed("lsblk -D; journalctl -u fstrim -o cat"), before, after)
    assert before[0] - after[0] > 400, "fstrim didn't free the deleted file's space"
    assert before[1] - after[1] < 100, "fstrim reached the disk whose host turned it off"
  '';
}
