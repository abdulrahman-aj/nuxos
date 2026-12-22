#!/usr/bin/env bash
# fc-match against a table: arch-niri-dux's probes, then CJK, Arabic, icons and emoji for each
# generic family.
fail=0
while IFS='|' read -r pattern expected; do
    actual=$(fc-match -f '%{family[0]}' "$pattern")
    mark=ok; [[ $actual == "$expected" ]] || { mark=MISMATCH; fail=1; }
    printf '%-34s %-22s -> %s [%s]\n' "$pattern" "$expected" "$actual" "$mark"
done <<'TABLE'
sans-serif|Noto Sans
system-ui|Noto Sans
serif|Noto Serif
monospace|JetBrainsMono Nerd Font
ui\-monospace|JetBrainsMono Nerd Font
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
sans-serif:charset=76f4|Noto Sans CJK JP
sans-serif:charset=3042|Noto Sans CJK JP
serif:lang=ja|Noto Serif CJK JP
serif:lang=zh-cn|Noto Serif CJK SC
serif:lang=zh-tw|Noto Serif CJK TC
serif:lang=ko|Noto Serif CJK KR
serif:charset=76f4|Noto Serif CJK JP
serif:charset=3042|Noto Serif CJK JP
monospace:lang=ja|Noto Sans Mono CJK JP
monospace:lang=zh-cn|Noto Sans Mono CJK SC
monospace:lang=zh-tw|Noto Sans Mono CJK TC
monospace:lang=ko|Noto Sans Mono CJK KR
monospace:charset=76f4|Noto Sans Mono CJK JP
monospace:charset=3042|Noto Sans Mono CJK JP
monospace:charset=0041|JetBrainsMono Nerd Font
monospace:charset=f09b|JetBrainsMono Nerd Font
monospace:charset=0645|Noto Naskh Arabic
serif:charset=0645|Noto Naskh Arabic
serif:lang=ar|Noto Naskh Arabic
monospace:lang=ar|Noto Naskh Arabic
monospace:lang=ur:charset=0679|Noto Nastaliq Urdu
emoji|Noto Color Emoji
sans-serif:lang=und-zsye|Noto Color Emoji
monospace:lang=und-zsye|Noto Color Emoji
No Such Font|Noto Sans
No Such Font:charset=76f4|Noto Sans CJK JP
:charset=76f4|Noto Sans CJK JP
:charset=0645|Noto Naskh Arabic
Arial|Liberation Sans
Arial:lang=ja:charset=76f4|Noto Sans CJK JP
TABLE
# How Chromium and Electron apps look for a letter the page's font lacks: the first font in this
# list that has it. Both of these have the Arabic ones.
first=$(fc-match -s -f '%{family[0]}\n' ':lang=en-us:scalable=true' | grep -m1 -xE 'Noto Naskh Arabic|DejaVu Sans')
echo "Chromium's Arabic: $first"
[[ $first == "Noto Naskh Arabic" ]] || fail=1
exit $fail
