#!/usr/bin/env bash
# The arch-niri-dux fc-match probes (tools/verification/probes/desktop.py fonts()).
fail=0
while IFS='|' read -r pattern expected; do
    actual=$(fc-match -f '%{family}' "$pattern")
    mark=ok; [[ $actual == "$expected" ]] || { mark=MISMATCH; fail=1; }
    printf '%-34s %-22s -> %s [%s]\n' "$pattern" "$expected" "$actual" "$mark"
done <<'TABLE'
sans-serif|Noto Sans
system-ui|Noto Sans
sans\-serif|Noto Sans
system\-ui|Adwaita Sans
sans-serif:lang=ar|Noto Naskh Arabic
sans-serif:charset=0628|Noto Naskh Arabic
Arial:charset=0627|Noto Naskh Arabic
sans-serif:lang=ur:charset=0679|Noto Nastaliq Urdu
Arial:charset=0041|Liberation Sans
sans-serif:charset=0041|Noto Sans
sans-serif:lang=ja|Noto Sans CJK JP
sans-serif:lang=zh-cn|Noto Sans CJK SC
sans-serif:lang=zh-tw|Noto Sans CJK TC
sans-serif:lang=ko|Noto Sans CJK KR
TABLE
exit $fail
