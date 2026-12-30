# Your apps, and what NixOS sets up for you. These commands change this file, and so can you:
#   nuxos add NAME       nuxos remove NAME       an app or another program, on a line of the list
#   nuxos enable NAME    nuxos disable NAME      something that needs more, such as docker or steam
{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    firefox
    bazaar # installs apps from Flathub
    loupe # images
    papers # PDFs
    celluloid # video and music
    gnome-text-editor
    gnome-calculator
    neovim
    fastfetch # shows the hardware and the version
  ];
}
