#!/usr/bin/env bash
# probe.sh CONTEXT: from whatever environment started this script, run the agents
# probe, a fresh `uv run --with numpy` and `npm install -g`, and write
# /tmp/nuxos/probe-CONTEXT.txt.
# The context is the variable under test, so nothing here repairs the environment.
ctx=$1
mkdir -p /tmp/nuxos
{
    /etc/nuxos-test/guest/agents.sh
    echo "UV_PYTHON_PREFERENCE=${UV_PYTHON_PREFERENCE-unset}"
    for f in /etc/uv/uv.toml "${XDG_CONFIG_HOME:-$HOME/.config}/uv/uv.toml"; do
        [ -e "$f" ] && echo "uv.toml present: $f"
    done
    # An empty Python install dir, so uv has no managed Python yet. Without the
    # preference, uv then falls back to nixpkgs' python3, whose NumPy import fails.
    # The archive is cached, so that only the first context downloads its 37 MB.
    dir=$(mktemp -d)
    cd "$dir" || exit 1
    UV_PYTHON_INSTALL_DIR=$dir/pythons UV_PYTHON_CACHE_DIR=$HOME/.cache/uv-python uv run --no-project --with numpy \
        python -c 'import numpy, sys; print("uv-numpy:", sys.executable, numpy.__version__)' 2>&1 | tail -3
    echo "uv-numpy: exit=${PIPESTATUS[0]}"
    npm install -g cowsay && cowsay ok
    echo "npm-global: exit=$?"
} >"/tmp/nuxos/probe-$ctx.txt" 2>&1
touch "/tmp/nuxos/probe-$ctx.done"
