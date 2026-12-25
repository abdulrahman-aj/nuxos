#!/usr/bin/env bash
# hotspot.sh, as root: a second machine, here a network namespace, gets an address from this one and
# reaches the internet through it. NetworkManager shares a cable the way it shares a Wi-Fi hotspot,
# and the VM has no Wi-Fi.
set -e
case ${1-} in # the DHCP client runs this script for each event, with the lease in variables
'') ;;
bound)
    ip addr add "$ip/$mask" dev "$interface"
    ip route add default via "$router"
    echo "nameserver $dns" >/etc/resolv.conf # the namespace's own
    exit
    ;;
*) exit ;;
esac
trap 'set +e; nmcli connection delete shared; ip netns del guest; rm -r /etc/netns/guest' EXIT
ip netns add guest
mkdir -p /etc/netns/guest
touch /etc/netns/guest/resolv.conf
ip link add shared0 type veth peer name eth0 netns guest
ip -n guest link set eth0 up
nmcli device set shared0 managed yes
nmcli connection add type ethernet ifname shared0 con-name shared autoconnect no ipv4.method shared
# On a busy machine, NetworkManager takes a while to see the new device.
timeout 60 bash -c 'until nmcli connection up shared; do sleep 1; done'
ip netns exec guest /etc/nuxos-test/udhcpc -i eth0 -nqf -t 10 -s "$0" 2>&1
# Without NixOS's name service daemon, which would ask for the guest from outside its namespace.
ip netns exec guest bash -c 'mount -t tmpfs none /run/nscd; curl -sSfI -m 30 https://cache.nixos.org'
