# Turns the first NVMe disk into that of a Linux that lost power: a RAID that was still being
# synchronized, an LVM volume that its next start rolls back to a snapshot, and a Btrfs and an XFS
# root whose last write only their logs hold. Run as root in a live session that is killed right after.
set -ex
systemd-detect-virt -q # it overwrites disks, so never outside a VM
pkill calamares || true
disk=/dev/$(lsblk -dno NAME,SERIAL | sed -n 's/ *DISK0$//p')
sfdisk -q "$disk" <<END
label: gpt
size=512MiB, name=btrfs
size=512MiB, name=xfs
size=256MiB, name=raid-a, type=raid
size=256MiB, name=raid-b, type=raid
size=256MiB, name=lvm, type=lvm
END
udevadm settle

# Halves that differ, so synchronizing them writes.
dd if=/dev/urandom of="$disk"p4 bs=1M count=250 conv=fsync status=none
modprobe md_mod
echo 100 >/proc/sys/dev/raid/speed_limit_max # KiB/s, so it doesn't finish
echo 10 >/proc/sys/dev/raid/speed_limit_min
mdadm --create /dev/md7 --run --level=1 --raid-devices=2 --metadata=1.2 --bitmap=internal "$disk"p3 "$disk"p4
grep resync /proc/mdstat

modprobe dm-snapshot
export LVM_SYSTEM_DIR=$(mktemp -d) # the live system's configuration allows no volumes
pvcreate -q "$disk"p5
vgcreate -q othervg "$disk"p5
lvcreate -qy -L 100M -n root othervg
dd if=/dev/urandom of=/dev/othervg/root bs=1M count=100 oflag=direct status=none
lvcreate -qy -L 108M -s -n before othervg/root
dd if=/dev/urandom of=/dev/othervg/root bs=1M count=100 oflag=direct status=none
exec 9</dev/othervg/root # LVM only rolls back an open volume when it is activated again
lvconvert --merge othervg/before
lvs -a -o name,attr,copy_percent othervg

mkfs.btrfs -q "$disk"p1
mkfs.xfs -q "$disk"p2
for p in 1 2; do
  root=/mnt/$p
  mkdir -p $root
  mount "$disk"p$p $root
  mkdir -p $root/{etc,home,usr/lib}
  # What os-prober recognises a Linux by.
  ln -s usr/lib $root/lib
  echo >$root/usr/lib/ld-linux.so.2
  echo 'PRETTY_NAME="Other Linux"' >$root/etc/os-release
  echo "/dev/disk/by-partlabel/btrfs /home btrfs defaults 0 0" >$root/etc/fstab
  umount $root # os-prober doesn't read logs
  mount "$disk"p$p $root
  echo late >$root/home/late
  sync $root/home/late
done
[ "$(dd if="$disk"p1 iflag=direct bs=4096 skip=16 count=1 status=none | od -An -tu8 -j96 -N8 | tr -d ' ')" != 0 ] # Btrfs's log_root
