#!/usr/bin/env bash
# cases.sh CONTEXT: run the experiment cases in whatever environment launched
# this script, and write one TSV row per case to /tmp/nuxos/CONTEXT.tsv.
# The launch context (the Dux launcher) is the variable under test, so this script must not
# repair PATH or other environment itself.
set -u
ctx=$1
out=/tmp/nuxos/$ctx
mkdir -p "$out"
tsv=/tmp/nuxos/$ctx.tsv
: >"$tsv"
cache=$HOME/nuxos-cache
mkdir -p "$cache"
cd "$HOME" || exit 1

{
    echo "PATH=$PATH"
    echo "SHELL=${SHELL:-} ppid_comm=$(cat /proc/$PPID/comm)"
    env | sort
} >"$out/env.txt"

run_case() {
    local name=$1 limit=$2
    shift 2
    local start=$SECONDS status
    timeout "$limit" bash -o pipefail -c "$*" >"$out/$name.log" 2>&1
    status=$?
    local last
    last=$(grep -v '^\s*$' "$out/$name.log" | tail -1 | tr '\t' ' ' | cut -c1-160)
    printf '%s\t%s\t%s\t%s\n' "$name" "$status" "$((SECONDS - start))" "$last" >>"$tsv"
}

# Side by side, because most of the time goes to downloads. The cases in one group run in
# order: they need the one before, or write the same files.
{
    # Agent CLIs by name, as a launcher or script would call them.
    for agent in claude codex; do
        run_case "agent-$agent" 120 "command -v $agent; $agent --version"
    done
    run_case make-hello 120 "
        d=\$(mktemp -d) && cd \$d && echo 'int puts(const char *); int main(void) { return puts(\"made\") < 0; }' >hello.c && make hello && ./hello"
    run_case script-bin-bash 120 "
        mkdir -p ~/.local/bin && printf '#!/bin/bash\necho bin-bash-ok\n' >~/.local/bin/nuxos-binbash && chmod +x ~/.local/bin/nuxos-binbash
        nuxos-binbash"
    run_case script-usr-bin-git 120 "
        s=\$(mktemp) && printf '#!/usr/bin/env bash\n/usr/bin/git --version\n' >\$s && chmod +x \$s && \$s"
    run_case vendor-tarball-node 600 "
        d=$cache/node-v22.12.0-linux-x64
        [ -d \$d ] || curl -fsSL https://nodejs.org/dist/v22.12.0/node-v22.12.0-linux-x64.tar.xz | tar -xJ -C $cache
        file -L \$d/bin/node | grep -o 'interpreter [^,]*'; \$d/bin/node --version"
    run_case appimage-nvim 600 "
        f=$cache/nvim.appimage
        [ -x \$f ] || { curl -fsSL -o \$f.part https://github.com/neovim/neovim/releases/download/v0.11.5/nvim-linux-x86_64.appimage && chmod +x \$f.part && mv \$f.part \$f; }
        \$f --version | grep -m1 NVIM"
} &
{
    run_case uv-numpy-scipy 600 \
        "uv run --no-project --with numpy --with scipy python -c 'import numpy, scipy, sys; print(sys.executable, numpy.__version__, scipy.__version__)'"
    run_case uv-torch-cpu 900 \
        "uv run --no-project --default-index https://download.pytorch.org/whl/cpu --with torch python -c 'import torch; print(torch.__version__, float(torch.ones(3).sum()))'"
    # The workaround path for venv-pip-numpy: a uv-made venv on uv's managed Python.
    run_case uv-venv-pip-numpy 600 \
        "d=\$(mktemp -d) && uv venv -q \$d/v && uv pip install -q -p \$d/v/bin/python numpy && \$d/v/bin/python -c 'import numpy, sys; print(sys.executable, numpy.__version__)'"
} &
run_case venv-pip-numpy 600 \
    "d=\$(mktemp -d) && python3 -m venv \$d/v && \$d/v/bin/pip install -q numpy && \$d/v/bin/python -c 'import numpy; print(numpy.__version__)'" &
{
    run_case curl-bun-install 600 "curl -fsSL https://bun.sh/install | bash"
    run_case bun-run 120 "command -v bun || echo 'bun not on PATH, using ~/.bun/bin'; ~/.bun/bin/bun --version"
    run_case curl-rustup-install 600 "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal"
    run_case rustc-run 120 "command -v rustc || echo 'rustc not on PATH, using ~/.cargo/bin'; ~/.cargo/bin/rustc --version"
    run_case cargo-build-hello 120 "
        d=\$(mktemp -d) && ~/.cargo/bin/cargo new -q \$d/hello && cd \$d/hello && ~/.cargo/bin/cargo run -q"
} &
{
    run_case flatpak-install 2700 "
        flatpak install -y --noninteractive --or-update flathub com.github.tchx84.Flatseal"
    # Its first start reads the runtime just written, which took over a minute on a busy disk.
    run_case flatpak-launch 240 "
        flatpak run com.github.tchx84.Flatseal >$out/flatseal.log 2>&1 &
        export NIRI_SOCKET=\${NIRI_SOCKET:-\$(ls /run/user/\$(id -u)/niri.*.sock | head -1)}
        /etc/nuxos-test/guest/wait-window 'Flatseal' 180 && niri msg action close-window --id \$(niri msg -j windows | jq '.[] | select(.app_id|test(\"Flatseal\")) | .id')"
} &
wait

touch "/tmp/nuxos/$ctx.done"
