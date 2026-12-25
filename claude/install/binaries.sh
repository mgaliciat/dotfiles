# shellcheck shell=bash
# ─── Claude Code: external binaries that self-register ───
#
# Mechanism 2 of 3 (see claude/install/README.md). We install the binary and run
# ITS setup command — the binary writes into ~/.claude/ (hooks, MCP server,
# skills) and handles its own idempotence. We do not touch settings.json here;
# that is mechanism 1 (settings.sh).
#
# Sourced by install.sh and install-linux.sh — NOT a standalone executable.
# It goes AFTER settings.sh, whose `$SETTINGS` and `_settings_*` helpers it uses.
#
# `</dev/null` on a setup command is NOT cosmetic: run from a real terminal,
# a CLI that wants to ask something hangs on a prompt nobody sees (the
# installer silences its output). Closed stdin → EOF → it takes its default.

# ─── rtk: retired, and uninstalled ────────────────────────────
# rtk (rtk-ai/rtk) used to live here: a PreToolUse hook on Bash that rewrote
# common commands to their rtk equivalent with compressed output, plus a
# versioned config.toml copied to the per-OS path. It is no longer installed,
# and this block takes it back off a machine that had it. Convergent and
# silent once there is nothing left to remove.
#
# rtk's own `init --global --uninstall` goes first, while the binary is still
# there to run it: it knows every artefact it wrote (the `rtk hook claude`
# entry, the legacy ~/.claude/hooks/rtk-rewrite.sh and its hash sidecar,
# ~/.claude/RTK.md and the @RTK.md import, its Cursor/OpenCode hooks). It only
# writes ~/.claude/CLAUDE.md (a symlink into this repo) when that file carries
# an @RTK.md line, which the versioned one never did.
#
# Everything after it does not need the binary, so a run where it is already
# gone (brew uninstalled it by hand, a second run) still converges: the jq strip
# for the settings.json entries, the files, the binary, rtk's own dirs.
#
# TEMPORARY: delete once every machine has run this version.
if command -v rtk >/dev/null 2>&1; then
  if rtk init --global --uninstall >/dev/null 2>&1 </dev/null; then
    echo "✓ rtk: its own uninstall ran (hook, RTK.md, settings.json entry)"
  else
    echo "⚠️  rtk init --global --uninstall failed — the cleanup below still runs"
  fi
fi

# Matched on the command, like rtk's own uninstall: the current `rtk hook claude`
# (with or without an absolute path in front) and the legacy rtk-rewrite.sh.
# `$SETTINGS` and `_settings_strip_hooks` come from settings.sh, sourced first;
# without jq the helper's guard fails and this is a no-op.
_settings_strip_hooks 'rtk hook claude|rtk-rewrite\.sh' \
  "rtk hooks stripped from settings.json" \
  "could not strip the rtk hooks — settings.json left untouched"
rm -f "$HOME/.claude/RTK.md" \
      "$HOME/.claude/hooks/rtk-rewrite.sh" \
      "$HOME/.claude/hooks/.rtk-hook.sha256"

# The binary: Homebrew's formula on mac (it was in REQUIRED_FORMULAE), the
# official curl installer's ~/.local/bin/rtk on Linux. Anything else on PATH
# was not put there by this repo, so it is reported and left alone.
if command -v brew >/dev/null 2>&1 && brew list --formula rtk >/dev/null 2>&1; then
  if brew uninstall rtk >/dev/null 2>&1; then
    echo "✓ rtk: Homebrew formula uninstalled"
  else
    echo "⚠️  brew uninstall rtk failed — remove it by hand"
  fi
fi
if [[ -e "$HOME/.local/bin/rtk" || -L "$HOME/.local/bin/rtk" ]]; then
  rm -f "$HOME/.local/bin/rtk"
  echo "✓ rtk: removed ~/.local/bin/rtk"
fi
hash -r
if command -v rtk >/dev/null 2>&1; then
  echo "⚠️  rtk is still on PATH at $(command -v rtk) — not installed by this repo, remove it by hand"
fi

# rtk's own dirs: config.toml (and the backups of a diverged one), filters.toml,
# the tracking db, the tee spool. It follows the platform convention, so on
# mac config and data are the same Application Support dir.
if [[ "$OSTYPE" == darwin* ]]; then
  _rtk_dirs=("$HOME/Library/Application Support/rtk")
else
  _rtk_dirs=("${XDG_CONFIG_HOME:-$HOME/.config}/rtk" "${XDG_DATA_HOME:-$HOME/.local/share}/rtk")
fi
for _rtk_dir in "${_rtk_dirs[@]}"; do
  if [[ -d "$_rtk_dir" ]]; then
    rm -rf "$_rtk_dir"
    echo "✓ rtk: removed $_rtk_dir"
  fi
done
unset _rtk_dirs _rtk_dir

# ─── codebase-memory-mcp: retired, and uninstalled ───────────
# The code graph MCP server. Same shape as rtk above: its own uninstall first,
# while the binary is there (MCP entry, hooks and skill, in every agent it
# detected), then what does not need it. The index cache goes too: it is only
# ever read by the binary. TEMPORARY: delete once every machine has run this
# version.
if command -v codebase-memory-mcp >/dev/null 2>&1; then
  codebase-memory-mcp daemon stop >/dev/null 2>&1 </dev/null || true
  if codebase-memory-mcp uninstall -y >/dev/null 2>&1 </dev/null; then
    echo "✓ codebase-memory-mcp: its own uninstall ran (MCP server, hooks, skill)"
  else
    echo "⚠️  codebase-memory-mcp uninstall failed — the cleanup below still runs"
  fi
fi
if command -v claude >/dev/null 2>&1 && claude mcp get codebase-memory-mcp >/dev/null 2>&1 </dev/null; then
  if claude mcp remove codebase-memory-mcp -s user >/dev/null 2>&1 </dev/null; then
    echo "✓ codebase-memory-mcp: MCP server unregistered"
  else
    echo "⚠️  could not unregister it — by hand: claude mcp remove codebase-memory-mcp"
  fi
fi
# Not `_settings_strip_hooks`: that one drops a whole entry when ANY of its
# commands matches, this keeps whatever else shares the entry. Without jq the
# guard fails and this is a no-op.
if [[ -f "${SETTINGS:-}" ]] && jq -e '[.hooks[]?[]?.hooks[]?.command // "" | select(contains("hooks/cbm-"))] | length > 0' \
     "$SETTINGS" >/dev/null 2>&1; then
  _settings_apply '.hooks |= (map_values(map(.hooks |= map(select((.command // "") | contains("hooks/cbm-") | not)))
                               | map(select(.hooks | length > 0)))
                    | with_entries(select(.value | length > 0)))' \
    "codebase-memory-mcp hooks stripped from settings.json" \
    "could not strip the codebase-memory-mcp hooks — settings.json left untouched"
fi
rm -f "$HOME"/.claude/hooks/cbm-*
# The shared daemon outlives its binary, so a machine where the binary is
# already gone can still be running it. Anchored on argv[0]: a path that merely
# contains the name (an editor, a clone of the project) does not match.
if pkill -u "$(id -u)" -f '^([^ ]*/)?codebase-memory-mcp( |$)' 2>/dev/null; then
  echo "✓ codebase-memory-mcp: running processes stopped"
fi
# Every skill of its family, not only the current single one: a glob that
# matches nothing stays literal and fails the -e test.
for _cbm_left in "$HOME/.local/bin/codebase-memory-mcp" \
                 "$HOME"/.claude/skills/codebase-memory* \
                 "${CBM_CACHE_DIR:-$HOME/.cache/codebase-memory-mcp}"; do
  if [[ -e "$_cbm_left" || -L "$_cbm_left" ]]; then
    rm -rf "$_cbm_left"
    echo "✓ codebase-memory-mcp: removed $_cbm_left"
  fi
done
unset _cbm_left
hash -r
if command -v codebase-memory-mcp >/dev/null 2>&1; then
  echo "⚠️  codebase-memory-mcp is still on PATH at $(command -v codebase-memory-mcp) — not installed by this repo, remove it by hand"
fi

# ─── gh-stack: retired, and uninstalled ───────────────────────
# The `gh` extension for stacked PRs and its skill. `skills remove` first, so
# the CLI's global lock forgets it too; the `rm` covers a machine without npx.
# TEMPORARY: delete once every machine has run this version.
if command -v gh >/dev/null 2>&1 \
   && gh extension list 2>/dev/null </dev/null | grep 'github/gh-stack' >/dev/null; then
  if gh extension remove stack >/dev/null 2>&1 </dev/null; then
    echo "✓ gh-stack: extension removed"
  else
    echo "⚠️  gh extension remove stack failed — run it by hand"
  fi
fi
if [[ -e "$HOME/.claude/skills/gh-stack" || -L "$HOME/.claude/skills/gh-stack" ]]; then
  if command -v npx >/dev/null 2>&1; then
    npx -y skills@latest remove gh-stack -g -y >/dev/null 2>&1 </dev/null || true
  fi
  rm -rf "$HOME/.claude/skills/gh-stack"
  echo "✓ gh-stack: skill removed"
fi

# ─── context7 (up-to-date library docs MCP) ───────────────────
# Hosted HTTP server — nothing to install, no binary, no local port: we only
# register the endpoint. It injects current docs for the library you are using,
# which is what kills the "invented API signature" failure on libs the model
# knows poorly. Doc: https://github.com/upstash/context7
#
# The key is read from the ENVIRONMENT, never from the repo: it lives in
# ~/.zshenv.local (per-machine secrets, gitignored) and this repo is PUBLIC.
# Hence the guard: a machine with no key simply skips this — install.sh must not
# fail there. Do NOT "helpfully" default the key to an empty string; that
# registers the server with a broken header and it fails at call time, which is
# much harder to diagnose than a server that is plainly absent.
#
# `--scope user` is load-bearing: the CLI default is `local`, which scopes the
# server to the CURRENT directory's project entry in ~/.claude.json — it would
# work while running install.sh from the dotfiles repo and be invisible from
# every other project. `user` is the one that means "all projects".
#
# The registration lands in ~/.claude.json (per-machine, not versioned, not
# symlinked — same treatment as settings.json), so the key never reaches git.
#
# NOTE the upstream install path is `npx ctx7 setup`, which we deliberately do
# NOT use: it does interactive OAuth, and an installer that blocks on a browser
# prompt is the `</dev/null` footgun all over again — except here there is no
# default to fall through to. Registering the endpoint by hand is equivalent.
#
# Idempotence is ours: `claude mcp add` errors out if the name already exists.
# Guarding on absence also means a ROTATED key is not picked up by a re-run —
# for that, `claude mcp remove context7 -s user` first, then re-run install.sh.
if command -v claude >/dev/null 2>&1 && [[ -n "${CONTEXT7_API_KEY:-}" ]]; then
  if claude mcp get context7 >/dev/null 2>&1; then
    echo "✓ context7: already registered"
  elif claude mcp add --transport http context7 https://mcp.context7.com/mcp \
      --scope user --header "CONTEXT7_API_KEY: $CONTEXT7_API_KEY" >/dev/null 2>&1 </dev/null; then
    echo "✓ context7: MCP server registered (user scope)"
  else
    echo "⚠️  context7 registration failed — check by hand (claude mcp add ...)"
  fi
elif [[ -z "${CONTEXT7_API_KEY:-}" ]]; then
  echo "→ context7: skipped (no CONTEXT7_API_KEY — add it to ~/.zshenv.local)"
fi
