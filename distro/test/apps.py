# The template's apps (templates/host), default apps and fonts (modules/nuxos/{apps,fonts}.nix),
# run by the desktop suite in its session. Each case is in guest/apps.sh; "own-default" comes
# last because it changes the image app.
for case, name in {
    "link": "an https link opens in the browser",
    "pdf": "a PDF opens in the browser",
    "image": "an image opens in the image viewer",
    "text": "a text file opens in the text editor",
    "video": "a video opens in the video player",
    "icons": "every launcher app with an icon shows it",
    "home-folders": "Downloads, Documents and Pictures exist",
    "terminal-font": "the terminal draws text and Nerd Font icons with the shipped font",
    "own-font": "the user's own monospace font wins",
    "web-fonts": "Firefox draws Japanese, Arabic and code in the right fonts",
    "neovim": "Neovim uses the system clipboard",
    "own-default": "the user's own default app wins",
}.items():
    check(f"apps: {name}", f"/etc/nuxos-test/guest/apps.sh {case}", timeout=150)
machine.execute("mkdir -p /tmp/apps && mv /tmp/apps-*.png /tmp/apps/")
machine.copy_from_machine("/tmp/apps", "shots")

open_launcher()
settle(1, "the launcher's opening animation")
shot("apps-launcher")
machine.send_key("esc")
