#!/bin/sh
# Builds Touchbar Claude, installs the Claude Code hooks, and (optionally) starts it at login.
#   ./install.sh            build + hooks + launch (+ the Orca plugin, when Orca is installed)
#   ./install.sh --login    also start Touchbar Claude automatically when you log in
#   ./install.sh --orca     only (re)install the Orca plugin
#   ./install.sh --uninstall
set -e
cd "$(dirname "$0")"
HOOK_DIR="$HOME/.claude/claudebar"
SETTINGS="$HOME/.claude/settings.json"
AGENT="$HOME/Library/LaunchAgents/com.touchbarclaude.app.plist"
# The Touchbar Claude plugin for Orca lives in its own repository (it's listed in Orca's plugin
# directory). TOUCHBAR_ORCA_PLUGIN=/path/to/a/checkout installs a local copy instead, for working on it.
PLUGIN_SOURCE="${TOUCHBAR_ORCA_PLUGIN:-keltuo/touchbar-claude-orca}"
CATALOG_KEY="keltuo.touchbar-claude"   # installed from GitHub / the plugin directory
LOCAL_KEY="local.touchbar-claude"      # installed from a folder

# The `orca` command line tool, when Orca (https://github.com/stablyai/orca) is installed. Another
# tool can be called `orca` too (Plotly's image exporter, say), so it must know `plugin install`.
orca_cli() {
  for c in "$(command -v orca 2>/dev/null)" \
           /Applications/Orca.app/Contents/Resources/bin/orca \
           "$HOME/Applications/Orca.app/Contents/Resources/bin/orca"; do
    if [ -n "$c" ] && [ -x "$c" ] && "$c" plugin install --help >/dev/null 2>&1; then
      echo "$c"
      return 0
    fi
  done
  return 1
}

# The fingerprint Orca wants for --approve, from a refused install/update (empty if none).
approval_fingerprint() {
  python3 -c '
import json, re, sys
raw = sys.stdin.read()
try:
    data = json.loads(raw)
except Exception:
    data = None
def find(o):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == "fingerprint" and isinstance(v, str): return v
            r = find(v)
            if r: return r
    elif isinstance(o, list):
        for v in o:
            r = find(v)
            if r: return r
    return None
fp = find(data) if data is not None else None
if not fp:
    m = re.search(r"--approve[ =]+([A-Za-z0-9_.:-]+)", raw)
    fp = m.group(1) if m else ""
print(fp)
' 2>/dev/null
}

# Runs `orca plugin install|update <target>`. Code plugins need approval: this shows what the plugin
# gets and approves only when you say yes.
orca_with_approval() {
  verb=$1; target=$2
  out=$("$ORCA" plugin "$verb" "$target" --json 2>&1) && { echo "Orca plugin ${verb}ed."; return 0; }
  fp=$(printf '%s' "$out" | approval_fingerprint)
  if [ -z "$fp" ]; then
    echo "Couldn't $verb the Orca plugin:"; printf '%s\n' "$out"
    echo "If Orca says plugins are off: Orca → Settings → Plugins → Turn on plugins, then run ./install.sh --orca"
    return 0
  fi
  echo
  echo "The Touchbar Claude plugin for Orca asks for:"
  echo "  - running its own code in Orca (a small Node worker; source: github.com/keltuo/touchbar-claude-orca)"
  echo "  - agent:read, workspace:read     to see what your agents are doing and in which workspace"
  echo "  - workspace:write                to jump to an agent's terminal when you tap the Touch Bar"
  echo "  - terminal:read                  to read the choices of a permission prompt on its screen"
  echo "  - terminal:send                  to type the slash command or the choice you tap"
  echo "  - settings:own                   its own settings in Orca → Settings → Plugins"
  printf "Allow it? [y/N] "
  read -r yes </dev/tty || yes=""
  case "$yes" in
    y|Y|yes) "$ORCA" plugin "$verb" "$target" --approve "$fp" >/dev/null && echo "Orca plugin ${verb}ed." \
               || echo "Orca refused it; try: $ORCA plugin $verb \"$target\"" ;;
    *) echo "Skipped. Do it later with: ./install.sh --orca" ;;
  esac
}

# Installs the plugin into Orca, or updates it. Never two copies: both would write the same state file.
install_orca_plugin() {
  ORCA=$(orca_cli) || true
  [ -n "$ORCA" ] || { echo "Orca not found: skipping the Orca plugin."; return 0; }
  installed=$("$ORCA" plugin list --json 2>/dev/null || true)
  has() { printf '%s' "$installed" | grep -q "\"$1\""; }
  if [ -d "$PLUGIN_SOURCE" ]; then
    has "$CATALOG_KEY" && "$ORCA" plugin uninstall "$CATALOG_KEY" >/dev/null 2>&1 || true
    has "$LOCAL_KEY" && "$ORCA" plugin uninstall "$LOCAL_KEY" >/dev/null 2>&1 || true   # picks up the new files
    orca_with_approval install "$(cd "$PLUGIN_SOURCE" && pwd)"
    return 0
  fi
  has "$LOCAL_KEY" && "$ORCA" plugin uninstall "$LOCAL_KEY" >/dev/null 2>&1 || true
  if has "$CATALOG_KEY"; then
    orca_with_approval update "$CATALOG_KEY"
  else
    orca_with_approval install "$PLUGIN_SOURCE"
  fi
}

if [ "$1" = "--orca" ]; then
  install_orca_plugin
  exit 0
fi

if [ "$1" = "--uninstall" ]; then
  ORCA=$(orca_cli) || true
  if [ -n "$ORCA" ]; then
    "$ORCA" plugin uninstall "$LOCAL_KEY" >/dev/null 2>&1 || true
    "$ORCA" plugin uninstall "$CATALOG_KEY" >/dev/null 2>&1 || true
  fi
  python3 - "$SETTINGS" remove <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p))
hooks = s.get("hooks", {})
for ev in list(hooks):
    hooks[ev] = [g for g in hooks[ev] if not any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))]
    if not hooks[ev]: del hooks[ev]
if not hooks: s.pop("hooks", None)
c = s.get("statusLine", {}).get("command", "")
if "claudebar-statusline-chain" in c:
    # Put back the status line you had before Touchbar Claude chained in front of it.
    prev = os.path.expanduser("~/.claude/claudebar/statusline-previous.json")
    if os.path.exists(prev): s["statusLine"] = json.load(open(prev))
    else: s.pop("statusLine")
elif "claudebar" in c:
    s.pop("statusLine")
json.dump(s, open(p, "w"), indent=2)
PY
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"; pkill -x TouchbarClaude || true
  rm -rf "$HOOK_DIR"
  echo "Touchbar Claude removed."
  exit 0
fi

./build.sh
mkdir -p "$HOOK_DIR"
cp hooks/claudebar-hook.sh "$HOOK_DIR/claudebar-hook.sh"
chmod +x "$HOOK_DIR/claudebar-hook.sh"
cp hooks/claudebar-statusline.sh "$HOOK_DIR/claudebar-statusline.sh"
chmod +x "$HOOK_DIR/claudebar-statusline.sh"
cp hooks/claudebar-statusline-chain.sh "$HOOK_DIR/claudebar-statusline-chain.sh"
chmod +x "$HOOK_DIR/claudebar-statusline-chain.sh"

# A status line of your own (or one an app like Orca set) stays. With your OK, Touchbar Claude's runs
# in front of it, so the Stats page gets plan usage and context limits too.
CHAIN=no
existing=$(python3 - "$SETTINGS" <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p)) if os.path.exists(p) else {}
c = (s.get("statusLine") or {}).get("command", "")
print("none" if not c else "ours" if "claudebar" in c else "orca" if ".orca/agent-hooks/claude-statusline" in c else "other")
PY
)
case "$existing" in
  orca|other)
    echo
    if [ "$existing" = orca ]; then echo "Orca's status line is set in $SETTINGS."; else echo "You already have a status line in $SETTINGS."; fi
    echo "Touchbar Claude can run its own in front of it: it prints nothing and saves your plan usage and"
    echo "context limit for the Stats page. Yours keeps running and showing exactly what it does now."
    echo "./install.sh --uninstall puts it back as it was."
    printf "Chain them? [y/N] "
    read -r yes </dev/tty || yes=""
    case "$yes" in y|Y|yes) CHAIN=yes ;; esac
    ;;
esac

[ -f "$SETTINGS" ] && cp "$SETTINGS" "$SETTINGS.claudebar-backup"
CHAIN="$CHAIN" python3 - "$SETTINGS" <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p)) if os.path.exists(p) else {}
cmd = lambda st: '"$HOME/.claude/claudebar/claudebar-hook.sh" ' + st
wanted = [
    ("SessionStart", None, "idle"),
    ("UserPromptSubmit", None, "working"),
    ("PreToolUse", "*", "working"),
    ("PostToolUse", "*", "working"),
    ("PermissionRequest", None, "waiting"),        # the moment a permission prompt opens
    ("Notification", "permission_prompt", "waiting"),   # older Claude Code: told a little later
    ("Stop", None, "done"),
    ("SessionEnd", None, "end"),
]
hooks = s.setdefault("hooks", {})
for ev, matcher, st in wanted:
    groups = [g for g in hooks.get(ev, []) if not any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))]
    g = {"hooks": [{"type": "command", "command": cmd(st), "timeout": 5}]}
    if matcher: g = {"matcher": matcher, **g}
    groups.append(g)
    hooks[ev] = groups
# Status line: ours when you have none (it prints nothing); in front of yours when you said so.
sl = s.get("statusLine")
if not sl or not sl.get("command"):
    s["statusLine"] = {"type": "command", "command": '"$HOME/.claude/claudebar/claudebar-statusline.sh"'}
elif "claudebar" in sl.get("command", ""):
    pass   # ours, or already chained
elif os.environ.get("CHAIN") == "yes":
    d = os.path.expanduser("~/.claude/claudebar")
    json.dump(sl, open(os.path.join(d, "statusline-previous.json"), "w"), indent=2)   # for --uninstall
    open(os.path.join(d, "statusline-previous.cmd"), "w").write(sl["command"])         # what the chain runs
    s["statusLine"] = {**sl, "command": '"$HOME/.claude/claudebar/claudebar-statusline-chain.sh"'}
    print("Status line: Touchbar Claude's now runs in front of yours.")
else:
    print("You already have a statusLine, so plan usage % and context limits come only from Claude Code's own cache.")
json.dump(s, open(p, "w"), indent=2)
print("Hooks installed in", p)
PY

if [ "$1" = "--login" ]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.touchbarclaude.app</string>
  <key>ProgramArguments</key><array><string>$(pwd)/build/Touchbar Claude.app/Contents/MacOS/TouchbarClaude</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl unload "$AGENT" 2>/dev/null || true
  launchctl load "$AGENT"
  echo "Touchbar Claude will start at login."
fi

install_orca_plugin

pkill -x TouchbarClaude 2>/dev/null || true
sleep 0.5
open "build/Touchbar Claude.app"
echo "Touchbar Claude is running. Look at your Touch Bar."
