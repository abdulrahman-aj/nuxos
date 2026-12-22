# NuxOS

NuxOS is an experiment in moving the Niri and Dux desktop from
[arch-niri-dux](https://github.com/abdulrahman-aj/arch-niri-dux) to NixOS. It would ship as a module flake, with an
installer, for the owner and a few friends.

Nothing is decided yet. The repository holds the design discussion and the prototypes that test it.

## Updating

`nuxos update` updates the system and your Flatpak apps, from any directory. It asks for your
password once. If the new version can't be downloaded or built, your system stays as it was. If a
new version misbehaves, restart and pick the previous one in the boot menu.

## Your own dotfiles

At each login NuxOS copies starter files into your home wherever nothing of yours is in the
way. If you link your dotfiles with Stow after the first login, delete the starter files your
dotfiles replace first, or Stow reports them as conflicts and links nothing:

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
