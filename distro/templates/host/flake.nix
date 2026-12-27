{
  # Written by the NuxOS installer. The installer also wrote configuration.nix, apps.nix, personal.nix
  # and hardware-configuration.nix next to this file, and pinned NuxOS in flake.lock.
  #   Update NuxOS:            nuxos update
  #   Undo a bad update:       nuxos rollback
  #   Add an app:              nuxos add NAME
  #   Change your settings:    nuxos edit
  inputs.nuxos.url = "@nuxosUrl@";
  inputs.nixpkgs.follows = "nuxos/nixpkgs";

  # The system is made of the files above. Modules from other flakes go between the brackets.
  outputs = { nuxos, ... }: nuxos.lib.host ./. [ ];
}
