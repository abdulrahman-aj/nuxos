# What `make try` adds to the host template: the password the installer would set, and the VM.
{ config, lib, modulesPath, pkgs, ... }: {
  # Not vmVariant, because the VM rebuilds itself from its /etc/nixos.
  imports = [ (modulesPath + "/virtualisation/qemu-vm.nix") ];
  users.users.nuxos.initialPassword = "nuxos";
  virtualisation = {
    memorySize = 2048; # try.sh raises it to what the host has free
    cores = 4;
    diskSize = 40960; # sparse
    writableStoreUseTmpfs = false; # what the VM adds to the store stays
    qemu.package = lib.mkForce pkgs.qemu_kvm; # the default one has no window
    # On the host, so that `make try` builds and starts the system that these files describe.
    sharedDirectories.nixos = { source = ''"$TRY_NIXOS"''; target = "/etc/nixos"; writable = true; };
    sharedDirectories.nuxos = { source = ''"$TRY_NUXOS"''; target = "/nuxos"; };
  };
  # QEMU starts the kernel itself.
  boot.loader = {
    systemd-boot.enable = false;
    external = { enable = true; installHook = lib.getExe' pkgs.coreutils "true"; };
  };
  # The `nuxos` command wants the running system to be the installed one.
  systemd.services.try-profile = {
    wantedBy = [ "multi-user.target" ];
    before = [ "display-manager.service" ];
    restartIfChanged = false;
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = "${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system --set $(readlink -f /run/booted-system)";
  };
  # A cleanup of the store, which NuxOS runs every week, also hides what only the host uses. The VM's next
  # system may need that, and then lacks an app or hangs. So each start removes the marks (whiteouts) that hide it.
  boot.initrd.systemd = {
    extraBin.find = lib.getExe pkgs.findutils;
    services.try-unhide = {
      wantedBy = [ "sysroot-nix-store.mount" ];
      before = [ "sysroot-nix-store.mount" ];
      after = [ "rw-sysroot-nix-store.service" ];
      unitConfig = { DefaultDependencies = false; RequiresMountsFor = "/sysroot/nix/.rw-store"; };
      serviceConfig = { Type = "oneshot"; RemainAfterExit = true; }; # once: not when the store is in use
      # The whole search can take 5 seconds, so only when the top has a mark, as after every cleanup.
      script = ''
        cd /sysroot/nix/.rw-store/upper
        [ -z "$(find . -maxdepth 1 -type c -print -quit)" ] || find . -type c -delete
      '';
    };
  };
  systemd.targets.suspend.enable = false; # QEMU's GPU forgets the screen, which stays black
  services.spice-vdagentd.enable = true;
  # In the user manager, because the agent only serves the session on the screen.
  systemd.user.services.try-clipboard = {
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig.ExecStart = lib.getExe (pkgs.writeShellApplication {
      name = "try-clipboard";
      runtimeInputs = with pkgs; [ spice-vdagent wl-clipboard xclip clipnotify ];
      text = builtins.readFile ./try-clipboard.sh;
    });
  };
}
