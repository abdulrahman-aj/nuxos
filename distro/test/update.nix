# `nuxos update` as an ordinary user, against a NuxOS repository served inside the VM. It needs
# no network, so `nix flake check` runs it.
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
    in
    {
      imports = [ ../modules/nuxos/update.nix ];
      nix.settings = { experimental-features = [ "nix-command" "flakes" ]; substituters = lib.mkForce [ ]; };
      nix.enable = true; # off in test VMs, as is the next one
      system.switch.enable = true;
      boot.loader.grub.enable = false; # nothing to install it to
      services.flatpak.enable = true;
      services.fwupd.daemonSettings.TestDevices = true; # a webcam with firmware 1.2.2, and 1.2.4 for it
      xdg.portal = { enable = true; extraPortals = [ pkgs.xdg-desktop-portal-gtk ]; config.common.default = "*"; };
      users.users.tester = { isNormalUser = true; password = "nuxos-test"; extraGroups = [ "wheel" ]; };
      # Every sudo asks again, so a second one shows up as a second question.
      security.sudo.extraConfig = "Defaults timestamp_timeout=0";
      environment.systemPackages = with pkgs; [ expect git jq ];
      environment.etc."nuxos-test/update.exp".source = ./guest/update.exp;
      services.gitDaemon = { enable = true; basePath = "/srv"; exportAll = true; };
      systemd.tmpfiles.rules = [ "d /srv 0755 root root" ];
      system.build.testSystems = pkgs.linkFarm "systems" {
        inherit base;
        # With one package more, which the update must count.
        next = system "ln -s ${pkgs.writeText "nuxos-extra-2.0" ""} $out/extra";
        newkernel = system "cp --remove-destination $(readlink $out/kernel) $out/kernel";
        slowswitch = system "sed -i '2i PATH=${pkgs.coreutils}/bin; touch /run/switching; sleep 10' $out/activate";
        badswitch = system "sed -i '2i echo activation broke >\\&2; exit 1' $out/activate";
      };
      virtualisation.additionalPaths = [ config.system.build.testSystems ];
    };
  testScript = { nodes, ... }: ''
    FARM = "${nodes.machine.system.build.testSystems}"
  '' + builtins.readFile ./update.py;
}
