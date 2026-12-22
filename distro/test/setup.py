# What README.md tells people to run, for the cases suite, and an agent from npm and one from its
# own installer, for the distro suite too. Nothing here sets PATH; that is the distro's job.


def home_setup():
    check("docs: nix profile add installs a tool", "nix profile add nixpkgs#ripgrep 2>&1 && rg --version")
    check("docs: the line for developers", "nix profile add nixpkgs#nodejs nixpkgs#gcc nixpkgs#gnumake 2>&1 && "
          "node --version && cc --version && make --version")
    check("setup: uv from nix profile", "nix profile add nixpkgs#uv 2>&1 && uv --version")


def agents_setup():
    vendors = "it installs what the vendor offers today; the checks that run the agents cover NuxOS's part"
    check("agents: npm install -g @openai/codex", "npm install -g @openai/codex 2>&1 && codex --version", unproven=vendors)
    check("agents: Claude Code's own installer", "curl -fsSL https://claude.ai/install.sh | bash && claude --version", unproven=vendors)
