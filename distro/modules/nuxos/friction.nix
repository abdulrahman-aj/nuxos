# Friction removers: run what the internet hands you, as on a mainstream distro,
# without per-project Nix.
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
  # `#!/bin/bash` scripts and hardcoded paths such as /usr/bin/git.
  services.envfs.enable = lib.mkDefault true;
  environment.localBinInPath = true;
  # For a Node the user installs: `npm install -g` writes to ~/.local/bin, where nixpkgs' npm
  # would write to its own store path. ~/.npmrc overrides it.
  environment.etc.npmrc.text = "prefix = \${HOME}/.local\n";
  environment.sessionVariables.NPM_CONFIG_GLOBALCONFIG = "/etc/npmrc";
  # For a uv the user installs: its own CPython runs through nix-ld, but nixpkgs' Python
  # ignores nix-ld, so NumPy wheels on it can't find libstdc++. Never let uv pick that one.
  environment.sessionVariables.UV_PYTHON_PREFERENCE = "only-managed";
  # Shells find ~/.local/bin; user services and what Niri spawns get it here, after NixOS's
  # 50-systemd-path.conf, which sets PATH outright.
  environment.etc."environment.d/60-nuxos-path.conf".text = ''
    PATH=$HOME/.local/bin:$PATH
  '';
  # Without a ~/.bash_profile (a starter file, desktop.nix) the login shell that starts the
  # session never reads ~/.bashrc, so installers' PATH lines there never reach the desktop. Not
  # in /etc/profile: once an installer creates ~/.profile or ~/.bash_profile, that has to guess
  # whether the user's file reads ~/.bashrc itself.

  # Nix also needs git to fetch NuxOS's updates.
  environment.systemPackages = with pkgs; [ python3 git curl unzip ];

  # The packages' HTML manuals take 128 MB, nobody finds them in /run/current-system/sw/share/doc,
  # and one that fails to build stops the whole system. `man` and `info` stay.
  documentation.doc.enable = lib.mkDefault false;
}
