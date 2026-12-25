#!/usr/bin/env bash
# friction.sh: use what friction.nix sets up, in the environment that this script was started from.
# That environment is what the check is about, so nothing here repairs it.
set -ex
foreign-program # test/distro.nix
script=$(mktemp)
printf '#!/bin/bash\n/usr/bin/git --version\n' >"$script"
chmod +x "$script"
"$script"
# npm must put the command where the user may write, and PATH must have it.
cd "$(mktemp -d)"
echo '{ "name": "nuxos-tool", "version": "1.0.0", "bin": "tool" }' >package.json
printf '#!/bin/sh\necho nuxos-tool runs\n' >tool
npm install -g .
nuxos-tool
npm uninstall -g nuxos-tool
[[ $UV_PYTHON_PREFERENCE == only-managed ]]
