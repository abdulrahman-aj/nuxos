#!/usr/bin/env bash
# bare-names.sh CTX: in a context started after the installers ran, resolve tools by bare name.
mkdir -p /tmp/nuxos
for t in bun rustc cargo; do printf '%s\t%s\n' "$t" "$(command -v "$t" || echo missing)"; done >"/tmp/nuxos/bare-$1.txt"
