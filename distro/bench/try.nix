# What `make try` adds to the host template: the password the installer would set, and the VM.
{ lib, pkgs, ... }: {
  users.users.nuxos.initialPassword = "nuxos";
  virtualisation.vmVariant = {
    virtualisation = {
      memorySize = 2048; # try.sh raises it to what the host has free
      cores = 4;
      diskSize = 40960; # sparse
      writableStoreUseTmpfs = false; # apps added with `nix profile` stay
      qemu.package = lib.mkForce pkgs.qemu_kvm; # the default one has no window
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
  };
}
