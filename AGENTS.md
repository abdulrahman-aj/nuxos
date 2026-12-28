# Working on NuxOS

- **What belongs here.** NuxOS has one opinion: Niri with Dux. Everything else is a minimal default or removes friction. Before you add something, ask whether it removes friction for everyone or is only taste. Taste belongs in a user's dotfiles or `/etc/nixos/personal.nix`.
- **Merging to `main` publishes.** Within a week the weekly job moves `release` to it, and installed machines update from there. Never push to `release` by hand.
- **Real disks are off limits.** Test the installer on disk images only. Writing to a real disk or USB stick needs the owner's OK each time.
- **A busy computer looks like a broken NuxOS.** When a VM test times out, look at the computer's load before you look for a bug.
- **See a new check fail once.** Break what it guards, run it, and say in the pull request what it reported. Several checks here had passed without looking.
- **This repository is public,** with its history, issues, pull requests and CI logs. No names of private projects, people or computers.
- **Open work is in the GitHub issues.** File what you find and don't fix.
