# NuxOS

NuxOS is an experiment in moving the Niri and Dux desktop from
[arch-niri-dux](https://github.com/abdulrahman-aj/arch-niri-dux) to NixOS. It would ship as a module flake, with an
installer, for the owner and a few friends.

Nothing is decided yet. The repository holds the design discussion and the prototypes that test it.

## Trying it in a window

On any Linux machine with Nix and KVM, `make try` builds this checkout and opens it in a virtual
machine, as a new user finds it. The terminal shows the password and the keys that give the window Super.

- **Your changes stay** in `~/.local/share/nuxos/try/disk.qcow2`. `make try-fresh` deletes that disk and starts over.
- **`make try ISO=path`** boots an installer ISO with an empty disk of its own, and boots that disk once something is installed on it. `make try-fresh ISO=path` empties it again.
- **Memory:** the machine gets 2 to 4 GiB, and doesn't start with less than 3 GiB free.
- **The clipboard** is shared, for text only. Suspend is off, because the screen would stay black.

## Apps

The apps NuxOS comes with, such as Firefox, are a list in `/etc/nixos/configuration.nix`. Open it
with `sudoedit /etc/nixos/configuration.nix`, delete or add a line, then run
`sudo nixos-rebuild switch`. Bazaar installs apps from Flathub without touching that list.

That file also holds this machine's values, such as its name and time zone. Your own system settings
go in `/etc/nixos/personal.nix`, which starts empty and which updates never touch.

## Terminal tools

- **For your account, without a rebuild:** `nix profile add nixpkgs#ripgrep`
- **Written down with the system:** add `ripgrep` to the same list as the apps, then rebuild.

Developers can start with `nix profile add nixpkgs#nodejs nixpkgs#gcc nixpkgs#gnumake`.
`npm install -g` and the installers of coding agents then work as on other distros.

## Updating

`nuxos update` updates the system and your Flatpak apps, from any directory. It asks for your
password once. If the new version can't be downloaded or built, your system stays as it was. If a
new version misbehaves, restart and pick the previous one in the boot menu.

Updates come from the branch `release`. Every Monday GitHub takes `main` with the newest packages
from nixos-unstable, and moves `release` to it only if every check passes
(`.github/workflows/weekly.yml`). If one fails, nothing changes, and Wednesday tries again.

## Hibernation

**Hibernate** in the power menu saves the session to disk and turns the machine off. Try it once
before you rely on it: some hardware doesn't come back. While it's hibernated, don't change its
disks from another system.

It needs the swap file that the installer sets up, the `swapDevices` line in
`/etc/nixos/configuration.nix`. If the disk was too small for one, the menu doesn't offer it.

## Your own dotfiles

NuxOS copies these starter files into your home at login if they don't exist. Delete the ones
your dotfiles replace before you link them, or Stow stops on a conflict:

- `~/.bash_profile`, also when your dotfiles use `~/.profile` or `~/.bash_login`: Bash reads only one of them
- `~/.config/niri/config.kdl`
- `~/.config/dms/config.d/00-nuxos-lock.json` (locking on suspend and after 10 idle minutes), also when your dotfiles set these in Dux's `settings.json` or in a `config.d` file that sorts before it: this file wins over both
- `~/.config/dms/config.d/00-nuxos-update.json` (Dux's updater runs `nuxos update`), with the same exception

## NVIDIA cards

The installer sets up the driver for the card it finds. Before you change the card, edit these
lines in `/etc/nixos/configuration.nix`, run `sudo nixos-rebuild boot` and shut down:

- **RTX and GTX 16xx:** `services.xserver.videoDrivers = [ "nvidia" ];`
- **GTX 9xx and 10xx:** the same line, and `hardware.nvidia.branch = "legacy_580";`
- **Any other card:** neither line

On a laptop with two GPUs, `nvidia-offload PROGRAM` runs a program on the NVIDIA one.
