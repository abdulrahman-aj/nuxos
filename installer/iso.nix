# NixOS's Calamares ISO with the Calamares patches listed below, NuxOS's desktop as its live
# session (live.nix) and these changes to calamares-nixos-extensions: two replacements in the
# nixos job (patch-main.sh), NuxOS-owned settings and partition
# configs, a few lines of other configs, the nuxoscheck job (twice), and the nuxosconfig job that
# writes the host flake from NuxOS's templates.host.
{ config, lib, pkgs, revision, nuxos, hostFlake, reservedLogins, offlineHost, ... }:
let
  # Calamares reads YAML, and JSON is YAML, so nothing is templated into YAML strings.
  json = name: value: pkgs.writeText name (builtins.toJSON value);

  settings = json "settings.conf" {
    modules-search = [ "local" "@out@/lib/calamares/modules" ];
    instances = [
      { module = "nixos"; weight = 48; }
      { id = "pre"; module = "nuxoscheck"; config = "nuxoscheck-pre.conf"; }
      { id = "post"; module = "nuxoscheck"; config = "nuxoscheck-post.conf"; }
      { module = "nuxosconfig"; config = "nuxosconfig.conf"; }
    ];
    sequence = [
      # No packagechooser: NuxOS is the desktop. No unfree page: it only set allowUnfree in
      # the stock configuration.nix, which NuxOS doesn't use.
      { show = [ "welcome" "locale" "keyboard" "users" "partition" "summary" ]; }
      # users runs after nixos: it sets the passwords in the installed /etc/shadow.
      { exec = [ "nuxoscheck@pre" "partition" "mount" "nuxoscheck@post"
                 "nuxosconfig" "nixos" "users" "umount" ]; }
      { show = [ "finished" ]; }
    ];
    branding = "nixos";
    prompt-install = false;
    dont-chroot = false;
    oem-setup = false;
    disable-cancel = false;
    disable-cancel-during-exec = false;
    hide-back-and-next-during-exec = false;
    quit-at-end = false;
  };

  partition = json "partition.conf" {
    # An existing (Windows) ESP is mounted at /efi and keeps only the boot loader.
    # Kernels and initrds go to the XBOOTLDR partition at /boot.
    # recommendedSize is for Erase, whose new one also has room for firmware updates (fwupd saves
    # them there) and for a Windows installed later.
    efi = { mountPoint = "/efi"; recommendedSize = "512MiB"; minimumSize = "32MiB"; label = "EFI"; };
    initialPartitioningChoice = "replace";
    allowManualPartitioning = false;
    # An MBR partition can't have the XBOOTLDR type. On an MBR disk only Erase is offered.
    requiredPartitionTableType = [ "gpt" ];
    preCheckEncryption = true; # a default only; nuxoscheck@pre enforces it
    luksGeneration = "luks2";
    # No swap partition: its LUKS settings came from the stock configuration.nix, which
    # NuxOS doesn't use, and nixos-generate-config can't see swap that isn't active.
    userSwapChoices = [ "none" ];
    defaultFileSystemType = "ext4";
    availableFileSystemTypes = [ "ext4" ];
    showNotEncryptedBootMessage = false;
    # Calamares drops the whole layout if an entry lacks name or size.
    # /boot fills up with the kernels of the ten versions that the boot menu offers, about 740 MB
    # today, and can't grow later, because the encrypted partition comes right after it.
    partitionLayout = [
      { name = "nuxos-boot"; type = "bc13c2ff-59e6-4262-a352-b275fd6f7172";
        filesystem = "fat32"; noEncrypt = true; mountPoint = "/boot"; size = "2G"; }
      { name = "nuxos-root"; filesystem = "unknown"; mountPoint = "/"; size = "100%"; }
    ];
  };

  # Both instances share the module name (Python jobs take it from the directory), so the
  # phase comes from config.
  # Calamares runs under pkexec, so the job gets its tools' PATH explicitly.
  checkPath = lib.makeBinPath [ pkgs.util-linux pkgs.cryptsetup pkgs.systemd pkgs.curl ];
  checkPre = json "nuxoscheck-pre.conf" {
    phase = "pre";
    path = checkPath;
    # What a machine that gets NVIDIA's driver can't get from the ISO: the parts of it that
    # cache.nixos.org has, and the driver itself, which NVIDIA serves from two addresses.
    nvidiaNeeds = [
      [ "https://cache.nixos.org/nix-cache-info" ]
      offlineHost.config.hardware.nvidia.package.src.urls
    ];
  };
  checkPost = json "nuxoscheck-post.conf" { phase = "post"; path = checkPath; };

  nuxosconfig = json "nuxosconfig.conf" { inherit hostFlake; };

  # Unmount after a failure too. Otherwise the wizard, started again to retry, finds the disk
  # in use and offers no way to install on it.
  umount = json "umount.conf" { emergency = true; };

  # The Users page refuses the logins NuxOS already defines (flake.nix, reservedLogins).
  forbiddenLogins = "forbidden_names: " + builtins.toJSON (lib.unique ([ "root" ] ++ reservedLogins));
in
{
  # Which installer commit this ISO is, for `nixos-version --configuration-revision`. The VM
  # tests' release runs compare it with their own.
  system.configurationRevision = revision;

  # This isn't NixOS's own installer, so the stick says NuxOS.
  system.nixos.distroName = "NuxOS";
  networking.hostName = "nuxos";
  image.baseName = lib.mkForce "nuxos-${config.system.nixos.label}-${pkgs.stdenv.hostPlatform.system}";
  isoImage.volumeID = "nuxos-${config.system.nixos.release}-${pkgs.stdenv.hostPlatform.uname.processor}";
  # The logos of the GRUB theme and the BIOS menu spell "NixOS". GRUB keeps its theme, with only the
  # snowflake; without a theme, it draws a frame of missing characters. The BIOS menu gets GRUB's
  # plain background, in 800x600: with another size, it shows its black text on black.
  isoImage.grubTheme = pkgs.runCommand "grub-theme" { } ''
    cp -r ${pkgs.nixos-grub2-theme} $out && chmod -R u+w $out
    ${lib.getExe pkgs.imagemagick} $out/logo.png -crop 105x100+0+0 +repage -background none -gravity center -extent 319x100 png32:$out/logo.png
  '';
  isoImage.splashImage = pkgs.runCommand "splash.png" { } ''
    ${lib.getExe pkgs.imagemagick} ${config.isoImage.efiSplashImage} -resize 800x600^ -gravity center -extent 800x600 png32:$out
  '';

  # On an NVIDIA desktop the live session stays on the picture the firmware set up. nouveau
  # removes that picture before it knows whether it can start a newer card, and if it can't, the
  # screen stays black. The installed system has NVIDIA's driver, or nouveau for an old card.
  boot.blacklistedKernelModules = [ "nouveau" ];

  # On a hibernated machine this system would wait two minutes for the saved session's encrypted
  # disk. It can't resume that session, and trying would destroy it.
  boot.kernelParams = [ "noresume" ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # Seconds. With the default of 300, an install that lost the network took 16 minutes to fail.
  nix.settings.stalled-download-timeout = 60;

  # The VM tests add the build host's store as a cache, but only in the guest while it runs. No
  # ISO may carry that, or accept a path that cache.nixos.org didn't sign.
  assertions = [{
    assertion = let set = config.nix.settings; in
      set.substituters == [ "https://cache.nixos.org/" ] && set.trusted-substituters == [ ]
      && set.trusted-public-keys == [ "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=" ]
      && set.require-sigs && config.nix.extraOptions == ""
      && !(set ? extra-substituters || set ? extra-trusted-substituters || set ? extra-trusted-public-keys);
    message = "The ISO may download only from cache.nixos.org, with its signatures checked.";
  }];

  # nixos-install substitutes the pinned NuxOS source from here by its narHash, so installing
  # needs no git (pkexec's PATH has none).
  # The whole repository: the flake is in its distro/ directory, and nuxos.outPath points there.
  isoImage.storeContents = [ nuxos.sourceInfo.outPath ];

  # nixpkgs' default level 19 takes far longer to compress for an ISO about a tenth smaller.
  isoImage.squashfsCompression = "zstd -Xcompression-level 6";

  nixpkgs.overlays = [
    (final: prev: {
      calamares = prev.calamares.overrideAttrs (old: {
        patches = old.patches ++ [
          # Without it, Replace into free space that reaches the disk's end fails at luksFormat.
          # Calamares 3.4.2 and master hand a Replace region's whole length to the layout, and
          # KPMcore formats LUKS2 with 4 KiB sectors.
          ./calamares/replace-align-end.patch
          # Without it, passwords for an Arabic keyboard are typed in Arabic in the wizard and in
          # Latin letters in the installed system, so they don't match. And choosing Arabic,
          # going back and choosing German installs "us,de".
          ./calamares/keyboard-latin-first.patch
          # nuxoscheck@pre reads the planned layout from it, so it can refuse one before
          # anything is written. Also makes the wizard prefer the target disk's own ESP.
          ./calamares/publish-plan.patch
          # Lets a failed install be retried, and a NuxOS be reinstalled, beside other systems:
          # replacing nuxos-root also replaces its nuxos-boot.
          ./calamares/replace-nuxos.patch
          # NuxOS can't be installed by shrinking another system's partition, and the wizard's
          # configuration can't take that choice away.
          ./calamares/no-alongside.patch
          # Without it, Replace can start with a partition that was clicked during Erase, before the
          # page is ready for one, and a key press can choose one that is too small. Going back
          # before choosing one could crash the wizard too, if several disks have an ESP.
          ./calamares/replace-fresh-choice.patch
          # The wizard hides Replace on a disk it can't work on, but left it selected.
          ./calamares/replace-off-when-hidden.patch
          # Without it, the wizard's window hangs for minutes if the network drops during the Welcome
          # page's internet check, waiting for an answer.
          ./calamares/internet-check-timeout.patch
          # Without it, choosing what to replace can crash the wizard: a thread changes the partitions
          # while the window draws them. Now the window waits, a second or two.
          ./calamares/scan-without-drawing.patch
          # Without it, finding the other systems' /home, which nuxoscheck@pre would refuse to keep,
          # mounts their roots. Even read-only, that writes to a Btrfs or XFS that wasn't unmounted, such
          # as a hibernated system's.
          ./calamares/scan-without-mounting.patch
          # Without it, the installed system can have another keyboard layout than the one its passwords
          # were typed with: if Next follows the choice of a layout at once, or if the user goes back
          # and chooses another. Now Next waits for the choice, and a changed layout empties the fields.
          ./calamares/keyboard-of-the-passwords.patch
          # Without it, the wizard offers "A user-defined custom Layout". The install then fails on the
          # console's keymap, after it has erased the disk.
          ./calamares/no-custom-layout.patch
        ];
      });
      # nixpkgs' calamares-nixos, but wrapping the built Calamares instead of overriding it,
      # which compiled Calamares again for every change to a job or a setting.
      calamares-nixos = final.symlinkJoin {
        name = "calamares-nixos-${final.calamares.version}";
        paths = [ final.calamares ];
        nativeBuildInputs = [ final.makeWrapper ];
        postBuild = ''
          # QT_NO_SYNTHESIZED_BOLD: as in distro/modules/nuxos/desktop.nix, whose settings pkexec drops.
          wrapProgram $out/bin/calamares \
            --set QT_NO_SYNTHESIZED_BOLD 1 \
            --prefix XDG_DATA_DIRS : ${final.calamares-nixos-extensions}/share \
            --prefix XDG_CONFIG_DIRS : ${final.calamares-nixos-extensions}/etc \
            --add-flag --xdg-config
          # pkexec passes the display only to the path in the policy. With the unwrapped
          # Calamares there, the installer crashes as it starts.
          policy=share/polkit-1/actions/io.calamares.calamares.policy
          rm $out/$policy
          substitute ${final.calamares}/$policy $out/$policy --replace-fail ${final.calamares}/bin $out/bin
        '';
      };
      calamares-nixos-extensions = prev.calamares-nixos-extensions.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          source ${./calamares/patch-main.sh} $out/lib/calamares/modules/nixos/main.py ${./calamares/build-on-disk.sh}

          # No "paste the install log to the web" on failure: the log holds both accounts'
          # password hashes (the users job logs its usermod -p arguments).
          substituteInPlace $out/share/calamares/branding/nixos/branding.desc \
            --replace-fail '#5277C3' '#221F29' --replace-fail '#7EBAE4' '#CEB8FF' \
            --replace-fail 'type :    "fiche"' 'type :    "none"' \
            --replace-fail 'windowExpanding:    normal' 'windowExpanding: noexpand' \
            --replace-fail '"''${NAME}"' NuxOS --replace-fail " NixOS" " NuxOS"
          # The sidebar's "About" is a button, which doesn't take the sidebar's colours: black, and light
          # grey once clicked, with a black icon.
          # live/niri.kdl sets the window's size and its minimum. Calamares would enlarge it for a long summary,
          # and xwayland-satellite 0.8.3 multiplies its minimum size by the screen's scale (its #579 fixes that).
          # Both put the buttons below the edge of a small screen.
          echo '#aboutButton { color: white; border: none; qproperty-icon: none; }
          #mainApp { min-width: 1px; min-height: 1px; }' >$out/share/calamares/branding/nixos/stylesheet.qss
          substituteInPlace $out/share/calamares/branding/nixos/show.qml \
            --replace-fail 'text: "Nix builds' 'text: "NuxOS is based on NixOS.<br/>Nix builds'
          substituteInPlace $out/lib/calamares/modules/nixos/main.py --replace-fail '"Installing NixOS' '"Installing NuxOS' \
            --replace-fail '"Configuring NixOS' '"Configuring NuxOS' --replace-fail '"Generating NixOS' '"Generating NuxOS'
          # The release notes are NixOS's.
          substituteInPlace $out/etc/calamares/modules/welcome.conf \
            --replace-fail "showReleaseNotesUrl: true" "showReleaseNotesUrl: false"

          # GiB. An install and its first rebuilds wrote 9 in the VM tests, and an update that
          # replaces most packages needs about as much again while the old generation is still
          # there. Replace offers nothing smaller, and nuxoscheck@pre refuses to erase a smaller disk.
          substituteInPlace $out/etc/calamares/modules/welcome.conf \
            --replace-fail "requiredStorage: 10" "requiredStorage: 30"
          # Without internet the welcome page only warns: the stick carries the system (offline.nix).
          substituteInPlace $out/etc/calamares/modules/welcome.conf \
            --replace-fail $'- ram\n        - internet' "- ram"

          # /boot (XBOOTLDR) gets the ESP's masks. The key is vfat, not fat32: the mount job
          # turns fat16/fat32 into vfat before it looks up options, and the efi key applies
          # only to the ESP.
          substituteInPlace $out/etc/calamares/modules/mount.conf --replace-fail "mountOptions:" \
            "mountOptions:
              - { filesystem: vfat, options: [ fmask=0077, dmask=0077 ] }"

          # Ask for the computer's name, which nuxosconfig writes to configuration.nix. None
          # hides the field, EtcFile would write through NixOS's /etc/hostname link, and
          # Hostnamed sets only the live system's name.
          substituteInPlace $out/etc/calamares/modules/users.conf \
            --replace-fail "location: None" "location: Hostnamed" \
            --replace-fail "forbidden_names: [ root ]" ${lib.escapeShellArg forbiddenLogins}

          install -m 0644 ${settings} $out/etc/calamares/settings.conf
          substituteInPlace $out/etc/calamares/settings.conf --replace-fail @out@ $out
          # Store paths are named <hash>-<name>, and Calamares looks up exact filenames,
          # so every config gets an explicit destination name.
          install -m 0644 ${partition} $out/etc/calamares/modules/partition.conf
          install -m 0644 ${nuxosconfig} $out/etc/calamares/modules/nuxosconfig.conf
          install -m 0644 ${umount} $out/etc/calamares/modules/umount.conf
          install -m 0644 ${checkPre} $out/etc/calamares/modules/nuxoscheck-pre.conf
          install -m 0644 ${checkPost} $out/etc/calamares/modules/nuxoscheck-post.conf
          cp -r ${./calamares/nuxoscheck} $out/lib/calamares/modules/nuxoscheck
          cp -r ${./calamares/nuxosconfig} $out/lib/calamares/modules/nuxosconfig
        '';
      });
    })
  ];
}
