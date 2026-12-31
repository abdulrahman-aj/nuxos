---
name: nuxos
description: Manage this NuxOS computer itself. Install, remove or try apps, set up system services, update or roll back the OS, change system settings or edit Niri shortcuts. Exclude project dependencies, project flakes, dev shells and Compose services.
---

For project work, use the project's tools or dev shell, even for a missing command such as Compose. Skip `nuxos` entirely.

For the computer itself, prefer `nuxos` over `nix-env`, `nix profile` or `nixos-rebuild`. Check local usage with `nuxos --help` (stderr, exit 2).

- Install with `nuxos add NAME`, undo with `nuxos remove NAME`. For integrated setup such as Docker or Steam use `nuxos enable NAME` and `nuxos disable NAME`. Both pairs manage `/etc/nixos/apps.nix`.
- Try once with `nuxos run NAME [ARGS...]` or use `nuxos shell NAME...` temporarily.
- `nuxos edit` opens `/etc/nixos/personal.nix` and applies on save and exit. Use `nuxos apply` after separate edits. For time zones use `timedatectl set-timezone AREA/CITY`.
- `nuxos update` includes Flatpaks. `nuxos rollback` selects a previous system for restart or keeps an older boot-menu selection. It restores `/etc/nixos/flake.lock` but leaves your settings in `/etc/nixos`, Flatpaks and firmware alone.
- Give the user system-changing commands to run in a terminal without prefixing `nuxos` with `sudo`. Let them answer password and group prompts. Never collect passwords. Docker group access is root-equivalent.
- Inspect `~/.config/niri/config.kdl` first. Dux writes shortcuts in `~/.config/niri/dms/binds.kdl`. Prefer Dux Settings. Leave generated `/etc/nixos/flake.lock`, `/etc/nixos/hardware-configuration.nix` and defaults under `/etc/nuxos` alone.
