{
  description = "NuxOS: NixOS with the Dux desktop";

  # The channel branch, not master, so nearly everything substitutes
  # from cache.nixos.org.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      # The template's own flake, with its nuxos input pointed at this repo, and variants of it.
      host = (import ./templates/host/flake.nix).outputs { nuxos = self; };
      hostWith = module: self.lib.host ./templates/host [ module ];
      # The same host with a lock, after the user uncomments the example in personal.nix.
      personal = self.lib.host (pkgs.runCommand "personal-host" { } ''
        cp -r --no-preserve=mode ${./templates/host} $out
        sed -i 's/^  # networking/  networking/' $out/personal.nix
        cp ${./flake.lock} $out/flake.lock
      '') [ ];
      # The /etc/nixos that bench/try.sh gives its VM: NuxOS is the checkout, which the VM has in /nuxos.
      tryNixos = pkgs.runCommand "try-nixos" { } ''
        cp -r --no-preserve=mode ${./templates/host} $out
        substituteInPlace $out/flake.nix --replace-fail @nuxosUrl@ path:/nuxos \
          --replace-fail './. [ ]' './. [ nuxos.nixosModules.try ]'
      '';
      # The same host renamed, as the installer does when the user picks a hostname.
      renamed = hostWith { networking.hostName = nixpkgs.lib.mkForce "nuxos-test"; };
      # The same host with what the installer adds for a laptop with an NVIDIA card.
      nvidia = hostWith {
        services.xserver.videoDrivers = [ "nvidia" ];
        hardware.nvidia.prime = { nvidiaBusId = "PCI:1@0:0:0"; intelBusId = "PCI:0@0:2:0"; };
      };
      # runTest rather than pkgs.testers.runNixOSTest, which makes nixpkgs.config read-only and
      # so rejects the template's allowUnfree.
      runTest = test: nixpkgs.lib.nixos.runTest { imports = [ test ]; hostPkgs = pkgs; };
    in
    {
      nixosModules.default = ./modules/nuxos;
      # The VM of bench/try.sh. Its store has NuxOS's source too, or a changed checkout would stop `nuxos add` there.
      nixosModules.try = { imports = [ ./bench/try.nix ]; virtualisation.additionalPaths = [ self ]; };

      # The outputs of a machine's flake.nix, from the folder it's in and a list of more modules.
      # Updates never change that file, so this must keep working for the ones already installed.
      lib.host = dir: modules:
        let
          host = nixpkgs.lib.nixosSystem {
            # hardware-configuration.nix sets nixpkgs.hostPlatform.
            modules = [
              self.nixosModules.default
              (dir + "/hardware-configuration.nix")
              (dir + "/configuration.nix")
              {
                # The exact NuxOS to approve, even if testing has moved since the last update.
                system.configurationRevision = nixpkgs.lib.mkDefault (self.rev or null);
                # The installer mounts the existing ESP at /efi for the boot loader alone and puts
                # kernels on a separate XBOOTLDR partition at /boot, so a small Windows ESP suffices.
                boot.loader.efi.efiSysMountPoint = nixpkgs.lib.mkDefault "/efi";
                boot.loader.systemd-boot.xbootldrMountPoint = nixpkgs.lib.mkDefault "/boot";
              }
              # Each system keeps the lock it was built from, so that `nuxos rollback` can put it back.
              (nixpkgs.lib.optionalAttrs (builtins.pathExists (dir + "/flake.lock")) {
                environment.etc."nuxos/flake.lock".text = builtins.readFile (dir + "/flake.lock");
              })
            ] ++ modules;
          };
        in
        {
          # `nuxos` is the stable selector the installer and the docs use. The hostname alias
          # makes a bare `nixos-rebuild switch` work, but not after a rename, as long as the running
          # hostname is still the old one. `nuxos apply` works then, too.
          # `//` rather than one attrset literal, so a host named "nuxos" isn't a duplicate key.
          nixosConfigurations = { nuxos = host; } // { ${host.config.networking.hostName} = host; };
        };

      templates.host = {
        path = ./templates/host;
        description = "A NuxOS machine's /etc/nixos, for the installer to fill in: it puts the real URL in flake.nix";
      };

      # The warm VM for trying one change (bench/dev-vm.sh), and the system it switches to.
      packages.x86_64-linux =
        let vm = runTest ./test/dev-vm.nix;
        in {
          dev-vm = vm.driver;
          dev-vm-system = vm.nodes.machine.system.build.toplevel;
          try-nixos = tryNixos;
          # What bench/try.sh needs to boot an ISO.
          try-tools = pkgs.symlinkJoin { name = "try-tools"; paths = [ pkgs.qemu_kvm pkgs.OVMF.fd ]; };
        };

      # The suites that need a GPU, so they can't run in the Nix sandbox as checks.
      # This is the only list of them: bench/run-suites.sh and the nightly update run all that's here.
      # A suite that hangs stops after 40 minutes, twice what one took on a slow CI runner.
      suites.x86_64-linux = builtins.mapAttrs (_: test: runTest {
        imports = [ test ];
        globalTimeout = 40 * 60;
      }) {
        desktop = import ./test/desktop.nix;
        distro = import ./test/distro.nix;
      };

      checks.x86_64-linux = {
        generations = runTest (import ./test/generations.nix);
        update = runTest (import ./test/update.nix);
        disk-password = runTest (import ./test/disk-password.nix);
        swap = runTest (import ./test/swap.nix);
        # The weekly fstrim gets through the encryption of any disk, unless its host says no.
        trim =
          let
            disks = (host.nixosConfigurations.nuxos.extendModules { modules = [ {
              boot.initrd.luks.devices = {
                default.device = "/dev/vda";
                off = { device = "/dev/vdb"; allowDiscards = false; };
              };
            } ]; }).config.boot.initrd.luks.devices;
          in assert disks.default.allowDiscards && !disks.off.allowDiscards; pkgs.emptyFile;
        # Which font each kind of text gets.
        fonts =
          let etc = host.nixosConfigurations.nuxos.config.environment.etc.fonts.source;
          in pkgs.runCommand "nuxos-fonts-test" {
            nativeBuildInputs = [ pkgs.fontconfig ];
            FONTCONFIG_PATH = etc;
            LANG = "en_US.UTF-8"; # fontconfig prefers fonts for the user's language
          } ''
            # The rules are named by their place on an installed system.
            substitute ${etc}/fonts.conf fonts.conf --replace-fail /etc/fonts/conf.d ${etc}/conf.d
            FONTCONFIG_FILE=$PWD/fonts.conf bash ${./test/fonts.sh} && touch $out
          '';
        # When the notification says that updates have stopped.
        update-notice = pkgs.runCommand "nuxos-update-notice-test" { nativeBuildInputs = [ pkgs.jq ]; } ''
          bash ${./test/update-notice.sh} ${host.nixosConfigurations.nuxos.config.systemd.user.services.nuxos-update-notice.serviceConfig.ExecStart}
          touch $out
        '';
        # The template's flake, unchanged apart from its nuxos input, builds a system and
        # accepts a package with a proprietary license. A line in personal.nix and the lock reach the system.
        template = let t = host.nixosConfigurations.nuxos; in
          assert personal.nixosConfigurations.nuxos.config.networking.firewall.allowedTCPPorts == [ 3000 ];
          assert personal.nixosConfigurations.nuxos.config.environment.etc."nuxos/flake.lock".text == builtins.readFile ./flake.lock;
          builtins.seq t.pkgs.vscode.drvPath t.config.system.build.toplevel;
        # `make try` still finds its places in the template and in NixOS's VM module.
        try =
          let vm = ((import "${tryNixos}/flake.nix").outputs { nuxos = self; }).nixosConfigurations.nuxos.config.system.build.vm;
          in builtins.seq vm.drvPath pkgs.emptyFile;
        # What the commands for apps find out about real names. test/update.nix has the rest.
        lookup =
          let
            inherit (import ./modules/nuxos/lookup.nix host.nixosConfigurations.nuxos) add enable broken run shell;
            says = part: answer: nixpkgs.lib.any (nixpkgs.lib.hasInfix part) answer.text;
          in
          assert (add [ "git" ]).ok;
          assert let docker = add [ "docker" ]; in !docker.ok && says "nuxos enable docker" docker;
          assert says "nuxos enable services.openssh" (enable "ssh");
          assert says "nuxos enable hardware.bluetooth" (enable "bluetooth");
          assert let steam = enable "steam"; in steam.package == "steam" && says "32-bit" steam;
          # A group to join only if a person can: the first one is the service's own, and the second isn't explained.
          assert let openssh = enable "openssh"; in says "open TCP ports: 22" openssh && !says "groups:" openssh;
          assert let podman = enable "podman"; in says "groups: podman" podman && podman.groups == { };
          # Its setting brings only the terminal version, so a wireshark in the list stays.
          assert let wireshark = enable "wireshark"; in wireshark.package == "" && wireshark.groups ? wireshark;
          assert builtins.attrNames (enable "incus").groups == [ "incus" "incus-admin" ];
          # Lemurs enables seatd, but seatd doesn't create the seat group with this socket group.
          # A group of the same name already on the machine mustn't be offered either.
          assert let other = hostWith { services.seatd.group = "video"; users.groups.seat = { }; };
            lemurs = (import ./modules/nuxos/lookup.nix other.nixosConfigurations.nuxos).enable "services.displayManager.lemurs";
          in lemurs.ok && lemurs.groups == { } && !says "groups: seat" lemurs;
          assert let joined = hostWith { virtualisation.docker.enable = true; users.groups.docker.members = [ "nuxos" ]; };
            docker = (import ./modules/nuxos/lookup.nix joined.nixosConfigurations.nuxos).enable "docker";
          in docker.on && builtins.elem "nuxos" docker.groups.docker.members;
          assert nixpkgs.lib.hasSuffix "/bin/rg" (run "ripgrep").program;
          assert says "nuxos shell postgresql" (run "postgresql") && (shell [ "postgresql" "unrar" ]).ok;
          assert says "python3Packages.NAME" (run "python3Packages") && says "python313Packages.NAME" (add [ "python313Packages" ]);
          assert nixpkgs.lib.hasSuffix "^dev" (builtins.head (shell [ "glib.dev" ]).build);
          assert broken [ "neovim" "neofetch" "nosuch" ] == [ "neofetch" "nosuch" ];
          pkgs.emptyFile;
        # NVIDIA's driver builds against the newest kernel. If it doesn't, hosts can't update. The old
        # driver for GTX 10xx and before isn't checked, so that it can't hold up everyone's updates.
        nvidia = nvidia.nixosConfigurations.nuxos.config.system.build.toplevel;
        # `nixos-rebuild switch --flake .` picks the hostname: a renamed host must still match.
        template-hostname =
          let names = builtins.attrNames renamed.nixosConfigurations;
          in assert nixpkgs.lib.assertMsg (names == [ "nuxos" "nuxos-test" ]) "host outputs: ${toString names}";
          pkgs.runCommand "template-hostname" { } "echo ${toString names} > $out";
        # Deleting an app's line leaves its files and links with the "Open with" picker, which
        # offers the other apps that can open them.
        removed-apps =
          let
            config = without: (nixpkgs.lib.nixosSystem {
              modules = [
                self.nixosModules.default
                ./templates/host/hardware-configuration.nix
                (import ./test/host.nix { inherit without; })
              ];
            }).config;
            opens = without: type: app:
              let c = config without;
              in "opens ${c.system.path} ${c.environment.etc."xdg/mimeapps.list".source} ${type} ${app}.desktop";
          in
          pkgs.runCommand "removed-apps" { nativeBuildInputs = [ pkgs.glib ]; } ''
            . ${./test/removed-apps.sh}
            ${opens [ ] "x-scheme-handler/https" "firefox"}
            ${opens [ "firefox" ] "x-scheme-handler/https" "dms-open"}
            ${opens [ "papers" ] "application/pdf" "firefox"}
            ${opens [ "papers" "firefox" ] "application/pdf" "dms-open"}
            ${opens [ "loupe" ] "image/png" "dms-open"}
            gio mime image/png | grep firefox.desktop # offered in the picker
            ${opens [ "loupe" ] "image/bmp" "dms-open"}
            ${opens [ "celluloid" ] "video/mp4" "dms-open"}
            ${opens [ "celluloid" ] "audio/flac" "dms-open"}
            ${opens [ "gnome-text-editor" ] "text/plain" "dev.duxlabs.shell.notepad"}
            touch $out
          '';
        skel = pkgs.runCommand "nuxos-skel-test" { } ''
          bash ${./test/test_skel.sh} ${./modules/nuxos/nuxos-skel.sh} && touch $out
        '';
      };
    };
}
