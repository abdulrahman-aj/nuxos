# Makes the first two NVMe disks the halves of an Intel firmware RAID that lost power while it was
# being synchronized. Run as root in a live session that is killed right after.
set -ex
systemd-detect-virt -q # it overwrites disks, so never outside a VM
pkill calamares || true
export IMSM_NO_PLATFORM=1 # this machine's firmware has no Intel RAID to ask
disks=$(lsblk -dnpo NAME | grep nvme)
modprobe -a md_mod raid1
# Slow enough to be interrupted.
echo 100 >/proc/sys/dev/raid/speed_limit_max
echo 10 >/proc/sys/dev/raid/speed_limit_min
# The halves differ, so that finishing the synchronization would change one.
dd if=/dev/urandom of="${disks##*$'\n'}" bs=1M count=200 oflag=direct status=none
mdadm --create /dev/md/imsm --run --metadata=imsm --raid-devices=2 $disks
mdadm --create /dev/md/volume --run --level=1 --size=1G --raid-devices=2 /dev/md/imsm
until grep resync /proc/mdstat; do sleep 0.5; done
printf 'label: gpt\nsize=300MiB, name=esp, type=uefi\nname=data\n' | sfdisk /dev/md/volume
sync /dev/md/volume
grep resync /proc/mdstat
