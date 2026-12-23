# Run as root in the live session, with the device ID of an NVIDIA card in CARD. As far as sysfs
# shows, the machine then has that card too.
set -e
at=/run/pci/0000:99:00.0
mkdir -p $at
cp -P /sys/bus/pci/devices/* /run/pci/
echo 0x10de >$at/vendor; echo "$CARD" >$at/device; echo 0x030000 >$at/class
mount --bind /run/pci /sys/bus/pci/devices
