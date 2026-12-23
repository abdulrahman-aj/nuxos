{
  description = "NuxOS installer: a graphical ISO based on NixOS's, installing a NuxOS host flake";

  # The NuxOS this ISO installs, and where installed hosts update from. After changing it, or
  # to move to a newer revision, run `nix flake update nuxos`.
  inputs.nuxos.url = "github:abdulrahman-aj/nuxos/release?dir=distro";
  # Only for Calamares and its disk library (live.nix), to keep a pair known to work, and for this
  # flake's tests. Everything else comes from NuxOS's nixpkgs. On
  # nixos-unstable (23bf328), kpmcore 26.12 returns display names ("FAT32", "LUKS 2") where
  # Calamares 3.4.2 expects untranslated ones, so the layout's fat32 XBOOTLDR became ext4
  # (and the stock NixOS module stops recognising LUKS and btrfs). Bump this only together
  # with a blank-disk VM install; nuxoscheck@post rejects the ext4 XBOOTLDR.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { self, nuxos, nixpkgs }:
    let
      system = "x86_64-linux";
      revision = self.rev or self.dirtyRev or "unknown";
      pkgs = nixpkgs.legacyPackages.${system};
      # Whether anyone can download the repository above. Set it once that is so: until then no
      # installed host could update, so `.#iso` refuses to build.
      nuxosIsPublic = false;
      nuxosUrl = builtins.flakeRefToString (nixpkgs.lib.importJSON ./flake.lock).nodes.nuxos.original;
      hostFlake = import ./host { inherit pkgs nuxos nuxosUrl; };
      # Calamares looks at copies of the partitions to decide which ones may be replaced, and
      # KPMcore forgot their GPT types there (replace-nuxos.patch).
      calamaresPkgs = pkgs.extend (_: prev: {
        kdePackages = prev.kdePackages.overrideScope (_: kde: {
          kpmcore = kde.kpmcore.overrideAttrs (old: { patches = (old.patches or [ ]) ++ [ ./calamares/kpmcore-copy-type.patch ]; });
        });
      });
      # On NuxOS's nixpkgs, so that the stick holds what the live and the installed system share once.
      installer = nuxos.inputs.nixpkgs.lib.nixosSystem {
        specialArgs = { inherit revision nuxos reservedLogins offlineHost hostFlake calamaresPkgs; };
        modules = [
          "${nuxos.inputs.nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-graphical-calamares.nix"
          ./iso.nix
          ./offline.nix
          ./live.nix
          { nixpkgs.hostPlatform = system; }
        ];
      };
      # NuxOS's template host as its own checks build it, for what the wizard must respect.
      distroHost = ((import "${nuxos}/templates/host/flake.nix").outputs {
        inherit nuxos; inherit (nuxos.inputs) nixpkgs;
      }).nixosConfigurations.nuxos;
      # The template host on the installer's layout, as the ISO carries it (offline.nix). Its
      # values differ from every real machine's, whose own files are built during the install.
      offlineHost = distroHost.extendModules { modules = [{
        boot.initrd.luks.devices.luks-root.device = "/dev/disk/by-partlabel/nuxos-root";
        swapDevices = [ { device = "/swapfile"; size = 1024; options = [ "nofail" ]; } ];
        # For its driver. A machine without an NPU doesn't copy it.
        hardware.cpu.intel.npu.enable = true;
      }]; };
      # Accounts NuxOS defines besides the template's user (root, greeter, nixbld*, ...). A
      # login with one of these names fails evaluation, so the Users page refuses them.
      reservedLogins = let users = distroHost.config.users.users; in
        builtins.filter (n: !users.${n}.isNormalUser) (builtins.attrNames users);
      # Users-page values with NixOS's own verdicts, for the nuxoscheck@pre test.
      identityCases =
        let
          hostType = distroHost.options.networking.hostName.type;
          nameType = (distroHost.options.users.users.type.getSubOptions [ ]).description.type;
        in
        pkgs.writeText "identity-cases.json" (builtins.toJSON {
          hostname = map (v: { value = v; nixos = hostType.check v; }) [
            "nuxos-test" "my-pc" "PC2" "a" "x9" "under_score" (nixpkgs.lib.strings.replicate 63 "a")
            "my-pc-" "-pc" "my.pc" "my pc" "pc_" "ünï" (nixpkgs.lib.strings.replicate 64 "a")
          ];
          fullname = map (v: { value = v; nixos = nameType.check v; }) [
            "Test User" "Zoë Ñúñez-O'Neil" "سارة أحمد" "李小龍" "Dr. A. B. Test, Jr."
            "Team:Blue" ":" "two\nlines"
          ];
          # Names the Users page accepts. NixOS checks them with an assertion.
          username = map (v: {
            value = v;
            nixos = builtins.all (a: a.assertion) (distroHost.extendModules { modules = [ { users.users.${v}.isNormalUser = true; } ]; }).config.assertions;
          }) [ "testu" "_x" "john-doe_2" "friend$" ];
        });
    in
    {
      packages.${system} = {
        iso =
          if nuxosIsPublic then self.packages.${system}.iso-test
          else pkgs.runCommand "iso-of-a-private-nuxos" { } ''
            echo "Hosts installed from this ISO could never update, because ${nuxosUrl} is private." >&2
            echo "Once it is public, set nuxosIsPublic in flake.nix. For the VM tests, build .#iso-test." >&2
            exit 1
          '';
        # The same ISO, for the VM tests. They lead their guests' github.com to the build host.
        iso-test = installer.config.system.build.isoImage;
        host-flake = hostFlake;
        # Installs in VMs and judges the result: test/vm/run.py has the scenarios.
        vm-test = pkgs.writeShellApplication {
          name = "vm-test";
          runtimeInputs = with pkgs; [ python3 qemu_kvm libressl.nc util-linux procps dosfstools e2fsprogs mtools ntfs3g (lib.getBin gtk-vnc) coreutils ];
          runtimeEnv = {
            OVMF = pkgs.OVMF.fd;
            MESA = pkgs.mesa;
            INSTALLER = installer.pkgs.calamares-nixos;
            PIN = "${nuxos.rev} ${nuxos.narHash}";
            LONG_TERM_KERNEL = distroHost.pkgs.linuxPackages.kernel.version;
            SMALL = pkgs.lib.boolToString (distroHost.config.environment.etc ? nuxos-small);
            REVISION = revision;
          };
          text = ''exec python3 ${./test/vm}/run.py "$@"'';
        };
      };

      checks.${system} = {
        # Every change to the stock job and configs still applies.
        extensions = installer.pkgs.calamares-nixos-extensions;
        nuxoscheck = pkgs.runCommand "nuxoscheck-tests" { nativeBuildInputs = [ pkgs.python3 pkgs.curl ]; } ''
          python3 -I ${./test/test_nuxoscheck.py} ${./calamares/nuxoscheck} ${identityCases}
          touch $out
        '';
        # The VM tests' judgement of what an install did to earlier data.
        disks = pkgs.runCommand "disks-tests" { nativeBuildInputs = with pkgs; [ python3 util-linux dosfstools mtools ntfs3g ]; } ''
          python3 -B ${./test/vm}/test_disks.py
          touch $out
        '';
        # Installing from the ISO needs no network. Building only this one shows what each machine needs.
        offline = import ./test/offline { inherit pkgs; host = distroHost; inherit (installer.config.isoImage) storeContents; };
        # Evaluates the configuration.nix written from NuxOS's template, with real Nix.
        nuxosconfig = pkgs.runCommand "nuxosconfig-tests" { nativeBuildInputs = [ pkgs.python3 pkgs.nix ]; } ''
          export NIX_STATE_DIR=$TMPDIR/state NIX_CONF_DIR=$TMPDIR
          python3 -I ${./test/test_nuxosconfig.py} ${./calamares}/nuxosconfig ${hostFlake}
          touch $out
        '';
      };
    };
}
