#!/bin/sh
# Touchbar Claude status line chain: when you already had a status line (yours, or one an app such
# as Orca set), install.sh puts this in front of it. It hands the same input to Touchbar Claude's
# status line (which saves plan usage and context for the Touch Bar and prints nothing), then to
# the one you had, saved in statusline-previous.cmd. What yours prints is what Claude Code shows.
dir="$HOME/.claude/claudebar"
input=$(cat)
printf '%s' "$input" | "$dir/claudebar-statusline.sh" >/dev/null 2>&1
[ -f "$dir/statusline-previous.cmd" ] || exit 0
printf '%s' "$input" | sh -c "$(cat "$dir/statusline-previous.cmd")"
