# Just enough of NixOS for modules/nuxos/lookup.nix, which the VM of test/update.nix can evaluate without
# nixpkgs. The check `lookup` in flake.nix asks the real one. REMOVED names an app that a newer nixpkgs dropped,
# and GREET builds the only one that can start.
{ lib, removed, greet }: modules:
let
  package = name: derivation { inherit name; system = "x86_64-linux"; builder = "/bin/sh"; } // { meta.description = "The app ${name}"; };
  names = [ "firefox" "bazaar" "loupe" "papers" "celluloid" "gnome-text-editor" "gnome-calculator" "neovim" "fastfetch" "vlc" "ripgrep" "docker" "nobuild" "badswitch" "oldapp" ];
  pkgs = lib.genAttrs names (name: if name == removed then throw "${name} has been removed" else package name) // {
    inherit lib;
    greet = derivation { name = "greet"; system = "x86_64-linux"; builder = greet; } // { meta = { description = "The app greet"; mainProgram = "greet"; }; };
  };
  empty = default: lib.mkOption { inherit default; };
  nixos = { config, ... }: {
    options = {
      environment = { systemPackages = empty [ ]; shells = empty [ ]; };
      networking.firewall = lib.genAttrs [ "allowedTCPPorts" "allowedUDPPorts" "allowedTCPPortRanges" "allowedUDPPortRanges" ] (_: empty [ ]);
      systemd = { services = empty { }; sockets = empty { }; user = { services = empty { }; sockets = empty { }; }; };
      users = { users = empty { }; groups = lib.mkOption { default = { }; type = lib.types.attrsOf lib.types.attrs; }; };
      security.wrappers = empty { };
      services = { udev.packages = empty [ ]; printing.enable = empty true; openssh.enable = empty false; };
      boot.kernelModules = empty [ ];
      hardware.graphics.enable32Bit = empty false;
      virtualisation.docker.enable = lib.mkOption { default = false; description = "Docker. Users in the \"docker\" group can use it."; };
      virtualisation.incus.enable = lib.mkEnableOption "Incus. The incus group can use it. The incus-admin group can administer it";
      system.build = empty { };
    };
    config = lib.mkMerge [
      (lib.mkIf config.services.openssh.enable {
        networking.firewall.allowedTCPPorts = [ 22 ];
        systemd.services.sshd = { };
      })
      (lib.mkIf config.virtualisation.docker.enable {
        environment.systemPackages = [ pkgs.docker ];
        systemd.services.docker = { };
        users.groups.docker = { };
      })
      (lib.mkIf config.virtualisation.incus.enable {
        users.groups = { incus = { }; incus-admin = { }; };
      })
    ];
  };
in
lib.evalModules { modules = [ nixos { _module.args.pkgs = pkgs; } ] ++ modules; } // { inherit pkgs; }
