# Working on NuxOS

- **What belongs here.** NuxOS has one opinion: the Dux desktop, on Niri. Everything else is a minimal default or removes friction. Before you add something, ask whether it removes friction for everyone or is only taste. Taste belongs in a user's dotfiles or `/etc/nixos/personal.nix`.
- **Only the maintainer approves updates.** Once a version works on a machine that follows `testing`, run `nixos-version --configuration-revision` there. In GitHub Actions, run **Approve update** on `main` and paste that commit, even if `testing` has moved on. Never push to `testing`, `tested/*` tags or `release` by hand.
- **Real disks are off limits.** Test the installer on disk images only. Writing to a real disk or USB stick needs the owner's OK each time.
- **A busy computer looks like a broken NuxOS.** When a VM test times out, look at the computer's load before you look for a bug.
- **See a new check fail once.** Break what it guards, run it, and say in the pull request what it reported. Several checks here had passed without looking.
- **This repository is public,** with its history, issues, pull requests and CI logs. No names of private projects, people or computers.
- **Open work is in the GitHub issues.** File what you find and don't fix.
