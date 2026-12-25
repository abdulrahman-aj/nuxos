# NuxOS installer

A graphical Calamares ISO that installs NuxOS from a flake. The installed system boots into the Dux desktop and rebuilds from `/etc/nixos` with `nixos-rebuild switch --flake /etc/nixos#nuxos`. It isn't released yet: see Not tested yet.

## Build and check

Run these in `installer/`:

```sh
nix build .#iso            # the ISO; fails until the update URL is set (below)
nix build .#iso-test       # the ISO for the VM tests
nix build .#host-flake     # the /etc/nixos the installer writes, before the wizard's values
nix flake check            # the patched jobs, nuxoscheck, nuxosconfig, the VM tests' disk checks and which machines install offline
nix run .#vm-test          # lists the VM scenarios; name one or more to run them (see VM tests)
```

`inputs.nuxos.url` in `flake.nix` names both the NuxOS an ISO installs and the repository installed hosts update from. It is the `release` branch, which only gets versions that passed NuxOS's tests. After changing it, or to install a newer version, run `nix flake update nuxos`. Before you build an ISO for others, run `git fetch origin` and `../.github/check-installer-pin.sh`. It fails if `release` doesn't have the pinned version yet, because machines installed from that ISO would go back to an older one at their first update.

- **Don't take a changed `flake.lock` from someone else's pull request.** Its `nuxos` entry could name a commit from their fork, and every machine installed from your ISO would run it. Update it yourself.
- **To build an ISO with your own changes to `distro/`**, commit them and add `--no-write-lock-file --override-input nuxos "git+file://$(realpath ..)?dir=distro"`. The installed system still follows `release`, so its first `nuxos update` drops your changes. To keep them, push to a fork and change `inputs.nuxos.url`.

The repository is still private, which has two consequences:

- **`.#iso` refuses to build**, because no installed host could update. Once the repository is public, set `nuxosIsPublic` in `flake.nix`. `.#iso-test` is the same ISO without that refusal.
- **Nix needs your GitHub login to download the pinned source.** Run `export NIX_CONFIG="access-tokens = github.com=$(gh auth token)"` first, in the same terminal.

## What the installer does

The wizard shows Welcome, Location, Keyboard, Users, Partitions and Summary. The Users page refuses the login names of accounts NuxOS already defines, such as `greeter` and the `nixbld` users; the list comes from evaluating NuxOS's template host. Partitioning supports Erase and Replace only, with LUKS2 required, ext4, no swap partition and no manual mode. Replace accepts only regions of more than 30.5 GiB. On an MBR disk only Erase is offered, because an MBR partition can't have the XBOOTLDR type. The jobs then run in this order:

1. **`nuxoscheck@pre`** stops the install before anything is written, and says what to do instead. It checks these:
   - **The choices.** The firmware is UEFI, encryption is ticked, the computer name is one NixOS accepts (a DNS label: letters, digits, hyphens and underscores, starting and ending with a letter or digit), the login name doesn't end in `$` and the full name has no colon. A flake check compares its verdicts on names with NixOS's own.
   - **The disk.** It isn't marked as part of a RAID. The stick doesn't start the RAIDs of the firmware (see The live session), so the wizard shows their disks as ordinary ones. A disk that was taken out of a RAID can keep the mark, and is refused too. The message says that wipefs can remove it. It gives no command, because nothing on the stick can tell such a disk from one that is still in use. The check goes by the one type `lsblk` shows for the whole disk. It misses a DDF RAID, found on some servers, whose first header is damaged, and even an install into free space would then break that RAID. So don't install on a disk you know is in a firmware RAID.
   - **The planned layout.** The ESP is on NuxOS's own disk, no other XBOOTLDR is on that disk, and nothing else is mounted, such as a `/home` kept from a replaced Linux, which would not be encrypted.
   - **The free memory.** With too little, the kernel would kill the install after the disk is partitioned. The limit is what an install uses beyond the running desktop at its worst moment, with 260 to 280 MiB to spare. It is 1750 MiB, or 1900 for an NVIDIA card whose driver has to be downloaded, or 2100 for one that uses the 580 driver, such as a GTX 9xx or 10xx, because that has to be compiled. All were measured in VMs with 4 GB, which have 2500 to 2600 MiB free with the wizard open. The Welcome page itself accepts a computer from 2918 MiB in all, where about 1600 are free, so such a computer can still be refused here. Copying the ISO to RAM from the boot menu takes 3.8 GB, so then an install needs a computer with about 8 GB.
   - **The connection, only for an NVIDIA card whose driver the install will download.** cache.nixos.org must answer within 20 seconds, and so must one of NVIDIA's two servers for that card's driver. `nuxosconfig` then installs the driver that was checked.
   - **An existing ESP.** Three things can be wrong with it, besides having less than 2 MiB free:
     - **It isn't FAT.** It is mounted read-only and only as FAT, because even a read-only mount can write to another filesystem.
     - **It has boot files of another NixOS.** NixOS's boot loader script deletes `EFI/nixos` and `loader/entries/nixos*` from the ESP when kernels are on an XBOOTLDR, so the other NixOS would no longer start.
     - **It has a system's only boot loader as `EFI/BOOT/BOOTX64.EFI`,** as Limine or `grub-install --removable` leave it. `bootctl install` always replaces that file. That is fine if it is a systemd-boot, Windows's beside Windows's own copy, or the same as an `.efi` file in another system's own directory, `EFI/NAME/`, such as a distribution's shim. A copy anywhere else is only a backup, which the firmware has no entry for.
2. **`partition`, `mount`** create the layout: the ESP at `/efi` (reused by Replace, else 1 GiB), a 1 GiB FAT32 XBOOTLDR at `/boot` and a LUKS2 root.
3. **`nuxoscheck@post`** checks what was mounted: root is LUKS2 on the planned partition, and `/efi` and `/boot` are vfat with `fmask=0077,dmask=0077` and the right partition types.
4. **`nuxosconfig`** writes `/etc/nixos`. It copies every file of NuxOS's `templates.host` at the pinned revision, with the NuxOS URL filled in in `flake.nix`, plus a prebuilt `flake.lock`. Then it fills the value block of `configuration.nix` from the wizard: hostname, user name, full name, timezone, language, formats locale, keyboard layout and keyboard variant. The console and the disk-unlock prompt follow the keyboard layout and variant. For a layout that can't type Latin letters, such as Arabic, Calamares pairs it with US English, and the installed system gets the same pair: the disk-unlock prompt, the greeter and the session start in US English, and Alt+Shift switches.
   It adds a swap file as big as the memory, which hibernation needs, unless less than 30 GiB would stay free beside it. NixOS creates the file at the first start. NuxOS's `swap.nix` does the rest, and turns hibernation off on a machine without the file.
   For an NVIDIA card it also adds the lines that select its driver, and on a laptop with two GPUs their bus IDs. NuxOS's `nvidia.nix` does the rest. The driver isn't on the ISO, because NVIDIA's license allows distributing only unmodified files and nixpkgs patches them. The install downloads it, about 0.6 GB. Cards from Maxwell to Volta, such as GTX 9xx and 10xx, get NVIDIA's old 580 driver, which often doesn't work with the newest kernel, so `nuxosconfig` also selects NixOS's long-term kernel (`pkgs.linuxPackages`). That kernel isn't on the ISO either, and its driver module has to be compiled, so such an install downloads about 1.2 GB, mostly the driver, the compilers and the kernel.
5. **`nixos`** is the stock nixpkgs job with two changes (`calamares/patch-main.sh`). It runs `nixos-generate-config` for `hardware-configuration.nix`, then `nixos-install --flake <root>/etc/nixos#nuxos --no-channel-copy`. The channel would be a copy of the live system's nixpkgs, which a flake host never reads and which took 50 seconds of a VM install. The second change stops the job from overwriting `configuration.nix` with its generated one. The first also has Nix build on the target disk (`calamares/build-on-disk.sh`) instead of in memory, where NVIDIA's driver takes 1.9 GB, and compile each package with at most 4 processes, so that the memory for NVIDIA's 580 driver doesn't grow with the processor.
6. **`users`** sets the user's and root's password hashes with `usermod` in the target.

### Before installing

Shut down every system on the machine first; don't hibernate it. Windows' fast startup hibernates too, so turn it off, or hold Shift while you click Shut down. A hibernated system remembers the EFI system partition as it was. Replace changes that partition, and a system that resumes afterwards can damage it.

### Installing without a network

The ISO carries the NuxOS system it installs and what builds the parts that differ between machines, such as the initrd and the locales (`offline.nix`). An install therefore copies from the stick and needs no network, whatever the language and keyboard. With a network, it downloads only a few small generated files. Two kinds of machine do need one: those that get NVIDIA's driver, and guests of VirtualBox or Parallels.

The flake's `offline` check asks Nix what an install would do on seven machines with only the stick to copy from. It fails, and names the packages, if one that should need no network would download anything. Run it after every update of NuxOS's nixpkgs, and add what it names to `offline.nix`:

```sh
nix build .#checks.x86_64-linux.offline -L
```

### Several disks

NuxOS starts only from the disk it is on: its root, its boot partition and the EFI system partition it uses must share one disk, because systemd-boot looks for the boot partition only on the disk it was started from. The wizard therefore preselects the chosen disk's own ESP, whatever order the disks are listed in, and `nuxoscheck@pre` refuses any other. Three cases follow from that:

- **The disk has an ESP.** Replace shares it. NuxOS adds only its boot loader there.
- **The disk has none, and another disk does.** The install is refused before anything is written. Choose Erase disk, or first create an ESP on the disk with GParted (FAT32, at least 100 MiB, flags `boot` and `esp`).
- **The disk is to be erased.** It gets its own ESP, and no other disk is touched.

The USB stick the installer runs from is never offered.

### Retry and reinstall

If an install fails halfway, start the installer again, choose **Replace a partition** and select `nuxos-root`. That also replaces the `nuxos-boot` right before it, if that still has the XBOOTLDR type and is FAT or empty, so the retry gets the same space and leaves nothing behind. The same steps reinstall a working NuxOS beside other systems, and delete its data. If only a `nuxos-boot` is left, `nuxoscheck@pre` names the partition to delete.

### Passwords

No password or hash enters the flake repository. The template sets none, and the `users` job writes the real hash to `/etc/shadow` after `nixos-install`. NixOS keeps it because `users.mutableUsers` stays true. The VM runs check that `/etc/nixos` holds no hashes and that the shadow hash survives `nixos-rebuild switch`.

The Calamares log does hold both accounts' hashes, because the `users` job logs its `usermod -p` arguments. The log stays on the live system, and the branding's log upload is off (`uploadServer` type `none`), so a failed install doesn't offer to publish it.

## Design choices

- **Calamares doesn't come from NuxOS's nixpkgs.** With nixos-unstable (kpmcore 26.12), KPMcore returns display names such as "FAT32" and "LUKS 2" where Calamares 3.4.2 expects "fat32" and "luks2", and Calamares then formatted the XBOOTLDR as ext4. So Calamares, KPMcore and their Qt are pinned to nixos-26.11 (kpmcore 26.08.3). The rest of the ISO follows NuxOS's nixpkgs. Bump the pin only after a blank-disk VM install passes.
- **No stock `configuration.nix`.** The installer fills NuxOS's template instead, so what the stock installer would generate for Firefox, NetworkManager and users doesn't apply.
- **No swap partition.** Without the stock `configuration.nix` an encrypted one would have no `boot.initrd.luks.devices` entry. NuxOS swaps to a file on the encrypted root instead.
- **No `fsName` check.** `nuxoscheck` doesn't read KPMcore's `fsName`, because it is a localized display name.
- **Eleven Calamares patches.** Each one is a fix to Calamares's own behaviour or something its configuration can't express, and `iso.nix` says what breaks without it:
  - `replace-align-end.patch` shortens Replace's region to whole 4 KiB, as Calamares already does for Erase. KPMcore formats LUKS2 with 4 KiB sectors, and `luksFormat` rejects any other length.
  - `keyboard-latin-first.patch` makes the live session start in the paired Latin layout, as the installed system does, so passwords typed in the wizard are the ones the same keys type later. It also forgets the pair when the user changes from Arabic to, say, German.
  - `publish-plan.patch` tells `nuxoscheck@pre` the planned layout, and preselects the chosen disk's own ESP even if that isn't the disk's first partition.
  - `replace-nuxos.patch` replaces `nuxos-boot` together with `nuxos-root`, if that still has the XBOOTLDR type and is FAT or empty, and counts the space of both.
  - `no-alongside.patch` takes away the choice to shrink another system's partition, which NuxOS doesn't support.
  - `replace-fresh-choice.patch` makes Replace start with no partition chosen, and takes only one that can be replaced. Without it, a click on the bar during Erase, a key press there or going back too early could crash the wizard or choose a partition that is too small.
  - `replace-off-when-hidden.patch` deselects Replace on a disk where it isn't offered.
  - `internet-check-timeout.patch` gives up on the Welcome page's internet check after 5 seconds per address. Without it, the window can hang for minutes when the network drops during the check.
  - `scan-without-drawing.patch` makes the window wait while Calamares changes the planned partitions in a thread. Without it, the window reads them at the same time, and choosing what to replace can crash the wizard.
  - `scan-without-mounting.patch` stops Calamares from mounting every other system it finds to look for a `/home` to keep, which NuxOS refuses anyway. Even a read-only mount writes to a Btrfs or XFS that wasn't unmounted, such as a hibernated system's.
  - `keyboard-of-the-passwords.patch` installs the layout that the passwords were typed with. Next no longer overtakes the choice of a layout, and going back to choose another one empties the password and passphrase fields.
- **One KPMcore patch.** Its copies of a partition forgot the GPT type and attributes. Calamares decides on such a copy what may be replaced, so `replace-nuxos.patch` needs `kpmcore-copy-type.patch`.

## The live session

`live.nix` runs the desktop that gets installed, from NuxOS's own `desktop.nix`, with the same packages, which the ISO then holds only once. The kernel is the same too, except for cards that use the 580 driver, which get the long-term one. The wizard opens by itself. Wi-Fi and the keyboard layout are in the bar.

Niri stays black on a graphics card without a driver, and here every NVIDIA card is one. So unless every card can draw, `live/session.sh` runs Niri as the only window of cage, a compositor that draws without a driver. Then only the firmware's screen shows the desktop.

If the screen stays black all the same, the boot menu's second entry starts without any graphics driver (`nomodeset`), on the firmware's picture.

Until you press Install, the stick by itself writes nothing to the machine's disks, not even to those of a Linux that crashed or hibernates. Linux's own RAIDs start read-only until something writes to them. LVM volumes, bcaches and the RAIDs of the firmware (Intel's and DDF) aren't started at all. A hibernated Linux can still resume afterwards. The `crashed-linux` and `intel-raid` VM tests compare the disks byte for byte.

The other files in `live/` hand Niri the layout chosen in the wizard and open the wizard at full size.

## Known issues

- **NVIDIA is untested on hardware.** The `nvidia-legacy` VM test installs the long-term kernel and the driver for a made-up GTX 1080 and starts from them, but without a card nothing loads the driver. The live session doesn't use the card at all: it keeps the firmware's picture, so there is one resolution and usually one monitor. A machine with both a card for the 580 driver, such as a GTX 9xx or 10xx, and an RTX 50 gets the driver for the older card, which can't run the newer one.
- **The long-term kernel lacks the newest drivers.** So on a machine whose card uses the 580 driver, such as a GTX 9xx or 10xx, a device can work in the live session and not in the installed system. With 6.18 instead of 7.3, these are mainly some Realtek Wi-Fi 6 and 7 adapters, such as USB ones with the RTL8852AU or RTL8852CU.
- **systemd-boot takes over the firmware's fallback loader.** `bootctl install` replaces `EFI/Boot/bootx64.efi` on a shared ESP with systemd-boot, as other distributions' boot loaders do. `nuxoscheck@pre` refuses if that was a system's only boot loader. `EFI/Microsoft` is untouched and the boot menu lists Windows Boot Manager. A machine that boots Windows only through the fallback path, such as one whose firmware lost its entries, gets systemd-boot's menu instead. The boot loader writes about 0.4 MB to the ESP in all, mostly two 200 KB copies of systemd-boot. The VM tests allow that one changed file, and only when its new bytes are the installed systemd-boot.
- **Another systemd-boot's menu settings are lost.** A distribution that shares its ESP with NuxOS and also uses systemd-boot keeps its menu entries, but NuxOS replaces its `loader.conf`, which sets the default entry and the timeout.
- **A failed install leaves partitions behind.** A failure after the `partition` job leaves what that job made. In Replace, that is a `nuxos-boot` and a `nuxos-root` that is either unformatted or an encrypted, partly installed system, and partitions other than the one selected keep their bytes. In Erase, the disk has already been wiped. "Retry and reinstall" above says how to go on.
- **Erase has no minimum size.** The 30 GiB apply to Replace, and to the Welcome page, which needs only one disk that large. Erasing a smaller disk is not refused.
- **The summary's warning is plain text.** It lists "Deleting partition /dev/…" for an occupied Replace, and "Erase disk /dev/…" for Erase, without naming the operating systems on them.

## Not tested yet

The VM tests can't settle these:

- **Windows boots after the install.** The fixture's Windows is fake. The real test is an install beside Windows with BitLocker on, then Windows started from the firmware's own entry and from systemd-boot's menu, and again after a NuxOS update. Microsoft lists boot manager changes as a reason for BitLocker to ask for the recovery key.
- **4Kn disks and other ESP sizes.** The runs used 512-byte-sector disks and 100 MiB and 1 GiB ESPs.
- **An update from GitHub itself.** The VM tests answer for GitHub on the build host. No installed system has updated without that stand-in.

## VM tests

`nix run .#vm-test -- SCENARIO...` installs NuxOS in QEMU guests under OVMF, on file-backed disk images, and judges the result. It prints one PASS or FAIL line per scenario and exits nonzero if any failed. The scenarios are in `test/vm/run.py`, and the command prints them when you name none. On a new clone, in `installer/`:

```sh
nix build .#iso-test -o ../result-iso
git init --bare ../srv/nuxos.git
git push "$(realpath ../srv/nuxos.git)" REV:refs/heads/pinned     # REV: the nuxos commit in flake.lock
test/serve-nuxos.sh ../srv                          # stays up in the background
nix run .#vm-test -- erase
```

- **A scenario** makes its disks, drives the wizard, compares the disks from outside the guest with a copy made before, and boots the installed disk. There it types the passphrase and logs in at the greeter, and most scenarios then run `guest/session-check.sh`. Two things don't depend on the disks or the keyboard, so one scenario each checks them: `erase` runs `nuxos update` and rolls back, and `hibernate` hibernates and resumes. Scenarios about refusals or partitioning stop before `nixos-install`, so they take about a minute. A refusal must leave every disk byte for byte as it was.
- **The installer under test** is this checkout's. The first run with an ISO (`--iso`, or `../result-iso`) boots it once and saves the live session. Every later run restores that session and imports the checkout's Calamares and jobs into it, so a change to a job, setting or patch needs no new ISO. A change to the live system itself does.
- **`--release`** boots the ISO from scratch and runs the installer on it. It refuses an ISO that wasn't built from the checkout's commit, and a checkout with uncommitted changes. The scenarios without internet also boot the ISO, because the checkout's installer reaches the guest over the network. They refuse an ISO that holds another installer than the one under test.
- **GitHub** is the build host in the installed systems the tests start. `test/github.py` answers there for the NuxOS repository, with a `release` branch that has a newer version to update to. `guest/github.sh` leads the guest there at run time, so the ISO and the installed disk hold the real URL and nothing of the tests.
- **Downloads** come from the build host's own Nix store where it has the path, and else from cache.nixos.org. `test/serve-nuxos.sh` serves the store on port 8420 with the signatures its paths came with, and the test adds that address to the live session's Nix configuration at run time, so signatures stay checked and no ISO holds the address. `iso.nix` refuses to evaluate with any other cache or key than NixOS's. The `erase` and `nvidia-legacy` scenarios don't use it: they download only from cache.nixos.org, as users do, and fail if a path came from anywhere else. NVIDIA's own file is the exception.
- **The small system** is NuxOS's real host template on a NuxOS without the desktop, for work on disks, the boot and `/etc/nixos`. Its installs copy 1.6 GiB instead of 7.0. The verdict says so, and `--release` and the scenarios that need the desktop refuse it. Select it by overriding the pin:

  ```sh
  nix run .#vm-test --no-write-lock-file --override-input nuxos \
    "git+file://$(realpath ../srv/nuxos.git)?dir=distro&ref=refs/heads/small" -- two-disks
  ```
- **`--from-installed`** skips the install. Every finished install leaves its disks in `../vm/installed-SCENARIO` as they were before their first boot, and this option boots those, so fixing a check that runs after the install doesn't cost another install. It refuses disks installed with another ISO, installer, NuxOS pin, disks or install steps, and its verdict names the install it reused. `--release` refuses the option. The disks take about 9 GiB, and a scenario's next install replaces them. No boot changes them: guests write to overlays, which the test reads back through a FUSE mount, so the host needs `fusermount3`.
- **`--installer PATH`** tests another build of `calamares-nixos`, such as one with a known bug that a scenario must catch.
- **The wizard is driven by widget name** through the accessibility tree, and each step waits for the page it expects. Only a region of the partition bar is clicked by a computed position, because the bar isn't in the tree.
- **The installed system is observed without changing its disk.** QEMU passes systemd credentials through SMBIOS that add a root shell on a virtio port and a serial message when the initrd asks for the passphrase.
- **Sharing a host.** A guest takes 4 GiB of memory, and an install writes about 9 GiB of disk image, or 19 with an NVIDIA driver. `-j` says how many scenarios run at a time. The ones that install nothing start first. On a host with other VM jobs, set `VM_GATE` to a command that starts each VM when there is room, such as `../distro/bench/vm-gate.sh`: it is run as `$VM_GATE MEMORY_GIB DISK_GIB COMMAND...`. A verdict's time excludes that wait. Images go to `../vm`, which can be a link to another disk.
- **Evidence** goes to `../out/<time>-<scenario>/`. `verdict.txt` names the installer revision, the ISO and each check. `session.log` holds password hashes, so don't publish it.

The test user is "Test User" (login `testu`) on host `nuxos-test`. Its password and passphrase are fixed in `run.py` and used only in disposable VMs.
