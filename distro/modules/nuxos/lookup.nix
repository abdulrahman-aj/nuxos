# What `nuxos add`, `enable`, `disable` and `update` ask about names. nuxos.sh applies it to a host's
# system with `nix eval`. NuxOS has no list of programs: all of this comes from nixpkgs itself.
system:
let
  inherit (system) pkgs options config;
  inherit (pkgs) lib;
  path = lib.splitString ".";
  last = name: lib.last (path name);
  # false instead of an error that Nix can catch, such as for a removed option
  try = value: let tried = builtins.tryEval value; in tried.success && tried.value;

  package = name: lib.attrByPath (path name) null pkgs;
  isPackage = name: lib.isDerivation (package name);
  isCollection = name: let set = package name; in lib.isAttrs set
    && (set ? recurseForDerivations || lib.any (item: try (lib.isDerivation item)) (builtins.attrValues set));

  # A setting is an option that ends in `.enable`, named here without that.
  option = name: lib.attrByPath (path name ++ [ "enable" ]) null options;
  isSetting = name: try (lib.isOption (option name));
  isOn = name: try (lib.getAttrFromPath (path name ++ [ "enable" ]) config);
  settingsNamed = name: builtins.filter isSetting
    (if lib.hasInfix "." name then [ name ] else map (group: "${group}.${name}") [ "programs" "services" "virtualisation" ]);
  allSettings =
    let
      walk = prefix: set: lib.concatMap (name:
        let found = builtins.tryEval (visit (prefix ++ [ name ]) set.${name});
        in lib.optionals found.success found.value) (builtins.attrNames set);
      visit = at: value:
        if lib.isOption value then lib.optional (lib.last at == "enable" && value.visible or true != false) (lib.concatStringsSep "." (lib.init at))
        else lib.optionals (lib.isAttrs value) (walk at value);
    in
    walk [ ] (removeAttrs options [ "_module" ]);

  # The shortest of NAMES that contain NAME, or else those that are two typos away.
  similar = names: name:
    let
      containing = builtins.filter (other: lib.hasInfix (lib.toLower name) (lib.toLower other)) names;
      near = builtins.filter (other: lib.strings.levenshteinAtMost 2 name (last other)) names;
      # In its last part first: `ssh` means services.openssh, not an option of something with SSH.
      rank = other: (if lib.hasInfix (lib.toLower name) (lib.toLower (last other)) then 0 else 1000) + builtins.stringLength other;
    in
    lib.take 6 (lib.sortOn rank (if containing != [ ] then containing else near));

  # What a setting brings, as the system with it minus the system without it.
  brings = name:
    let
      facts = on:
        let
          extended = system.extendModules { modules = [ (lib.setAttrByPath (path name ++ [ "enable" ]) (lib.mkForce on)) ]; };
          c = extended.config;
          groups = extended.options.users.groups;
          names = lib.concatMap builtins.attrNames;
          ports = kind: map toString c.networking.firewall."allowed${kind}Ports"
            ++ map (range: "${toString range.from}-${toString range.to}") c.networking.firewall."allowed${kind}PortRanges";
        in
        {
          "open TCP ports" = ports "TCP";
          "open UDP ports" = ports "UDP";
          "services" = names (with c.systemd; [ services sockets user.services user.sockets ]);
          # Merge each definition separately to resolve mkIf on individual groups. A members
          # line can keep the same group around even with the setting off.
          "groups" = names (map (def: removeAttrs (groups.type.merge groups.loc [ def ]) (builtins.attrNames c.users.users))
            groups.definitionsWithLocations);
          "programs with extra rights" = names [ c.security.wrappers ];
          "rules for devices" = map lib.getName c.services.udev.packages;
          "kernel modules" = c.boot.kernelModules;
          "graphics" = lib.optional c.hardware.graphics.enable32Bit "32-bit";
          "login shells" = map baseNameOf c.environment.shells;
          "programs" = map lib.getName c.environment.systemPackages;
        };
      off = facts false;
      times = item: lib.count (other: other == item);
    in
    # By count, because a package can be in the list already.
    lib.filterAttrs (_: items: items != [ ]) (lib.mapAttrs (kind: items:
      builtins.filter (item: times item items > times item off.${kind}) (lib.unique items)) (facts true));
  # Ports first, then the rest by name.
  show = changes: map (kind: "  ${kind}: ${lib.concatStringsSep ", " changes.${kind}}")
    (lib.sortOn (kind: if lib.hasPrefix "open" kind then "" else kind) (builtins.attrNames changes));

  # Whether the system already has the program that the package NAME is.
  isThere = programs: name: try (isPackage name) && lib.elem (lib.getName (package name)) programs;
  installed = map lib.getName config.environment.systemPackages;

  stop = text: { inherit text; ok = false; };
  enableCommand = name: "  nuxos enable ${if lib.length (settingsNamed (last name)) == 1 then last name else name}";
  missing = name:
    let
      settings = settingsNamed name;
      others = similar (lib.remove name (builtins.attrNames pkgs)) name;
      search = "Search: https://search.nixos.org/packages?channel=unstable&query=${name}";
    in
    if isCollection name then [ "${name} is a collection. To name one of its packages, write ${name}.NAME" search ] else
    [ "nixpkgs has no package called ${name}." ] ++
      (if settings != [ ] then [ "NixOS has a setting with that name:" ] ++ map enableCommand settings
      else lib.optional (others != [ ]) "Similar: ${lib.concatStringsSep "  " others}"
        ++ [ search ]);
in
rec {
  # What Tab offers after `enable`: also the short names that it takes.
  settings = allSettings ++ lib.unique (map last (builtins.filter (name: builtins.match "(programs|services|virtualisation)[.][^.]+" name != null) allSettings));

  # What to build for `nuxos shell` and `nuxos run`, or why that can't start.
  shell = names:
    let wrong = map (lib.removePrefix "pkgs.") (builtins.filter (name: !isPackage name) names);
    in if wrong != [ ] then stop (lib.concatMap missing wrong) else {
      ok = true;
      text = [ ];
      build = map (name: let p = package name; in "${p.drvPath}^${if p.outputSpecified or false then p.outputName else lib.concatStringsSep "," p.meta.outputsToInstall or [ p.outputName ]}") names;
    };
  run = name:
    let found = shell [ name ];
    in if !found.ok then found
    else if (package name) ? meta.mainProgram then found // { program = lib.getExe (package name); }
    else stop [ "${name} doesn't say which of its programs is the main one. To use them: nuxos shell ${name}" ];

  add = names:
    let
      each = map addOne names;
      stopped = builtins.filter (one: !one.ok) each;
    in
    { ok = stopped == [ ]; text = lib.concatMap (one: one.text) (if stopped != [ ] then stopped else each); };

  # A removed or insecure package ends the evaluation with Nix's own reason.
  addOne = asked:
    let
      name = lib.removePrefix "pkgs." asked;
      # A setting that is on doesn't matter: `add wireshark` then brings the graphical version.
      settings = builtins.filter (setting: !isOn setting) (lib.optionals (!lib.hasInfix "." asked) (settingsNamed name));
      changes = lib.genAttrs settings (setting:
        let all = removeAttrs (brings setting) [ "programs" ];
        in if try (builtins.deepSeq all true) then all else { unknown = [ "NixOS can't tell before other settings are there" ]; });
      more = builtins.filter (setting: changes.${setting} != { }) settings;
      inherit (package name) meta;
    in
    if !isPackage name then stop (missing name)
    else if more != [ ] then stop (lib.concatMap (setting:
      [ "The program alone lacks what NixOS's setting ${setting}.enable brings:" ] ++ show changes.${setting}) more
      ++ [ "To set it up:" ] ++ map enableCommand more ++ [ "To add only the program:" "  nuxos add pkgs.${name}" ])
    else builtins.seq (package name).drvPath {
      ok = true;
      text = [ "${name}: ${meta.description or "no description"}" ]
        ++ lib.optional (meta ? mainProgram) "  starts with: ${meta.mainProgram}"
        ++ lib.optional (isThere installed name) "  The system has it already. This adds another copy, which may be the one that starts.";
    };

  enable = name:
    let
      found = settingsNamed name;
      others = similar allSettings name;
      setting = lib.head found;
      changes = brings setting;
      bare = last setting;
      on = isOn setting;
      # A group to join must also be named in the setting's description.
      description = lib.replaceStrings [ "\n" "e.g. " "{command}" ] [ " " "such as " "" ] (let text = (option setting).description or ""; in text.text or text);
      sentence = group: lib.findFirst (part: builtins.match ".*(^|[^a-z])(${group}[^a-z]{1,3}group|groups? [^a-z]?${group}([^a-z-]|$)).*" part != null)
        null (lib.splitString ". " description);
      groups = lib.genAttrs (builtins.filter (group: sentence group != null) (changes.groups or [ ]))
        (group: { says = sentence group; members = config.users.groups.${group}.members or [ ]; });
    in
    if found == [ ] then stop ([ "NixOS has no setting called ${name}.${lib.optionalString (others != [ ]) " Similar:"}" ] ++ map (other: "  nuxos enable ${other}") others
      ++ lib.optional (try (isPackage name)) "To add the program: nuxos add ${name}")
    else if lib.length found > 1 then stop ([ "NixOS has several settings called ${name}:" ] ++ map (other: "  nuxos enable ${other}") found)
    else {
      ok = true;
      inherit setting on groups;
      package = if !on && isThere (changes.programs or [ ]) bare then bare else ""; # its own line would be a second copy
      text = if on then [ "${setting}.enable is already on." ] else
        [ "Adds: ${setting}.enable = true;" ] ++ lib.optional (changes != { }) "Brings:" ++ show changes
        ++ lib.optional (!(changes ? programs) && try (isPackage bare) && !isThere installed bare)
          "It adds no program. For that: nuxos add ${bare}"
        ++ [ "More: https://wiki.nixos.org/w/index.php?search=${bare}" ];
    };

  # For a name that has no line in apps.nix.
  disable = name:
    let
      found = if isSetting name then [ name ] else builtins.filter (setting: last setting == name) allSettings;
      on = builtins.filter isOn found;
      off = setting: "  ${setting}.enable = ${if (option setting).highestPrio > 100 then "false" else "lib.mkForce false"};";
    in
    stop (if on != [ ] then [ "This is on, but not because of a line that `nuxos enable` wrote. To turn it off, run `nuxos edit` and add:" ] ++ map off on
    else if found != [ ] then map (setting: "${setting}.enable is already off.") found
    else [ "NixOS has no setting called ${name}." ]);

  # The packages that no longer evaluate: removed, insecure or renamed.
  broken = builtins.filter (name: !try (isPackage name && builtins.seq (package name).drvPath true));
}
