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

`inputs.nuxos.url` in `flake.nix` names both the NuxOS an ISO installs and the repository installed hosts update from. It is the `release` branch, which only gets versions that passed NuxOS's tests. After changing it, or to install a newer version, run `nix flake update nuxos`. Before you build an ISO for others, run `git fetch origin` and `../.github/check-installer-pin.sh`. It fails if `release` doesn't have the pinned version yet, because machines installed from that ISO would go back to an older one at their first update.

- **Don't take a changed `flake.lock` from someone else's pull request.** Its `nuxos` entry could name a commit from their fork, and every machine installed from your ISO would run it. Update it yourself.
- **After an update of NuxOS's nixpkgs,** run `nix build .#checks.x86_64-linux.offline -L`. Add the packages that it calls missing from the ISO to `offline.nix`. The ISO build runs this check too. Only VirtualBox and Parallels guests still need internet.
- **To build an ISO with your own changes to `distro/`**, commit them and add `--no-write-lock-file --override-input nuxos "git+file://$(realpath ..)?dir=distro"`. The installed system still follows `release`, so its first `nuxos update` drops your changes. To keep them, push to a fork and change `inputs.nuxos.url`.

## Where things are

- **`iso.nix`** has the wizard's pages, the order of the jobs, and why each Calamares patch is there.
- **`calamares/`** has the patches and our own jobs. `nuxoscheck` refuses an install that can't work before anything is written, and `nuxosconfig` writes `/etc/nixos`.
- **`live.nix`** and `live/` are the desktop that the wizard opens in.
- **`offline.nix`** puts the whole system on the stick. For Turing and newer cards, the installer builds NVIDIA's driver from the original archive on the stick. Its license is in `NVIDIA-LICENSE.txt` at the top of the stick.

## Installing

### Before installing

- **Shut down every system on the machine first;** don't hibernate it. Windows' fast startup hibernates too, so turn it off, or hold Shift while you click Shut down. A hibernated system remembers the EFI system partition (ESP) as it was. Replace changes that partition, and a system that resumes afterwards can damage it.
- **Until you press Install,** the stick by itself writes nothing to the machine's disks, not even to those of a Linux that crashed or hibernates.
- **Don't install on a disk that you know is in a firmware RAID.** The installer refuses the ones it recognizes, by the one type that `lsblk` shows for the whole disk. It misses a DDF RAID, found on some servers, whose first header is damaged. Even an install into free space would then break that RAID.
- **With a keyboard layout that can't type Latin letters,** such as Arabic, the installed system starts in US English, also where you unlock the disk. Alt+Shift switches.

### Retry and reinstall

An install that fails after it changed the partitions leaves them behind, and Erase has wiped the disk by then. Start the installer again, choose **Replace a partition** and select `nuxos-root`. That also replaces the `nuxos-boot` right before it, if that still has the XBOOTLDR type and is FAT or empty, so the retry gets the same space and leaves nothing behind. Replace also reinstalls a working NuxOS beside other systems, and deletes its data. If only a `nuxos-boot` is left, `nuxoscheck@pre` names the partition to delete.

Replace needs more than 30.5 GiB for the two partitions together and isn't offered for less. If the installer had erased a small disk, choose Erase again.

The install log holds the password hashes of both accounts, so don't post it anywhere.

## Known issues

- **NVIDIA is untested on hardware,** both NVIDIA's driver and nouveau. The live session doesn't use the card at all: it keeps the firmware's picture, so there is one resolution and usually one monitor. On a machine with both an RTX and an older card, the older one gets no driver, because NVIDIA's doesn't support it.
- **systemd-boot takes over the firmware's fallback loader,** `EFI/Boot/bootx64.efi`, on an EFI system partition that NuxOS shares. A machine that boots Windows only through it, such as one whose firmware lost its entries, gets systemd-boot's menu instead, which lists Windows.
- **Another systemd-boot's menu settings are lost.** A distribution that shares its ESP with NuxOS and also uses systemd-boot keeps its menu entries, but NuxOS replaces its `loader.conf`, which sets the default entry and the timeout.
- **The summary's warning is plain text.** It lists "Deleting partition /dev/…" for an occupied Replace, and "Erase disk /dev/…" for Erase, without naming the operating systems on them.

## Not tested yet

The VM tests can't settle these:

- **Windows boots after the install.** The fixture's Windows is fake. The real test is an install beside Windows with BitLocker on, then Windows started from the firmware's own entry and from systemd-boot's menu, and again after a NuxOS update. Microsoft lists boot manager changes as a reason for BitLocker to ask for the recovery key.
- **4Kn disks and other ESP sizes.** The runs used 512-byte-sector disks and 100 MiB and 512 MiB ESPs.

## VM tests

`nix run .#vm-test -- SCENARIO...` installs NuxOS in virtual machines and judges the result. Without a name it lists the scenarios, and `--help` explains the options. On a new clone, in `installer/`:

```sh
nix build .#iso -o ../result-iso
git init --bare ../srv/nuxos.git
git push "$(realpath ../srv/nuxos.git)" REV:refs/heads/pinned     # REV: the nuxos commit in flake.lock
test/serve-nuxos.sh ../srv                          # stays up in the background
nix run .#vm-test -- erase
```

- **A change to a job, a setting or a patch needs no new ISO,** because the tests bring this checkout's installer into the live session of the one you have. A change to the live system does, and so do `--release` and the scenarios without internet, which run the ISO's own installer.
- **The small system** is NuxOS's real host template on a NuxOS without the desktop, for work on disks, the boot and `/etc/nixos`. Its installs copy 1.6 GiB instead of 7.0. Select it by overriding the pin:

  ```sh
  nix run .#vm-test --no-write-lock-file --override-input nuxos \
    "git+file://$(realpath ../srv/nuxos.git)?dir=distro&ref=refs/heads/small" -- two-disks
  ```
- **What the host needs:** 4 GiB of memory for each guest, about 9 GiB of disk for each install, or more with NVIDIA's driver, and `fusermount3`. Images go to `../vm`, which can be a link to another disk. The last install of each scenario stays there.
- **On a host with other VM jobs,** set `VM_GATE=../distro/bench/vm-gate.sh`, which starts each VM when there is room.
- **Evidence** goes to `../out/<time>-<scenario>/`. Its `session.log` holds password hashes, so don't publish it.
