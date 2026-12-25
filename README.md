# NuxOS

NuxOS is a NixOS-based distribution with the Niri compositor and the Dux shell. It succeeds
[arch-niri-dux](https://github.com/abdulrahman-aj/arch-niri-dux). It isn't released yet. It's
tested in virtual machines, and so far it has run on only one real computer, with an AMD
graphics card. NVIDIA cards are untested.

- `distro/` is the system itself: the NixOS module, the template of a machine's `/etc/nixos`, and their tests.
- `installer/` is the graphical installer that boots from a USB stick ([its README](installer/README.md)).

## Trying it in a window

On an x86-64 Linux desktop with KVM and Nix with flakes enabled, `make try` builds this checkout and opens it in a virtual
machine, as a new user finds it. The terminal shows the password and the keys that give the window Super.

- **Your changes stay** in `~/.local/share/nuxos/try/disk.qcow2`. `make try-fresh` deletes that disk and starts over.
- **`make try ISO=path`** boots an installer ISO with an empty disk of its own, and boots that disk once something is installed on it. `make try-fresh ISO=path` empties it again.
- **Memory:** the machine gets 2 to 4 GiB, and doesn't start with less than 3 GiB free. An installer ISO needs 4, so 5 free.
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

Dux itself checks only for Flatpak updates, so it can say "Up to date" when NuxOS isn't.

The **Render control** switch in Dux's settings does nothing for now. NuxOS keeps that feature off, because with Niri 26.04 it fills the memory while the screen is locked. Niri's next release fixes that, and the switch then works.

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

NuxOS copies each of these starter files into your home once, at login. Delete the ones your
dotfiles replace before you link them, or Stow stops on a conflict. They stay deleted.

- `~/.bash_profile` (reads your `~/.bash_login` or `~/.profile`, and `~/.bashrc`)
- `~/.config/niri/config.kdl`
- `~/.config/niri/dms/binds.kdl` (the keyboard shortcuts, which updates don't change afterwards)
- `~/.config/dms/config.d/00-nuxos-lock.json` (locking on suspend and after 10 idle minutes)
- `~/.config/dms/config.d/00-nuxos-update.json` (Dux's updater runs `nuxos update`)

It never replaces a file of yours unless it's empty, and copies nothing into a folder that is a link. If you bring your own `config.kdl`, it leaves out its shortcuts. If Dux's `~/.config/dms/settings.json` is there before your first login, it leaves out the two Dux files, so set up locking yourself. If you bring it later, files that updates add to `config.d` still come, and win over it.

To get a file back: `install -m644 /etc/nuxos/skel/FILE ~/FILE`, with a path from the list such as `.config/niri/dms/binds.kdl` as `FILE`. A plain `cp` makes it read-only.

## NVIDIA cards

The installer sets up the driver for the card it finds. Before you change the card, edit these
lines in `/etc/nixos/configuration.nix`, run `sudo nixos-rebuild boot` and shut down:

- **Turing and newer (RTX, GTX 16xx):** `services.xserver.videoDrivers = [ "nvidia" ];`
- **Maxwell, Pascal and Volta (GTX 750, 9xx and 10xx):** the same line, and these two:
  - `hardware.nvidia.branch = "legacy_580";`. With each new kernel, your machine compiles this driver for a few minutes.
  - `boot.kernelPackages = pkgs.linuxPackages;`, NixOS's long-term kernel. This old driver often doesn't build on the newest one.
- **Older NVIDIA cards, and other brands:** neither line

On a laptop where the installer set up two GPUs, `nvidia-offload PROGRAM` runs a program on the NVIDIA one.

## Developing

These need an x86-64 Linux with KVM, a graphics card (`/dev/dri/renderD128`) and Nix with flakes enabled.

- **`nix flake check ./distro`** runs the quick checks.
- **`make suites SUITE=desktop`** runs one VM suite, and `make suites` all of them. They need the internet. Logs and screenshots go to `out/`.
- **`make dev-vm ARGS=start`** keeps a machine running to try one change after another. `distro/bench/dev-vm.sh` explains the rest.
- **The installer** has its own tests, described in [its README](installer/README.md).

GitHub runs the quick checks and the `desktop` suite on every pull request, but nothing for one that only changes the installer or the docs.

## License

[MIT](LICENSE). The `.patch` files change other projects, and keep the license of the code they
change, whose texts are in `LICENSES/`: GPL-3.0-or-later for Calamares and KPMcore, LGPL-2.1-or-later
for GNOME Keyring.

The ISO shows the “NixOS Logo” by [Simon Frankau](https://github.com/simon-frankau),
[Tim Cuthbertson](https://github.com/timbertson) and [Daniel Baker](https://github.com/djacu)
(maintained by the [NixOS Marketing Team](https://nixos.org/community/teams/marketing/)), from
[NixOS/branding](https://github.com/NixOS/branding), licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The boot menus show it cropped or without its text.
