# NuxOS

NuxOS is [NixOS](https://nixos.org) with the [Dux](https://github.com/duxlabs-dev/dux-shell) desktop, ready to use
after a graphical install. One command updates the whole system, and another one goes back if an update
is bad. Windows sit side by side on a strip that you scroll through, which is the work of the
[Niri](https://github.com/niri-wm/niri) compositor.

NuxOS isn't released yet. It's tested in virtual machines, and has never been installed on a real computer.
NVIDIA cards are untested.

The name comes from Nix and Dux. NuxOS is an independent project, not affiliated with NixOS or Dux.

- `distro/` is the system itself: the NixOS module, the template of a machine's `/etc/nixos`, and their tests.
- `installer/` is the graphical installer that boots from a USB stick ([its README](installer/README.md)).

## Installing

You need:

- **A computer** with an x86-64 processor, UEFI and 4 GB of memory. It needs no internet. Only VirtualBox and
  Parallels guests do.
- **A disk** that isn't in a firmware RAID: at least 30 GiB to erase, or 31 GiB of unallocated space beside another
  system. The installer doesn't shrink partitions.
- **A USB stick** of 8 GB or more, which gets erased, and a backup of what's on the computer.

Then, in this order:

1. **Get the ISO.** There is no download yet. On x86-64 Linux with Nix and flakes enabled,
   `nix build "github:abdulrahman-aj/nuxos?dir=installer#iso"` builds it into `result/iso/`.
2. **Write it to the stick** with [balenaEtcher](https://etcher.balena.io), on Linux or Windows. In Rufus, choose
   DD mode: a stick that isn't an exact copy of the ISO may not start.
3. **If Windows on the computer uses BitLocker or device encryption,** write down its
   [recovery key](https://support.microsoft.com/en-us/windows/security/encryption/find-your-bitlocker-recovery-key).
   Then run `manage-bde -protectors -disable C:` in a terminal as administrator, or Windows can ask for the key after
   the next steps. This lasts until Windows starts again, so install NuxOS first.
4. **To make room on Windows' disk,** shrink its partition in Disk Management.
5. **Shut down every system on the computer,** and don't hibernate any. In Windows, run `shutdown /s /t 0`, because
   its Start menu's Shut down can hibernate too. A system that resumes after the install can damage the partition
   that they all start from.
6. **Turn off Secure Boot** in the firmware's settings, which often open with F2, F12 or Esc while the computer
   starts. Neither the stick nor the installed NuxOS starts with it on, so leave it off.
7. **Start from the stick** and follow the installer. Beside another system, choose **Replace a partition**, then the
   unallocated space. If that choice is missing, as on an MBR disk, stop: **Erase disk** deletes everything on it.
   Check what the summary deletes before you press Install. If an install fails, see
   [Retry and reinstall](installer/README.md#retry-and-reinstall).
8. **Start Windows once** if you did step 3, which turns its protection on again. Keep the key at hand: NuxOS is
   untested beside a real Windows.

### First shortcuts

Super is the Windows key. **Super+Space** opens the launcher, **Super+T** a terminal, and **Super+Shift+/** the list
of all shortcuts. **Super+Q** closes a window, and **Super+Left** and **Super+Right** go to the one beside it.

With a keyboard layout that can't type Latin letters, such as Arabic, NuxOS starts in US English, also where you
unlock the disk. Alt+Shift switches.

## Trying it in a window

On an x86-64 Linux desktop with KVM and Nix with flakes enabled, `make try` builds this checkout and opens it in a virtual
machine, as a new user finds it. The terminal shows the password and the keys that give the window Super.

- **The `nuxos` commands work.** `nuxos update` takes your checkout as it is now. Restarting closes the window, and the next `make try` starts with your checkout again, so `nuxos rollback` doesn't last.
- **Your changes stay** in `~/.local/share/nuxos/try`: the disk, and in `nixos` the machine's `/etc/nixos`. `make try-fresh` deletes both and starts over, which also helps if the machine no longer starts after a garbage collection.
- **Memory:** the machine gets 3 or 4 GiB, and doesn't start with less than 4 GiB free. The installer needs 4, so 5 free.
- **The clipboard** is shared, for text only. Suspend is off, because the screen would stay black.

`make try-installer` does the same with the installer, on a disk of its own. It's built from this checkout, but installs
the NuxOS that `installer/flake.nix` pins, without your changes to `distro/`.

- **The first build** takes several minutes, a download of about 4 GB and 16 GB of disk.
- **Once NuxOS is installed**, `make try-installer` starts it from that disk. `make try-installer-fresh` empties the disk and opens the installer again, for example after you changed it.
- **`make try-installer ISO=path`** opens an ISO you already have.

## Apps

`nuxos add vlc` puts an app on your computer, and `nuxos remove vlc` takes it off again. The names are those of
[nixpkgs](https://search.nixos.org/packages), and terminal tools work the same way. If a name is wrong, you see similar ones.

Some things need more than the app: a service, a group or an open port. For these, `nuxos enable docker` or
`nuxos enable steam` has NixOS set everything up, and `nuxos disable docker` undoes it. It shows what will
change before it asks. When you `nuxos add` something that needs this, it tells you.

- **Without a question:** `nuxos add -y vlc` and `nuxos enable -y docker` show what changes and go ahead.
  Use `-y` or `--yes` in scripts without a terminal. You may still need a password for sudo.
- **Joining a group** takes a separate yes. `nuxos enable -y docker` leaves you out of the group and shows
  how to join: `nuxos enable -y --join-group=docker docker`. That also works the first time. From your next
  login, every program you run has the group's rights. With some groups, such as docker, any of those
  programs could take over the system without a password.
  Running the command again does nothing. `nuxos disable docker` removes the membership it added.
- **Where it's written:** each app, setting or group membership gets its own line in `/etc/nixos/apps.nix`, a file that you can also change yourself with `nuxos edit apps.nix`. The apps NuxOS comes with, such as Firefox, are lines there too.
- **Without installing:** `nuxos run cowsay hello` starts a program once, and `nuxos shell nodejs python3` opens a shell that has these until you type `exit`. Neither needs a password.
- **Tab** completes the names of apps and settings, in Bash and in fish. To get fish: `nuxos enable fish`. To have it as your shell from the next login on, also add `users.defaultUserShell = pkgs.fish;` with `nuxos edit`, because the next change to the system undoes `chsh`.
- **If something fails,** the file and your system stay as they were. If the new system got installed but couldn't be switched to, it says so.
- **For developers:** `nuxos add nodejs gcc gnumake` is a start. `npm install -g` and the installers of coding agents then work as on other distros.
- **Apps from Flathub** come from Bazaar instead, which doesn't touch that file.
- **`nix profile add` works too,** but `nuxos update` doesn't update those programs, and they win over the system's copy of the same one.

## Settings

`nuxos edit` opens `/etc/nixos/personal.nix`, the file for your own system settings, and applies your
change when you close the editor. The file starts with only an example, and updates never touch it. This machine's
values, such as its name and language, are in `configuration.nix` beside it. The time zone is in neither
file: change it with `timedatectl set-timezone Asia/Tokyo`.

With a mistake in it, a change usually doesn't build, and then nothing changes in the running system.
The last lines of the error say what's wrong and where, and `nuxos edit` offers to open the file again
or to undo your edit. Another kernel or graphics driver needs a restart.

The editor is nano unless you set `$EDITOR`. A graphical one needs its option for waiting, such as
`code --wait`. If you change files in `/etc/nixos` in another way, or an edit had to wait, such as for the
internet, `nuxos apply` applies them. It doesn't update NuxOS.

- **More files:** `imports = [ ./work.nix ];` in `personal.nix` also reads `work.nix` beside it. If `/etc/nixos` is a Git repository, `git add` a new file first.
- **Another flake,** such as Home Manager: run `nuxos edit flake.nix`, name the flake and put its module between the brackets, as below. `nuxos update` then updates it too. If it has only a program, put `{ environment.systemPackages = [ NAME.packages.x86_64-linux.default ]; }` there.
- **A second computer** can share a Git repository with this one. Clone it as yourself, without `sudo`, give each computer a folder there with its own files, and make its `/etc/nixos` a link to that folder. Both can read a file beside the folders with `imports = [ ../shared.nix ];` in `personal.nix`.

```nix
inputs.home-manager.url = "github:nix-community/home-manager";
inputs.home-manager.inputs.nixpkgs.follows = "nixpkgs";
outputs = { nuxos, home-manager, ... }: nuxos.lib.host ./. [ home-manager.nixosModules.home-manager ];
```

## Updating

`nuxos update` updates the system and your Flatpak apps, from any directory. It asks for your
password once. If the new version can't be downloaded or built, your system stays as it was.

If a new version misbehaves, run `nuxos rollback` and restart. If it doesn't even start, pick the previous
one in the boot menu, and run `nuxos rollback` there so that it stays. `nuxos update` then waits for
something newer than the version you left.

Only the system goes back, by one change: an update, or an app or setting of yours. It says so if NuxOS itself stays
the same. Flatpak apps, firmware and your own files stay as they are, also your settings in `/etc/nixos`. If a
change there was the problem, undo it, or the next update or rebuild brings it back.

If the screen goes blank after the boot menu, press `e` there on the next start and remove
`video=efifb:auto` to keep the boot menu's resolution for the disk password.

If a start fails without saying why, press `e` in the boot menu and add `plymouth.enable=0` at the end
of the line. The messages then show what fails.

When it says that firmware updates are available, install them with `fwupdmgr update` (Enter means
yes), and have your recovery key at hand if Windows on the same computer uses BitLocker. A BIOS update
installs when the computer restarts, so restart before you update or rebuild NixOS again, because both
may delete the waiting files.

If `nuxos update` itself is ever broken, `sudo nix flake update --flake /etc/nixos` and then
`sudo nixos-rebuild switch` update the system too.

Dux itself checks only for Flatpak updates, so it can say "Up to date" when NuxOS isn't.

The **Render control** switch in Dux's settings does nothing for now. NuxOS keeps that feature off, because with Niri 26.04 it fills the memory while the screen is locked. Niri's next release fixes that, and the switch then works.

When NuxOS has an update, one notification tells you, and nothing installs by itself. Another tells you if
its programs have had no updates for 45 days. To turn both off, run `nuxos edit` and add
`systemd.user.timers.nuxos-update-notice.enable = false;`.

Every night GitHub checks what's new on `main` and in nixos-unstable. If every check passes,
the update goes to `testing`. Installed machines follow `release`, which gets the update only
after the maintainer has tried it and approved it.

To try updates early, change `ref=release` to `ref=testing` on the `inputs.nuxos.url` line
in `/etc/nixos/flake.nix`, then run `nuxos update`. Change it back and run `nuxos update`
again to install the latest approved version, even if it's older.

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
- `~/.config/gtk-4.0/gtk.css` (Dux's colours in GTK 4 apps)
- `~/.config/dms/config.d/00-nuxos-lock.json` (locking on suspend and after 10 idle minutes)
- `~/.config/dms/config.d/00-nuxos-update.json` (Dux's updater runs `nuxos update`)

It never replaces a file of yours, and copies nothing into a folder that is a link. If you bring your own `config.kdl`, it leaves out its shortcuts. If Dux's `~/.config/dms/settings.json` is there before your first login, it leaves out the two Dux files, so set up locking yourself. If you bring it later, files that updates add to `config.d` still come, and win over it.

To get a file back: `install -m644 /etc/nuxos/skel/FILE ~/FILE`, with a path from the list such as `.config/niri/dms/binds.kdl` as `FILE`. A plain `cp` makes it read-only.

At login, NuxOS also links a guide to the `nuxos` commands into `~/.agents/skills/nuxos` and
`~/.claude/skills/nuxos` for coding agents. Both point to `/etc/nuxos/skills/nuxos`, which changes
with the system. NuxOS skips existing entries and leaves linked folders and Git checkouts at
`.agents`, `.claude` or their `skills` folders alone. Delete either link and it stays deleted.
OpenCode prefers the shared guide over a skill of the same name in `~/.claude/skills`.

## NVIDIA cards

The installer sets up NVIDIA's driver for RTX and GTX 16xx cards, and for others of the Turing generation
or newer, such as the MX450. It does that once, so tell NuxOS yourself **before you change the card**.
This line in `/etc/nixos/configuration.nix` stands for NVIDIA's driver:

```nix
services.xserver.videoDrivers = [ "nvidia" ];
```

| The new card | What to do |
|---|---|
| An NVIDIA card from the list above | Add the line if it isn't there. Without it the card runs on nouveau, the basic driver that comes with Linux, which is slower in games. |
| Any other card | Delete the line, or the screen can stay black with an older NVIDIA card. |

In both cases, also delete the lines below if you added them for an older card. Then run
`sudo nixos-rebuild boot`, shut down and change the card. If the screen stays black, put the old card
back and do these steps first.

Older NVIDIA cards run on nouveau. For a GTX 750, 9xx or 10xx, NVIDIA has a faster driver. To use it, add
these lines to `/etc/nixos/personal.nix`, run `sudo nixos-rebuild boot` and restart:

```nix
services.xserver.videoDrivers = [ "nvidia" ];
hardware.nvidia.branch = "legacy_580"; # the last driver for these cards
boot.kernelPackages = pkgs.linuxPackages; # an older kernel, because this driver often doesn't build on the newest
```

With each new kernel, your machine then compiles this driver for a few minutes. NuxOS isn't tested with
it, so an update may fail to build, and your system then stays as it was.

On a laptop where the installer set up two GPUs, `nvidia-offload PROGRAM` runs a program on the NVIDIA one.

## Developing

These need an x86-64 Linux with KVM, a graphics card (`/dev/dri/renderD128`) and Nix with flakes enabled.

- **`nix flake check ./distro`** runs the quick checks.
- **`distro/test/old-home.sh`** checks that an update to your checkout keeps the desktop of the released NuxOS working.
- **`make suites SUITE=desktop`** runs one VM suite, and `make suites` all of them. Logs and screenshots go to `out/`.
- **`make dev-vm ARGS=start`** keeps a machine running to try one change after another. `distro/bench/dev-vm.sh` explains the rest.
- **The installer** has its own tests, described in [its README](installer/README.md).

To try your checkout on an installed NuxOS, run `sudo nixos-rebuild switch --override-input nuxos "git+file:///path/to/nuxos?dir=distro"`.
That switches to it without pushing or changing `flake.lock`. New files need `git add` first. The next
`nuxos update` goes back to the branch your machine follows.

GitHub runs the quick checks and the `desktop` suite on every pull request, except one that only changes the installer or the docs. One that changes the installer runs the installer's quick checks.

## License

[MIT](LICENSE). The `.patch` files change other projects, and keep the license of the code they
change, whose texts are in `LICENSES/`: GPL-3.0-or-later for Calamares and KPMcore, LGPL-2.1-or-later
for GNOME Keyring.

The ISO shows the “NixOS Logo” by [Simon Frankau](https://github.com/simon-frankau),
[Tim Cuthbertson](https://github.com/timbertson) and [Daniel Baker](https://github.com/djacu)
(maintained by the [NixOS Marketing Team](https://nixos.org/community/teams/marketing/)), from
[NixOS/branding](https://github.com/NixOS/branding), licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The boot menus show it cropped or without its text.
