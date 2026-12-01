# Touchbar Claude+

A little Claude guy on your MacBook Touch Bar that shows what Claude Code is doing, **plus every slash command one tap away and your plan usage at a glance.**

Works with Claude Code in **Terminal** and in the **Claude desktop app**.

<img width="1085" alt="Touchbar Claude+ on a real Touch Bar: the mascot at work, with the Status, / and Stats buttons on the right" src="docs/images/touchbar-status.png" />

> Built on [Touchbar Claude](https://github.com/nokzon/touchbar-claude) by [Janelle Tan](https://github.com/nokzon) (MIT). The mascot, its animations and the session tracking are hers; this version adds the command bar, the stats page and usage in the Claude app.

**Website:** https://syedaliasghar-512.github.io/touchbar-claude/

<br>

## What's new in this version ✦

Four buttons on the right of the bar switch pages:

| Button | Page | What it does |
|:---:|---|---|
| mascot | **Status** | The original animated mascot: Ready, Building, Needs you, Done |
| ▤ | **Agents** | One button per Claude session (and per Orca agent), coloured by state. Tap one to switch to it |
| **/** | **Commands** | Every slash command in a scrollable row. Tap one to type it into Claude |
| 📊 | **Stats** | 5-hour and weekly plan usage, context used, and today's tokens, prompts and sessions |

#### / Commands

<img width="540" alt="The commands page: /compact, /clear, /context, /usage, /model, /rewind, /resume" src="docs/images/page-commands.png" />

- **All your commands:** Claude Code's built-ins (`/compact`, `/clear`, `/context`, `/usage`, `/model`, `/rewind`...), your own commands from `~/.claude/commands`, your skills from `~/.claude/skills`, the project's `.claude/commands` and `.claude/skills`, and the skills of every plugin you have turned on.
- **Colour-coded:** white for built-ins, gold for the project's, coral for yours, blue for plugins.
- **Tap to type:** it brings the app running Claude to the front (Terminal, iTerm, VS Code or the Claude app) and types the command. You press Return. Prefer it to run straight away? Menu bar icon → **Run slash commands right away**.
- **The right list for where you are:** in the Claude app, terminal-only commands (`/config`, `/hooks`, `/permissions`...) are left out.
- Swipe to scroll. Sliding your finger never runs anything; only a tap does.

#### 📊 Stats

<img width="540" alt="The stats page: 5 hours 3%, week 23%, context 234k/1M, 11.6M tokens today, 4 prompts" src="docs/images/page-stats.png" />

- **5 HOURS / WEEK:** how much of your plan you've used, with a bar that turns yellow then red, and when each limit resets (↻).
- **CODEX:** if you use Codex too (in a terminal or in Orca), its plan usage: `4% · 6%` for 5 hours · week, and when the 5-hour limit resets (↻). It's read from Codex's own session logs (`~/.codex/sessions`, and Orca's Codex homes). To make room, the ACCOUNT chip steps aside while Codex is shown, and the menu bar icon's menu names the account.
- **CONTEXT:** how full the current session's context window is.
- **TOKENS TODAY · PROMPTS · SESSIONS:** totals since midnight across every session: Terminal, the Claude app, and Orca's agents (those under an Orca-managed account too).

Plan usage is shared by your whole account, so the Stats page shows it wherever you work: in Terminal, the Claude app or Orca. It comes from Claude Code's own cache (in `~/.claude.json`) or from the last Terminal session's status line, whichever is newer, and shows **AS OF** with its age once it's more than 5 minutes old. If it says *send a prompt in Terminal*, run `claude` once and send any message.

#### Works with Orca 🐋

If you run your agents in [Orca](https://github.com/stablyai/orca), `./install.sh` also offers to
install the **[Touchbar Claude plugin for Orca](https://github.com/keltuo/touchbar-claude-orca)**. Once it's installed:

- The mascot follows **every agent in Orca**: Claude, Codex and the rest, in every workspace. *Needs you* names the workspace that's waiting.
- **Tap** the mascot to go **straight to that agent's terminal** in Orca, not just to the Orca window.
- **Answer permission prompts** from the Touch Bar: when an agent asks, its choices (**Yes**, **Always**, **No**) appear next to the mascot. Tap one to answer.
- The **Agents** page lists every Orca agent. Tap one to switch to its terminal.
- **Slash commands** go into the Claude agent in the workspace you're looking at. Orca types them itself, so no Accessibility permission is needed.
- The **/** page also lists that workspace's own `.claude/commands` and skills.
- Orca's **status bar** shows the same thing (*Running a command · 1m 5s*, *Needs you · fix-login*, *Done in 3m*). Click it to jump to the agent that needs you (or run *Touchbar Claude: Jump to the agent that needs me* from Orca's command palette).
- Orca → Settings → Plugins → Touchbar Claude turns the status item, slash commands and prompt answers on or off.

The plugin shares state only through `~/.claude/claudebar/orca/`. From there it accepts only slash commands, and choices that the prompt on screen offers. See [keltuo/touchbar-claude-orca](https://github.com/keltuo/touchbar-claude-orca). Install only the plugin with `./install.sh --orca`. To use a local checkout of it instead, run `TOUCHBAR_ORCA_PLUGIN=/path/to/touchbar-claude-orca ./install.sh --orca`.

#### Comes and goes with Claude

Touchbar Claude shows up when you open the Claude desktop app or start `claude` in a terminal (or an editor like VS Code). When they've all closed, it leaves a few seconds later: the bar, the mascot in the Control Strip and the menu bar icon all go away, and your Touch Bar is back to normal.

While it's away it sleeps in the background, using about 0.1% CPU and no animation, just to notice when Claude starts again. Want it there all the time? Menu bar icon → turn off **Only while Claude is running**.

<br>

## What it shows (╭ರ_•́)

#### Ready

<img width="1085" height="30" alt="Ready" src="https://github.com/user-attachments/assets/058f16f5-76c1-4f45-9292-b77e7c42cda8" />

#### Building

<img width="1085" height="30" alt="Building" src="https://github.com/user-attachments/assets/f3cc5c26-6fd3-4e77-859f-e0691de239e5" />

#### Needs you

<img width="1085" height="30" alt="Needs you" src="https://github.com/user-attachments/assets/0b59dc49-53f1-4e6f-96f6-c5e7075de15d" />

#### Done

<img width="1085" height="30" alt="Done" src="https://github.com/user-attachments/assets/a2861c89-4eed-4410-bb4d-6cda91e292b5" />

When Claude needs you, the bar jumps back to the Status page, whichever page you were on.

<br>

## Tap and hold (｡- .•)

- **Tap** the mascot to jump back to your Claude session.
- **Hold** the mascot to see details about the session.

| Detail | Claude app | Terminal |
|---|:---:|:---:|
| Model and effort | ✓ | ✓ |
| Context used | ✓ | ✓ |
| Context limit | ✓ * | ✓ |
| 5-hour and weekly usage | ✓ * | ✓ |
| Project and branch | ✓ | ✓ |

\* The Claude app doesn't run status lines, so these come from a Terminal session: the context limit from one on the same model, and usage from one that replied in the last 5 minutes. The Stats page always shows usage, with its age.

Usage limits only exist for Claude subscriptions, not API keys.

<br>

## Install („• ֊ •„)

You need a MacBook Pro with a Touch Bar and Xcode (or the Xcode Command Line Tools: `xcode-select --install`).

> [!NOTE]
> This is the `orca-support` branch of [keltuo/touchbar-claude](https://github.com/keltuo/touchbar-claude/tree/orca-support): Touchbar Claude+ with Orca support, until it's merged into [Touchbar Claude+](https://github.com/SyedAliAsghar-512/touchbar-claude). Clone this branch to get it. For Orca, also install the [Touchbar Claude plugin](https://github.com/keltuo/touchbar-claude-orca) (`./install.sh` offers it).

```bash
git clone -b orca-support https://github.com/keltuo/touchbar-claude.git
```

```bash
cd touchbar-claude
```

```bash
./install.sh --login
```

This builds the app, adds the Claude Code hooks to `~/.claude/settings.json` (a backup is saved next to it as `settings.json.claudebar-backup`), starts it, and has it start every time you log in. From then on it appears whenever Claude is running and disappears when Claude closes. Use `./install.sh` without `--login` if you'd rather start it yourself.

Sessions you already had open in Terminal pick up the status line when you restart them.

### Allow typing commands (one time)

The first time you tap a command, macOS asks to let Touchbar Claude control your computer. Open **System Settings → Privacy & Security → Accessibility**, turn on **Touchbar Claude**, then tap the command again. It only ever types the command you tapped, and only once the app running Claude is in front.

If you have an Apple Development certificate (any Xcode sign-in gives you one), the build is signed with it, so you only allow it once. Without one, macOS may ask again after each rebuild.

### Already have a status line?

Yours stays. If you already have one (your own, or the one an app like Orca sets), `./install.sh` offers to **chain** them: Touchbar Claude's status line runs first with the same input (it prints nothing, just saves plan usage and the context limit for the Stats page), then yours, which shows exactly what it does now. `./install.sh --uninstall` puts yours back as it was. If an app rewrites its status line later, run `./install.sh` again.

Without the chain, the Stats page still gets plan usage from Claude Code's own cache, just less often. Or add this near the top of your status line script yourself:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already has a line like `input=$(cat)`, add only the second line below it, using your own variable name. Thanks to [@TheIrrelevant](https://github.com/TheIrrelevant) for the tip!

<br>

## Everyday use (๑'ᵕ'๑)⸝*

- **Start it:** just open Claude. With `--login` it's already waiting. Without it: `open "build/Touchbar Claude.app"`
- **Switch pages:** the four buttons on the right of the bar
- **Run commands without pressing Return:** menu bar icon → Run slash commands right away
- **Keep it on the Touch Bar even without Claude:** menu bar icon → turn off Only while Claude is running
- **Preview an animation:** menu bar icon → Preview animation
- **Stop it:** menu bar icon → Quit Touchbar Claude
- **After changing the code:** `./install.sh --login` rebuilds and restarts it

<br>

## Updating 〜⁠(⁠꒪⁠꒳⁠꒪⁠)⁠〜

```bash
cd touchbar-claude && git pull && ./install.sh --login
```

To hear about new versions, click **Watch → Custom → Releases** at the top of the GitHub page.

<br>

## Uninstall (•́ ᴖ •̀)

```bash
./install.sh --uninstall
```

This removes the hooks, the status line (or puts back the one you had, if Touchbar Claude chained in front of it), the Orca plugin, the login item and the app's files in `~/.claude/claudebar`. The app itself was built into this folder (`build/`): delete the folder to remove it too. You can also turn Touchbar Claude off in Privacy & Security → Accessibility.

<br>

## How it works

- `hooks/claudebar-hook.sh` runs on Claude Code's hooks and writes each session's state to `~/.claude/claudebar/sessions`. It also records the app hosting the session and the project's own slash commands.
- `hooks/claudebar-statusline.sh` saves what Claude Code gives status lines (plan usage, context window) to `~/.claude/claudebar/status`. It prints nothing.
- The app (`Sources/`) reads those files plus the session transcripts in `~/.claude/projects`. It makes no network requests.

| File | What's in it |
|---|---|
| `Sources/main.swift` | Touch Bar setup, pages, session tracking, menu bar |
| `Sources/Mascot.swift` | The mascot and its animations |
| `Sources/Details.swift` | Long-press details and usage limits |
| `Sources/Commands.swift` | Slash command list and typing them into Claude |
| `Sources/Stats.swift` | Plan usage, today's totals and the Stats page |
| `Sources/Presence.swift` | Notices when the Claude app or Claude Code starts and quits |

<br>

## License

Original [Touchbar Claude](https://github.com/nokzon/touchbar-claude) made by [Janelle Tan](https://github.com/nokzon). Command bar, Stats page and Claude app usage added by [@SyedAliAsghar-512](https://github.com/SyedAliAsghar-512). Released under the [MIT License](LICENSE).

If you share or build on this, please keep the copyright notice and link back to both.
