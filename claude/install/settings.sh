# shellcheck shell=bash
# ─── Claude Code: what WE write into settings.json ───
#
# Mechanism 1 of 3 (see claude/install/README.md). Everything this repo writes
# into ~/.claude/settings.json by hand, with jq — nothing else. The other two
# mechanisms (self-registering binaries, marketplace plugins) don't touch the
# file from here: they write it themselves.
#
# Sourced by install.sh and install-linux.sh — NOT a standalone executable:
# it assumes `link()`, `unlink_ours()`, `$DOTFILES` and `$TS` from the parent installer, and
# that jq is already installed (the installers run their deps block first).

SETTINGS="$HOME/.claude/settings.json"
PERMISSIONS="$DOTFILES/claude/install/permissions.json"

# ── versioned symlinks (not settings.json itself, but its input) ──
# statusline-command.sh: the status line `/statusline` edits from the chat.
# Its agent edits the script statusLine points at, and through this symlink
# the edit lands in the repo instead of in an unversioned file.
# statusline.sh: the hand-tuned one (capsule meters, animated context gauge), kept linked as
# the alternative.
# User-level CLAUDE.md: prose, preferences that apply to ALL projects.
link "$DOTFILES/claude/statusline.sh" "$HOME/.claude/statusline.sh"
link "$DOTFILES/claude/statusline-command.sh" "$HOME/.claude/statusline-command.sh"
link "$DOTFILES/claude/CLAUDE.md"     "$HOME/.claude/CLAUDE.md"

# ── convergent cleanup: the logbook plugin ──
# plugins/logbook (the vault skills, its post-commit hook, both manifests) is not
# in the repo any more: the vault app serves its skills through its own MCP now.
# The links earlier runs made point into this repo and dangle — a dangling skill
# dir is one Claude Code tries to load and cannot — so they go. unlink_ours only
# removes links into $DOTFILES, so a real per-machine dir by that name stays.
# The hook entries in settings.json are stripped further down.
# TEMPORARY: delete once every machine has run this version.
for _stale in "$HOME/.claude/skills/logbook" \
              "$HOME/.gemini/config/plugins/logbook" \
              "$HOME/.claude/hooks/logbook.sh"; do
  unlink_ours "$_stale"
done
unset _stale

# ── convergent cleanup: the agent-teams skill and agents ──
# The `team` skill and the three agent definitions (scope-guard,
# regression-watch, teammate-base) are not in the repo. The env flags they
# served are written further down; these files are not.
#
# Where their symlinks still exist they DANGLE — which for a skill is worse than
# having it, since Claude Code tries to load the dir and cannot.
#
# Guarded on -L, like the pre-rename cleanup below: a real per-machine file or
# dir that happens to carry one of these names is never touched.
#
# TEMPORARY: delete once every machine has run this version.
for _stale in "$HOME/.claude/skills/team" \
              "$HOME/.claude/agents/scope-guard.md" \
              "$HOME/.claude/agents/regression-watch.md" \
              "$HOME/.claude/agents/teammate-base.md"; do
  if [ -L "$_stale" ]; then
    rm -f "$_stale"
    echo "✓ removed agent-teams symlink $_stale"
  fi
done
unset _stale

# ── convergent cleanup: the Claude Code colour themes ──
# The repo used to link claude/themes/*.json into ~/.claude/themes/. Themes are
# rex's now, so those links dangle; only links into this repo go (unlink_ours),
# anything rex or `/theme` wrote there is left alone.
# TEMPORARY: delete once every machine has run this version.
for _theme in "$HOME"/.claude/themes/*.json; do
  unlink_ours "$_theme"
done
unset _theme

# ~/.claude/hooks/ is a real per-machine dir (codebase-memory-mcp writes its own
# hooks there), so this is a per-ITEM link, never the parent dir.
link "$DOTFILES/claude/hooks/no-bash-edits.py" "$HOME/.claude/hooks/no-bash-edits.py"

# ── convergent cleanup: the pre-rename `bitacora` + `wiki` names ──
# `wiki` and `bitacora` are former names of the retired `logbook` plugin.
# Where those symlinks still exist they dangle — a dangling skill dir is a skill Claude
# Code tries to load and cannot. Guarded on -L so a REAL per-machine dir that
# happens to carry one of those names is never touched. TEMPORARY: delete once
# every machine has run this version.
for _stale in "$HOME/.claude/skills/bitacora" "$HOME/.claude/skills/wiki" \
              "$HOME/.claude/hooks/bitacora.sh"; do
  if [ -L "$_stale" ]; then
    rm -f "$_stale"
    echo "✓ removed pre-rename symlink $_stale"
  fi
done
unset _stale

# settings.json itself is NOT symlinked: it's 100% per-machine (like
# ~/.gitconfig). Permissions and UI prefs diverge per host, and symlinking it
# into a PUBLIC repo would drag personal state along (enabledPlugins, marketplaces).
# What follows are controlled exceptions: additive-only, guarded. If the key
# already exists on this machine, we leave it alone.
#
# The helpers are defined BEFORE the jq bail-out below on purpose: binaries.sh,
# sourced next, rewrites settings.json through `_settings_apply` too, and a
# function that only exists when jq does would turn a skipped step there into a
# "command not found" under the installer's `set -e`.

# Atomic write: $1 = jq filter, $2 / $3 = the message on success / failure,
# anything after that goes to jq as-is (`--arg`, `--slurpfile`). settings.json
# is a REAL file (not a symlink), so mktemp + mv is correct here — unlike the
# ~/.zshrc cleanup in binaries.sh, which writes with `cat >` precisely because a
# symlink is involved there. The temp file sits NEXT TO settings.json, not in
# $TMPDIR: rename(2) is only atomic within one filesystem, and on Linux /tmp is
# usually a tmpfs, where `mv` silently degrades to copy + unlink and a crash
# mid-copy leaves a truncated settings.json. Always returns 0: a failed write is
# a warning, never an abort of the parent installer's `set -e`.
_settings_apply() {
  local filter="$1" ok="$2" fail="$3" tmp
  shift 3
  if ! tmp="$(mktemp "$SETTINGS.XXXXXX")"; then
    echo "⚠️  $fail"
    return 0
  fi
  if jq "$@" "$filter" "$SETTINGS" > "$tmp"; then
    mv "$tmp" "$SETTINGS"
    echo "✓ $ok"
  else
    rm -f "$tmp"
    echo "⚠️  $fail"
  fi
}

# Guarded write: $1 = key to check (jq path), $2 = jq filter to apply, $3 =
# human-readable name for the messages. The guard tests PRESENCE (`!= null`),
# not truthiness: a bare `jq -e "$key"` also fails on `false`, so a key set to
# false by hand would read as absent and be overwritten on every run, while
# install-windows.ps1, which checks presence, keeps it. `""`, `0` and `false`
# all count as set.
_settings_set_if_absent() {
  local key="$1" filter="$2" label="$3"
  if jq -e "($key) != null" "$SETTINGS" >/dev/null 2>&1; then
    echo "✓ $label already set in settings.json — leaving it alone"
    return 0
  fi
  _settings_apply "$filter" \
    "$label added to settings.json" \
    "could not add $label — settings.json left untouched" \
    --slurpfile perms "$PERMISSIONS"
}

# Appends one command hook to .hooks[$1] unless it is already registered.
# $1 = event, $2 = matcher, $3 = command, $4 = regex that recognises our own
# entry, $5 = name for the messages. Guarded on $4 appearing in ANY string of
# the file rather than on a jq path: the per-event arrays are shared with other
# tools (codebase-memory-mcp, plugins), so a path guard would be satisfied by
# somebody else's hook, and an exact-command match would duplicate an entry
# whose command was edited by hand. The why per hook is at each call.
_settings_add_hook() {
  local event="$1" matcher="$2" command="$3" needle="$4" label="$5"
  if jq -e --arg re "$needle" '[.. | strings] | any(test($re))' "$SETTINGS" >/dev/null 2>&1; then
    echo "✓ $label already in settings.json — leaving it alone"
    return 0
  fi
  _settings_apply '.hooks //= {}
      | .hooks[$ev] //= []
      | .hooks[$ev] += [{
          matcher: $m,
          hooks: [{type: "command", command: $c, timeout: 5}]
        }]' \
    "$label added to settings.json" \
    "could not add the $label — settings.json left untouched" \
    --arg ev "$event" --arg m "$matcher" --arg c "$command"
}

# Drops every hook ENTRY (matcher + its hooks) whose command matches regex $1,
# then any event left empty — the rest of .hooks is untouched. $2 / $3 = the
# messages. A no-op, silent, when nothing matches.
_settings_strip_hooks() {
  local re="$1" ok="$2" fail="$3"
  jq -e --arg re "$re" '[.. | strings] | any(test($re))' "$SETTINGS" >/dev/null 2>&1 || return 0
  _settings_apply '.hooks |= (to_entries
      | map(.value |= map(select(
          (.hooks // []) | any(.command? // "" | test($re)) | not
        )))
      | map(select((.value | length) > 0))
      | from_entries)' \
    "$ok" "$fail" --arg re "$re"
}

if ! command -v jq >/dev/null 2>&1; then
  echo "⚠️  jq not found — skipping settings.json config"
  return 0 2>/dev/null || exit 0
fi

mkdir -p "$(dirname "$SETTINGS")"
[[ -f "$SETTINGS" ]] || echo '{}' > "$SETTINGS"

# ── statusLine ──
# The script is versioned (above); its ACTIVATION is per-machine, so a machine
# that already has a statusLine keeps it. Switching one is
# `/statusline use ~/.claude/statusline-command.sh` from the chat.
_settings_set_if_absent '.statusLine' \
  '.statusLine = {"type": "command", "command": "~/.claude/statusline-command.sh"}' \
  'statusLine'

# Keyed on the nested field, NOT on `.statusLine`: the guard above is satisfied
# by any pre-existing statusLine, so a machine that already had one would never
# see this. Runs second so it lands on the object the previous call may have
# just created.
#
# Without it the status line re-runs on EVENTS only: the `↻` countdown to the
# 5h rate-limit reset freezes while the session is idle, and the context
# gauge's growth flash has no frames to play in. 1s (the minimum) because
# each run of statusline.sh IS one frame of that animation; a run is one jq
# (plus a git status every few seconds, cached), and an idle run redraws the
# same string.
_settings_set_if_absent '.statusLine.refreshInterval' \
  '.statusLine.refreshInterval = 1' \
  'statusLine.refreshInterval'

# Exactly 60 is taken as an installer default rather than a person's pick, so
# it moves to 1; any other value is treated as hand-picked and the guard above
# leaves it alone.
if [[ "$(jq -r '.statusLine.refreshInterval // empty' "$SETTINGS")" == 60 ]]; then
  _settings_apply '.statusLine.refreshInterval = 1' \
    "statusLine.refreshInterval 60 → 1 (the context bar animates per frame)" \
    "could not move statusLine.refreshInterval off 60 — settings.json left untouched"
fi

# ── theme: drop a selection that points at a removed theme ──
# settings.sh used to write `theme = "custom:<id>"` for the repo's own Claude
# Code themes. With their files gone (cleanup above) that value names a theme
# that no longer exists, so it is removed and Claude Code falls back to its
# default until rex or `/theme` picks one. Only the repo's own ids, and only
# when no file of that name exists, so a theme rex installed is never touched.
# TEMPORARY: delete once every machine has run this version.
_theme_sel="$(jq -r '.theme // ""' "$SETTINGS")"
case "$_theme_sel" in
  custom:blueprint|custom:dia-de-muertos|custom:flexoki-light|custom:modus-vivendi|custom:slate|custom:solarized-patched)
    if [[ ! -e "$HOME/.claude/themes/${_theme_sel#custom:}.json" ]]; then
      _settings_apply 'del(.theme)' \
        "theme $_theme_sel removed (its file is gone; themes are rex's now)" \
        "could not remove theme — settings.json left untouched"
    fi
    ;;
esac
unset _theme_sel

# ── permissions.allow / ask / deny ──
# The lists live in claude/install/permissions.json — single source of truth
# shared with install-windows.ps1, which reads the same file with
# ConvertFrom-Json. The rationale for what's in (and deliberately out of) each
# list is in that file's _comment.
#
# NOT one guard for all three. Grants and restrictions converge differently:
#   allow — written only when the machine has none. What a host allows is its
#           own business, and re-adding a rule someone removed by hand there
#           would undo a deliberate choice.
#   ask, deny — the repo's rules are unioned into whatever the machine has, on
#           every run. With a set-if-absent guard a tightening here would
#           never reach a machine that already has a deny list, i.e. every
#           machine but a fresh one. Hand-added entries survive the union.
#   retired — rules removed from all three lists, so a rule that turned out
#           wrong does not linger on existing installs.
# Order-preserving: existing entries keep their place, new ones append.
#
# Not through `_settings_apply`: the result is compared with the file before the
# mv, so a run that changes nothing does not rewrite settings.json. The temp file
# goes next to it for the reason given at that helper.
if ! _perms_tmp="$(mktemp "$SETTINGS.XXXXXX")"; then
  echo "⚠️  could not merge permissions — settings.json left untouched"
elif jq --slurpfile perms "$PERMISSIONS" '
    $perms[0] as $p
    | def converge($list): ((. // []) - $p.retired) as $cur | $cur + ($list - $cur);
    .permissions //= {}
    | .permissions.allow = ((.permissions.allow // $p.allow) - $p.retired)
    | .permissions.ask   = (.permissions.ask  | converge($p.ask))
    | .permissions.deny  = (.permissions.deny | converge($p.deny))
  ' "$SETTINGS" > "$_perms_tmp"; then
  if jq -e --slurpfile before "$SETTINGS" '.permissions == $before[0].permissions' "$_perms_tmp" >/dev/null; then
    rm -f "$_perms_tmp"
    echo "✓ permissions already current (allow kept, ask/deny include the repo's rules)"
  else
    mv "$_perms_tmp" "$SETTINGS"
    echo "✓ permissions updated (ask/deny unioned with permissions.json, retired rules removed)"
  fi
else
  rm -f "$_perms_tmp"
  echo "⚠️  could not merge permissions — settings.json left untouched"
fi
unset _perms_tmp

# ── attribution: no Co-Authored-By trailer ──
# `attribution.commit` / `.pr` override the text Claude Code appends to commit
# messages and PR bodies. An EMPTY STRING is the documented sentinel for "hide it
# entirely" ("Empty string hides attribution" in the CLI's own settings schema) —
# it is not a no-op, and it is not the same as leaving the key out, which means
# "use the default trailer". It supersedes the deprecated `includeCoAuthoredBy`:
# don't set that one alongside it.
#
# Keyed per FIELD rather than on `.attribution`, for the same reason as
# refreshInterval above: a machine where /config or a hand edit already created
# the object for ONE field would never get the other. The empty string survives
# the guard correctly — it tests `!= null`, so `""` reads as present and a re-run
# leaves it alone instead of rewriting it.
#
# There is a third field in the schema, `attribution.sessionUrl` (bool, appends
# the claude.ai session link on commits/PRs from web or Remote Control sessions).
# Deliberately not set: it is a different trailer with a different purpose, and
# it only ever fires on sessions we don't run from here.
#
# The user-level claude/CLAUDE.md carries the same rule in prose. Both on purpose:
# this setting stops the harness INJECTING the trailer instruction, the prose
# stops one being written by hand into a PR body or a commit made via another
# tool — and covers machines whose settings.json carries another value.
_settings_set_if_absent '.attribution.commit' \
  '.attribution //= {} | .attribution.commit = ""' \
  'attribution.commit (no Co-Authored-By)'

_settings_set_if_absent '.attribution.pr' \
  '.attribution //= {} | .attribution.pr = ""' \
  'attribution.pr (no Co-Authored-By)'

# ── outputStyle: Concise ──
# Output styles are the only lever that edits Claude Code's SYSTEM PROMPT (as
# opposed to CLAUDE.md, which is appended as a user message after it). `Concise`
# is a built-in: lead with the result, no preamble, no narration of what's about
# to happen — while doing the same engineering work, answering in full when you
# actually ask for detail, and never truncating errors, security warnings or
# destructive-action confirmations.
#
# Set HERE and not as a custom style in ~/.claude/output-styles/ on purpose: a
# custom style DROPS Claude Code's built-in software-engineering instructions
# (how to scope a change, how to verify work) unless `keep-coding-instructions:
# true` — all-or-nothing for a tone tweak. Anything about how code should be
# written belongs in claude/CLAUDE.md instead; that's the documented split.
#
# Needs Claude Code >= 2.1.237 (`Concise` didn't exist before). On an older CLI
# the key is simply an unknown style and the Default prompt is used — degrades
# to a no-op, which is why there's no version gate here.
#
# Guarded like the rest: `/config` writes the user's pick to the PROJECT-local
# .claude/settings.local.json, which outranks this file, so a per-project choice
# still wins and a hand-set value here is never rewritten.
_settings_set_if_absent '.outputStyle' \
  '.outputStyle = "Concise"' \
  'outputStyle (Concise)'

# ── fallbackModel ──
# Which model takes over when the primary is overloaded or unavailable. Without
# it an overloaded opus just makes you wait; with it the turn continues on
# sonnet. The schema wants an ARRAY even for a single entry (tried in order) —
# a bare string is silently ignored, which is the failure mode this comment
# exists to prevent. Aliases resolve at runtime, so "sonnet" keeps meaning the
# current sonnet without a version to bump here.
#
# `model` itself is deliberately NOT set by this installer: it is the one choice
# that legitimately differs per machine and per session (/model writes it), and
# a guard that pinned it would fight the picker.
_settings_set_if_absent '.fallbackModel' \
  '.fallbackModel = ["sonnet"]' \
  'fallbackModel (sonnet)'

# ── autoContinueAtUsageLimit ──
# On hitting a claude.ai usage limit, hold the session open and resume the task
# by itself when the window resets, instead of stopping at a dialog that has to
# be answered by hand. The wait is offered either way — this only picks the
# answer up front. Worth it here because sessions routinely run unattended,
# where nobody is watching to click through.
_settings_set_if_absent '.autoContinueAtUsageLimit' \
  '.autoContinueAtUsageLimit = true' \
  'autoContinueAtUsageLimit'

# ── preferredNotifChannel ──
# How the OS notification is delivered when a turn finishes or input is needed.
# The enum is auto | iterm2 | terminal_bell | iterm2_with_bell | kitty |
# ghostty | notifications_disabled (from the CLI's own schema — a value outside
# it is accepted by the file and then ignored at runtime, so don't guess).
#
# `terminal_bell` and NOT `ghostty`, even though ghostty is the terminal on the
# mac: this file is sourced by install-linux.sh too, where Ghostty is not part
# of the portable subset, and a hardcoded `ghostty` there would resolve to
# nothing with no error. The bell is the one channel every terminal here has,
# and on the mac it lands in Ghostty's own `bell-features` handling anyway.
#
# `auto` (the default) would be the obvious third option, but it detects the
# terminal from the environment, and the explicit value does not depend on
# that guess.
_settings_set_if_absent '.preferredNotifChannel' \
  '.preferredNotifChannel = "terminal_bell"' \
  'preferredNotifChannel (terminal_bell)'

# ── convergent cleanup: the env vars earlier versions wrote ──
# settings.sh no longer writes anything into `env`. Earlier versions set five
# CLAUDE_CODE_* keys there; observer agents in particular block watching pull
# requests from Claude Code, and the rest were experiments or pins of defaults
# that are better left to Claude Code itself. Each key is removed only when it
# still holds the exact value this installer wrote — any other value was set by
# hand and is left alone — and `env` itself goes only if that leaves it empty.
# install-windows.ps1 runs the same cleanup (plus its own PowerShell-tool key).
# TEMPORARY: delete once every machine has run this version.
_env_stale='{
  "CLAUDE_CODE_EXPERIMENTAL_OBSERVER_AGENTS": "1",
  "CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS": "1",
  "CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS": "6",
  "CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH": "3",
  "CLAUDE_CODE_THRIFTY_SONIC": "0"
}'
if jq -e --argjson stale "$_env_stale" \
    '(.env | type) == "object" and (.env | to_entries | any(.value == $stale[.key]))' \
    "$SETTINGS" >/dev/null 2>&1; then
  _settings_apply '.env |= with_entries(select(.value != $stale[.key]))
      | if .env == {} then del(.env) else . end' \
    "stale CLAUDE_CODE_* env vars removed from settings.json" \
    "could not remove the stale env vars — settings.json left untouched" \
    --argjson stale "$_env_stale"
fi
unset _env_stale

# ── convergent cleanup: the logbook PostToolUse hook ──
# Earlier versions registered `bash ~/.claude/hooks/logbook.sh` (and, before the
# rename, `hooks/bitacora.sh`) as a PostToolUse hook that reminded the model to
# write the vault entry after each commit. The plugin is gone and its script
# with it, so the entry would fail on every Bash call. Matched on the script
# path; the rest of .hooks is untouched.
# TEMPORARY: delete once every machine has run this version.
_settings_strip_hooks 'hooks/(logbook|bitacora)\.sh' \
  "logbook hook stripped from settings.json" \
  "logbook hook cleanup failed — settings.json left untouched"

# ── PreToolUse hook: file changes go through Edit/Write, not Bash ──
# In auto and bypassPermissions mode Claude Code sends the model a "Bash-first"
# steer (a server-side experiment): read with cat/sed -n, edit with sed, heredocs
# or scripts. A change made that way has no diff, no /rewind checkpoint, no
# path-scoped rules or nested CLAUDE.md. This denies the shell edits so they go
# through Edit/Write. What it blocks and lets through is in
# claude/hooks/no-bash-edits.py.
#
# `/usr/bin/python3`, never a bare `python3`: on this Mac that resolves to a pyenv
# shim, which fails outright in any project whose .python-version names an
# uninstalled version — on every Bash call. The system interpreter is always
# there once Homebrew is (it requires the Command Line Tools) and on Debian/Ubuntu.
#
# No Windows twin: sessions there mostly run Claude Code's PowerShell tool, and
# this parses bash.
#
# Guarded on a deep scan for our own command, not on a jq path: .hooks.PreToolUse
# is shared with other tools' entries (see _settings_add_hook).
if [[ ! -x /usr/bin/python3 ]]; then
  echo "⚠️  /usr/bin/python3 not found — skipping the no-bash-edits hook"
else
  _settings_add_hook PreToolUse 'Bash' \
    '/usr/bin/python3 ~/.claude/hooks/no-bash-edits.py' \
    'hooks/no-bash-edits' 'no-bash-edits PreToolUse hook'
fi

# ── convergent cleanup: stale tmux-claude-session-manager hooks ──
# The plugin reads state through `claude agents --json` and ships no
# scripts/state.sh, so any hook entry pointing at it (UserPromptSubmit /
# Notification / PreToolUse / Stop) fails (exit 127) on every event. We strip
# them if present, without touching the rest of .hooks. TEMPORARY block: once
# every machine has run this version of the installer, delete it.
_settings_strip_hooks 'tmux-claude-session-manager/scripts/state.sh' \
  "stale claude-session-manager hooks (state.sh) stripped from settings.json" \
  "stale-hook cleanup failed — settings.json left untouched"
