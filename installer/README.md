# NuxOS installer

A graphical Calamares ISO that installs NuxOS from a flake. The installed system boots into the Dux desktop and rebuilds from `/etc/nixos` with `nixos-rebuild switch --flake /etc/nixos#nuxos`. It isn't released yet: see Not tested yet.

## Build and check

`make try-installer`, in the repository's root, builds the ISO and opens it in a window ([README](../README.md#trying-it-in-a-window)). For the rest, run these in `installer/`:

```sh
nix build .#iso            # the ISO
nix build .#host-flake     # the /etc/nixos the installer writes, before the wizard's values
nix flake check            # the patched jobs, nuxoscheck, nuxosconfig, the VM tests' disk checks and which machines install offline
nix run .#vm-test          # lists the VM scenarios; name one or more to run them (see VM tests)
```

`inputs.nuxos.url` in `flake.nix` names both the NuxOS an ISO installs and the repository installed hosts update from. It is the `release` branch, which only gets versions that passed NuxOS's tests. After changing it, or to install a newer version, run `nix flake update nuxos`.

- **Don't take a changed `flake.lock` from someone else's pull request.** Its `nuxos` entry could name a commit from their fork, and every machine installed from your ISO would run it. Update it yourself.
- **After an update of NuxOS's nixpkgs,** run `nix build .#checks.x86_64-linux.offline -L`. It names what an install would then have to download, and that belongs in `offline.nix`.
- **To build an ISO with your own changes to `distro/`**, commit them and add `--no-write-lock-file --override-input nuxos "git+file://$(realpath ..)?dir=distro"`. The installed system still follows `release`, so its first `nuxos update` drops your changes. To keep them, push to a fork and change `inputs.nuxos.url`.

## Where things are

- **`iso.nix`** has the wizard's pages, the order of the jobs, and why each Calamares patch is there.
- **`calamares/`** has the patches and our own jobs. `nuxoscheck` refuses an install that can't work before anything is written, and `nuxosconfig` writes `/etc/nixos`.
- **`live.nix`** and `live/` are the desktop that the wizard opens in.
- **`offline.nix`** puts the whole system on the stick. Only machines that get NVIDIA's driver, and guests of VirtualBox or Parallels, need a network.

## Installing

### Before installing

- **Shut down every system on the machine first;** don't hibernate it. Windows' fast startup hibernates too, so turn it off, or hold Shift while you click Shut down. A hibernated system remembers the EFI system partition as it was. Replace changes that partition, and a system that resumes afterwards can damage it.
- **Until you press Install,** the stick by itself writes nothing to the machine's disks, not even to those of a Linux that crashed or hibernates.
- **Don't install on a disk that you know is in a firmware RAID.** The installer refuses the ones it recognizes, by the one type that `lsblk` shows for the whole disk. It misses a DDF RAID, found on some servers, whose first header is damaged. Even an install into free space would then break that RAID.
- **With a keyboard layout that can't type Latin letters,** such as Arabic, the installed system starts in US English, also where you unlock the disk. Alt+Shift switches.

### Retry and reinstall

If an install fails halfway, start the installer again, choose **Replace a partition** and select `nuxos-root`. That also replaces the `nuxos-boot` right before it, if that still has the XBOOTLDR type and is FAT or empty, so the retry gets the same space and leaves nothing behind. The same steps reinstall a working NuxOS beside other systems, and delete its data. If only a `nuxos-boot` is left, `nuxoscheck@pre` names the partition to delete.

The install log holds the password hashes of both accounts, so don't post it anywhere.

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

`live.nix` runs the desktop that gets installed, from NuxOS's own `desktop.nix`, with the same packages, which the ISO then holds only once. The kernel is the same too. The wizard opens by itself. Wi-Fi and the keyboard layout are in the bar.

Niri stays black on a graphics card without a driver, and here every NVIDIA card is one. So unless every card can draw, `live/session.sh` runs Niri as the only window of cage, a compositor that draws without a driver. Then only the firmware's screen shows the desktop.

If the screen stays black all the same, the boot menu's second entry starts without any graphics driver (`nomodeset`), on the firmware's picture.

Until you press Install, the stick by itself writes nothing to the machine's disks, not even to those of a Linux that crashed or hibernates. Linux's own RAIDs start read-only until something writes to them. LVM volumes, bcaches and the RAIDs of the firmware (Intel's and DDF) aren't started at all. A hibernated Linux can still resume afterwards. The `crashed-linux` and `intel-raid` VM tests compare the disks byte for byte.

The other files in `live/` hand Niri the layout chosen in the wizard and open the wizard in a centred window.

## Known issues

- **NVIDIA is untested on hardware,** both NVIDIA's driver and nouveau. The `nvidia` VM test installs the driver for a made-up RTX 3060 and starts from that, but without a card nothing loads it. The live session doesn't use the card at all: it keeps the firmware's picture, so there is one resolution and usually one monitor. On a machine with both an RTX and an older card, the older one gets no driver, because NVIDIA's doesn't support it.
- **systemd-boot takes over the firmware's fallback loader.** `bootctl install` replaces `EFI/Boot/bootx64.efi` on a shared ESP with systemd-boot, as other distributions' boot loaders do. `nuxoscheck@pre` refuses if that was a system's only boot loader. `EFI/Microsoft` is untouched and the boot menu lists Windows Boot Manager. A machine that boots Windows only through the fallback path, such as one whose firmware lost its entries, gets systemd-boot's menu instead. The boot loader writes about 0.4 MB to the ESP in all, mostly two 200 KB copies of systemd-boot. The VM tests allow that one changed file, and only when its new bytes are the installed systemd-boot.
- **Another systemd-boot's menu settings are lost.** A distribution that shares its ESP with NuxOS and also uses systemd-boot keeps its menu entries, but NuxOS replaces its `loader.conf`, which sets the default entry and the timeout.
- **A failed install leaves partitions behind.** A failure after the `partition` job leaves what that job made. In Replace, that is a `nuxos-boot` and a `nuxos-root` that is either unformatted or an encrypted, partly installed system, and partitions other than the one selected keep their bytes. In Erase, the disk has already been wiped. "Retry and reinstall" above says how to go on.
- **The summary's warning is plain text.** It lists "Deleting partition /dev/…" for an occupied Replace, and "Erase disk /dev/…" for Erase, without naming the operating systems on them.

## Not tested yet

The VM tests can't settle these:

- **Windows boots after the install.** The fixture's Windows is fake. The real test is an install beside Windows with BitLocker on, then Windows started from the firmware's own entry and from systemd-boot's menu, and again after a NuxOS update. Microsoft lists boot manager changes as a reason for BitLocker to ask for the recovery key.
- **4Kn disks and other ESP sizes.** The runs used 512-byte-sector disks and 100 MiB and 512 MiB ESPs.

## VM tests

`nix run .#vm-test -- SCENARIO...` installs NuxOS in QEMU guests under OVMF, on file-backed disk images, and judges the result. It prints one PASS or FAIL line per scenario and exits nonzero if any failed. The scenarios are in `test/vm/run.py`, and the command prints them when you name none. On a new clone, in `installer/`:

```sh
nix build .#iso -o ../result-iso
git init --bare ../srv/nuxos.git
git push "$(realpath ../srv/nuxos.git)" REV:refs/heads/pinned     # REV: the nuxos commit in flake.lock
test/serve-nuxos.sh ../srv                          # stays up in the background
nix run .#vm-test -- erase
```

- **A scenario** makes its disks, drives the wizard, compares the disks from outside the guest with a copy made before, and boots the installed disk. There it types the passphrase and logs in at the greeter, and most scenarios then run `guest/session-check.sh`. Two things don't depend on the disks or the keyboard, so one scenario each checks them: `erase` runs `nuxos update` and rolls back, and `hibernate` hibernates and resumes. Scenarios about refusals or partitioning stop before `nixos-install`, so they take about a minute. A refusal must leave every disk byte for byte as it was.
- **The installer under test** is this checkout's. The first run with an ISO (`--iso`, or `../result-iso`) boots it once and saves the live session. Every later run restores that session and imports the checkout's Calamares and jobs into it, so a change to a job, setting or patch needs no new ISO. A change to the live system itself does.
- **`--release`** boots the ISO from scratch and runs the installer on it. It refuses an ISO that wasn't built from the checkout's commit, and a checkout with uncommitted changes. The scenarios without internet also boot the ISO, because the checkout's installer reaches the guest over the network. They refuse an ISO that holds another installer than the one under test.
- **GitHub** is the build host in the installed systems the tests start. `test/github.py` answers there for the NuxOS repository, with a `release` branch that has a newer version to update to. `guest/github.sh` leads the guest there at run time, so the ISO and the installed disk hold the real URL and nothing of the tests.
- **Downloads** come from the build host's own Nix store where it has the path, and else from cache.nixos.org. `test/serve-nuxos.sh` serves the store on port 8420 with the signatures its paths came with, and the test adds that address to the live session's Nix configuration at run time, so signatures stay checked and no ISO holds the address. `iso.nix` refuses to evaluate with any other cache or key than NixOS's. The `erase` and `nvidia` scenarios don't use it: they download only from cache.nixos.org, as users do, and fail if a path came from anywhere else. NVIDIA's own file is the exception.
- **The small system** is NuxOS's real host template on a NuxOS without the desktop, for work on disks, the boot and `/etc/nixos`. Its installs copy 1.6 GiB instead of 7.0. The verdict says so, and `--release` and the scenarios that need the desktop refuse it. Select it by overriding the pin:

  ```sh
  nix run .#vm-test --no-write-lock-file --override-input nuxos \
    "git+file://$(realpath ../srv/nuxos.git)?dir=distro&ref=refs/heads/small" -- two-disks
  ```
- **`--from-installed`** skips the install. Every finished install leaves its disks in `../vm/installed-SCENARIO` as they were before their first boot, and this option boots those, so fixing a check that runs after the install doesn't cost another install. It refuses disks installed with another ISO, installer, NuxOS pin, disks or install steps, and its verdict names the install it reused. `--release` refuses the option. The disks take about 9 GiB, and a scenario's next install replaces them. No boot changes them: guests write to overlays, which the test reads back through a FUSE mount, so the host needs `fusermount3`.
- **`--installer PATH`** tests another build of `calamares-nixos`, such as one with a known bug that a scenario must catch.
- **The wizard is driven by widget name** through the accessibility tree, and each step waits for the page it expects. Only a region of the partition bar is clicked by a computed position, because the bar isn't in the tree.
- **The installed system is observed without changing its disk.** QEMU passes systemd credentials through SMBIOS that add a root shell on a virtio port and a serial message when the initrd asks for the passphrase.
- **Sharing a host.** A guest takes 4 GiB of memory, and an install writes about 9 GiB of disk image, or more with NVIDIA's driver. `-j` says how many scenarios run at a time. The ones that install nothing start first. On a host with other VM jobs, set `VM_GATE` to a command that starts each VM when there is room, such as `../distro/bench/vm-gate.sh`: it is run as `$VM_GATE MEMORY_GIB DISK_GIB COMMAND...`. A verdict's time excludes that wait. Images go to `../vm`, which can be a link to another disk.
- **Evidence** goes to `../out/<time>-<scenario>/`. `verdict.txt` names the installer revision, the ISO and each check. `session.log` holds password hashes, so don't publish it.

The test user is "Test User" (login `testu`) on host `nuxos-test`. Its password and passphrase are fixed in `run.py` and used only in disposable VMs.
