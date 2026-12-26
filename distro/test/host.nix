# templates/host/configuration.nix filled in the way the installer fills it, with
# a generic test machine's values, and its apps.nix.
# The test VM stands in for hardware-configuration.nix. WITHOUT names apps whose lines a user
# deleted from the list.
{ without ? [ ] }:
{ lib, ... }:
let
  values = {
    hostName = "nuxos-test";
    userName = "tester";
    fullName = "NuxOS Tester";
    timeZone = "Europe/Berlin";
    locale = "en_US.UTF-8";
    keyboardLayout = "us,de";
    keyboardOptions = "grp:alt_shift_toggle";
  };
  # Replace the quoted value on each `  name = "...";` line of the let block.
  fill = line:
    let m = builtins.match "(  ([A-Za-z]+) = )\"[^\"]*\"(;.*)" line;
    in if m != null && values ? ${builtins.elemAt m 1}
       then "${builtins.elemAt m 0}\"${values.${builtins.elemAt m 1}}\"${builtins.elemAt m 2}"
       else line;
  linesOf = file: lib.splitString "\n" (builtins.readFile file);
  apps = linesOf ../templates/host/apps.nix;
  deleted = line: lib.any (app: builtins.match "    ${app}( #.*)?" line != null) without;
  # The filled file sits in the store by itself, so its imports need full paths.
  text = builtins.replaceStrings [ "./apps.nix" "./personal.nix" ]
    [ "${builtins.toFile "apps.nix" (lib.concatStringsSep "\n" (lib.filter (line: !deleted line) apps))}" "${../templates/host/personal.nix}" ]
    (lib.concatMapStringsSep "\n" fill (linesOf ../templates/host/configuration.nix));
  missing = lib.filter (n: !lib.hasInfix "${n} = \"${values.${n}}\";" text) (lib.attrNames values);
in
assert lib.assertMsg (lib.count deleted apps == lib.length without) "not all in the template's list: ${toString without}";
assert lib.assertMsg (missing == [ ]) "template values not filled: ${toString missing}";
{
  imports = [ (builtins.toFile "configuration.nix" text) ];
  # Stands in for the installer, which sets the hash at install time (usermod -p in the
  # target). Test only: the password is "nuxos-test".
  users.users.${values.userName}.initialHashedPassword =
    "$6$nuxostest$ugU2cGKUbMzLI.x12Rv.zpSf9zctahQE5o75hMqGPdn.tk77PZ0DIuxZhpqrzWstqgF3d08LqK85jxzJUlQBW/";
}
