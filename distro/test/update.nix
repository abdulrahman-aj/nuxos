# The `nuxos` command as an ordinary user, against a NuxOS repository served inside the VM. It needs no network, so `nix flake check` runs it.
{
  name = "nuxos-update";
  nodes.machine = { config, lib, pkgs, ... }:
    let
      base = config.system.build.toplevel;
      # A system of its own, made from the VM's: a copied one still names the original in its
      # scripts. CHANGE edits it.
      system = change: pkgs.runCommand base.name { } ''
        cp -a ${base} $out
        chmod -R u+w $out
        grep -rlIZ --exclude-dir=specialisation ${base} $out | xargs -0 sed -i "s|${base}|$out|g"
        ${change}
      '';
      # What `lib.host` in flake.nix adds to a system: its lock, here with personal.nix and apps.nix too.
      withLock = pkgs.writeShellScript "with-lock" ''
        PATH=${lib.makeBinPath (with pkgs; [ coreutils gnugrep gnused findutils ])}
        [[ $apps != *nobuild* ]] || { echo "compiler missing" >&2; exit 1; }
        cp -a $1 $out
        [ -d $1 ] || exit 0
        chmod -R u+w $out
        grep -rlIZ --exclude-dir=specialisation $1 $out | xargs -0 sed -i "s|$1|$out|g"
        etc=$(realpath $out/etc)
        rm $out/etc && mkdir $out/etc && ln -s $etc/* $out/etc
        rm $out/etc/nuxos && mkdir $out/etc/nuxos && ln -s $etc/nuxos/* $out/etc/nuxos
        printf %s "$lock" >$out/etc/nuxos/flake.lock
        [[ ! $personal =~ menu=([0-9]+) ]] || { rm $out/etc/nuxos/menu-limit; echo ''${BASH_REMATCH[1]} >$out/etc/nuxos/menu-limit; }
        printf %s "$personal" >$out/personal.nix
        printf %s "$apps" >$out/apps.nix
        echo $1 >$out/from
        [[ $personal$apps != *badswitch* ]] || sed -i '2i echo activation broke >\&2; exit 1' $out/activate
      '';
    in
    {
      imports = [ ../modules/nuxos/update.nix ];
      nix.settings = { experimental-features = [ "nix-command" "flakes" ]; substituters = lib.mkForce [ ]; };
      nix.enable = true; # off in test VMs, as is the next one
      system.switch.enable = true;
      systemd.services.broken-player = {
        wantedBy = [ "sysinit-reactivation.target" ];
        before = [ "sysinit-reactivation.target" ];
        unitConfig.ConditionPathExists = "/run/break-player";
        serviceConfig = { Type = "oneshot"; ExecStart = "${pkgs.coreutils}/bin/false"; };
      };
      # Only remembers the default, which update.py then starts, unless "/boot is full". A real boot loader would need a disk
      # image with the whole system. test/generations.nix has one.
      boot.loader.external = { enable = true; installHook = pkgs.writeShellScript "boot-loader" "[ ! -e /var/boot-full ] && echo $1 >/var/boot-default"; };
      boot.loader.systemd-boot.configurationLimit = 10;
      virtualisation.writableStoreUseTmpfs = false; # systems built here must survive a restart
      # One simulated radio for the access point, the other for NetworkManager.
      boot.kernelModules = [ "mac80211_hwsim" ];
      networking.wireless.enable = lib.mkOverride 0 true; # off in VMs
      networking.networkmanager.enable = true;
      networking.networkmanager.unmanaged = [ "interface-name:wlan0" "type:ethernet" ];
      services.flatpak.enable = true;
      services.fwupd.daemonSettings.TestDevices = true; # a webcam with firmware 1.2.2, and 1.2.4 for it
      xdg.portal = { enable = true; extraPortals = [ pkgs.xdg-desktop-portal-gtk ]; config.common.default = "*"; };
      users.users.tester = { isNormalUser = true; password = "nuxos-test"; extraGroups = [ "wheel" ]; };
      # Every sudo asks again, so a second one shows up as a second question.
      security.sudo.extraConfig = "Defaults timestamp_timeout=0";
      environment.systemPackages = with pkgs; [ expect git jq nixfmt ntp hostapd darkhttpd dnsmasq fish ]; # fish without programs.fish, as Home Manager installs it
      environment.etc."nuxos-test/update.exp".source = ./guest/update.exp;
      environment.etc."nuxos-test/tab.exp".source = ./guest/tab.exp;
      # An editor that waits for /tmp/edits, and saves the next line of that as a new file, as some do. It
      # fails after a line that ends in FAIL, and doesn't save one that is only that.
      environment.variables.EDITOR = lib.mkForce ("${pkgs.writeShellScript "editor" ''
        [[ $1 == --wait && $2 == *.nix ]] || exit
        id -un >>/tmp/editors
        until [ -s /tmp/edits ]; do sleep 0.1; done
        line=$(head -n1 /tmp/edits) && sed -i 1d /tmp/edits
        [[ $line == FAIL ]] || { echo "$line" >"$2.new" && mv "$2.new" "$2"; }
        [[ $line != *FAIL ]]
      ''} --wait");
      services.gitDaemon = { enable = true; basePath = "/srv"; exportAll = true; };
      systemd.tmpfiles.rules = [ "d /srv 0755 root root" ];
      system.build.testSystems = pkgs.linkFarm "systems" {
        inherit base;
        lib = builtins.path { path = pkgs.path + "/lib"; name = "lib"; };
        apps = ../templates/host/apps.nix;
        nixos = ./guest/nixos.nix;
        # Builds an app that can really start: it prints its arguments, one on each line, and what it reads.
        greet = pkgs.writeShellScript "build-greet" ''
          PATH=${pkgs.coreutils}/bin; mkdir -p $out/bin
          cp ${pkgs.writeShellScript "greet" ''printf '%s\n' "$@"; ${pkgs.coreutils}/bin/cat; exit 7''} $out/bin/greet
        '';
        # With one package more, which the update must count.
        next = system "ln -s ${pkgs.writeText "nuxos-extra-2.0" ""} $out/extra";
        newkernel = system "cp --remove-destination $(readlink $out/kernel) $out/kernel";
        slowswitch = system "sed -i '2i PATH=${pkgs.coreutils}/bin; touch /run/switching; until [ -e /run/go-on ]; do sleep 0.1; done' $out/activate";
        badswitch = system "sed -i '2i echo activation broke >\\&2; exit 1' $out/activate";
      };
      environment.etc."nuxos-test/flake.nix".text = ''
        {
          inputs.nuxos.url = "git://localhost/nuxos.git?ref=release";
          outputs = { nuxos, ... }: { nixosConfigurations.nuxos = nuxos.nixos [ ./apps.nix ({ config, ... }: { system.build.toplevel = derivation {
            name = "${base.name}";
            system = "x86_64-linux";
            builder = builtins.appendContext "${withLock}" { "${withLock}".path = true; };
            args = [ nuxos.system ];
            lock = if builtins.pathExists ./flake.lock then builtins.readFile ./flake.lock else "";
            personal = builtins.seq (import ./personal.nix) (builtins.readFile ./personal.nix);
            apps = builtins.deepSeq (map (app: app.drvPath) config.environment.systemPackages) (builtins.readFile ./apps.nix);
          }; }) ]; };
        }
      '';
      virtualisation.additionalPaths = [ config.system.build.testSystems ];
    };
  testScript = { nodes, ... }: ''
    FARM = "${nodes.machine.system.build.testSystems}"
  '' + builtins.readFile ./update.py;
}
