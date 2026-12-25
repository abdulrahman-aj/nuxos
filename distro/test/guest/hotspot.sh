#!/usr/bin/env bash
# hotspot.sh, as root: a second machine, here a network namespace, gets on the internet through this
# one. NetworkManager shares a cable the way it shares a Wi-Fi hotspot, and the VM has no Wi-Fi.
set -e
trap 'set +e; nmcli connection delete shared; ip netns del guest; rm -r /etc/netns/guest' EXIT
ip netns add guest
ip link add shared0 type veth peer name eth0 netns guest
ip -n guest addr add 10.42.0.2/24 dev eth0
ip -n guest link set eth0 up
ip -n guest route add default via 10.42.0.1
mkdir -p /etc/netns/guest
echo nameserver 10.42.0.1 >/etc/netns/guest/resolv.conf
nmcli device set shared0 managed yes
nmcli connection add type ethernet ifname shared0 con-name shared autoconnect no ipv4.method shared
nmcli connection up shared
# Without NixOS's name service daemon, which would ask for the guest from outside its namespace.
ip netns exec guest bash -c 'mount -t tmpfs none /run/nscd; curl -sSfI -m 30 https://cache.nixos.org'
