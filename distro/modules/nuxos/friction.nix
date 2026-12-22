# Friction removers: run what the internet hands you, as on a mainstream distro,
# without per-project Nix. Each fixed a failure measured in the prototype.
{ lib, pkgs, ... }:
{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Prebuilt binaries and wheels: the AppImage FHS library set (X11, GTK, GL, audio,
  # libstdc++, zlib, ...) behind nix-ld, AppImages by double click, and Flatpak.
  programs.nix-ld = {
    enable = true;
    libraries = with pkgs.appimageTools.defaultFhsEnvArgs; targetPkgs pkgs ++ multiPkgs pkgs;
  };
  programs.appimage = { enable = lib.mkDefault true; binfmt = true; };
  services.flatpak.enable = lib.mkDefault true;
  # Flatpak adds this remote itself, without the network, the first time root or someone
  # logged in at the machine uses it. Until then a login without a seat, such as SSH, sees
  # no remote. The file is a copy of https://dl.flathub.org/repo/flathub.flatpakrepo, because
  # fetching it by hash would break every build once Flathub changes it.
  environment.etc."flatpak/remotes.d/flathub.flatpakrepo".source = ./flathub.flatpakrepo;
  # `#!/bin/bash` scripts and hardcoded paths such as /usr/bin/gh.
  services.envfs.enable = lib.mkDefault true;
  # Shells, launcher apps and Niri spawns find ~/.local/bin.
  environment.localBinInPath = true;
  # `npm install -g` writes to ~/.local/bin: nixpkgs' npm would write to its own store path.
  # The module points npm at its npmrc in login shells only; services need the variable too.
  programs.npm = { enable = lib.mkDefault true; npmrc = "prefix = \${HOME}/.local"; };
  environment.sessionVariables.NPM_CONFIG_GLOBALCONFIG = "/etc/npmrc";
  # On NixOS mise compiles Node, Python and Ruby from source by default, but nix-ld runs its
  # prebuilt ones. A system config file reaches every context, and the user's config wins.
  environment.etc."mise/conf.d/nuxos.toml".text = "settings.all_compile = false\n";
  # uv's managed CPython runs through nix-ld; nixpkgs' Python ignores nix-ld, so
  # NumPy wheels on it can't find libstdc++. Never let uv pick nixpkgs' Python.
  environment.sessionVariables.UV_PYTHON_PREFERENCE = "only-managed";
  # Tools in ~/.local/bin and tools installed with mise resolve by name everywhere, as on a
  # distro that packages them: in login and interactive shells (extraInit, as localBinInPath
  # does) and in user services (environment.d, after NixOS's 50-systemd-path.conf, which sets
  # PATH outright). Shims rather than `mise activate`, which needs a prompt hook that scripts
  # never run.
  environment.extraInit = ''
    export PATH="$HOME/.local/share/mise/shims:$PATH"
  '';
  environment.etc."environment.d/60-nuxos-path.conf".text = ''
    PATH=$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH
  '';
  # Arch's skel ~/.bash_profile, which NixOS doesn't ship, goes into /etc/nuxos/skel
  # (desktop.nix): without it the login shell that starts the session never reads
  # ~/.bashrc, so PATH edits there (mise shims, installers' lines) never reach the desktop.

  programs.neovim.enable = true; # installed, not the default editor: that's the user's choice
  environment.systemPackages = with pkgs; [
    mise uv python3 # agents and runtimes come from mise and uv, not Nix
    git gh curl unzip
    gcc gnumake # rustup's cargo needs a `cc` linker (Arch has base-devel)
    bubblewrap socat # Claude Code's sandbox tools
  ];
}
