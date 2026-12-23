# Has udev find the halves of the Intel RAID again, and start it if it would on a machine with
# Intel's firmware. Without that firmware mdadm leaves them alone, unless its environment has this.
set -ex
disks=$(lsblk -dnpo NAME | grep nvme)
mkdir -p /run/udev/rules.d
echo 'ENV{IMSM_NO_PLATFORM}="1"' >/run/udev/rules.d/00-intel-raid.rules
udevadm control --reload
udevadm trigger --action=add --subsystem-match=block
udevadm settle
sleep 3
for d in $disks; do
  [ "$(udevadm info -q property $d | grep -cxE 'IMSM_NO_PLATFORM=1|ID_FS_TYPE=isw_raid_member')" = 2 ]
done
