# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Purpose

Personal dotfiles for macOS (Ghostty + Homebrew), with a portable subset for Linux/WSL2 (zsh, nvim, lazygit, git) and a deliberately narrow native-Windows entry point. **The repo is public.**

## Commands

- `./install.sh` — macOS. Idempotent; backs up existing files (`.backup.<timestamp>`) before symlinking.
- `./install-linux.sh` — Ubuntu/Debian/WSL2. Portable subset, no ghostty.
- `./install-windows.ps1` — native Windows. Needs Developer Mode for symlinks.
- `exec zsh` after editing `zsh/`.
- `Cmd+Shift+R` in Ghostty after editing `ghostty/` — it does not watch its config.

No build and no test suite. CI (`.github/workflows/lint.yml`, read-only token, actions
pinned to SHAs) runs static checks only:

- syntax: shellcheck + `bash -n` over every bash script, `zsh -n` over every file in
  `zsh/`, `luac5.1 -p` over every nvim lua file, `jq empty` over the JSON, the
  `claude/hooks/*.py` parsed against the 3.9 grammar (the Mac's `/usr/bin/python3`),
  and the PowerShell parser plus PSScriptAnalyzer at Error severity over the four
  `.ps1` files;
- the pairs kept in sync by hand: every key `settings.sh` sets is mentioned in
  `install-windows.ps1`, the two logbook manifests agree on name/version/description/
  author, and `logbook.sh` and `logbook.ps1` hand the model the same reminder (the `.sh`
  em dash folded to the `.ps1`'s ASCII `-`);
- one smoke test, for `no-bash-edits.py`, which fails open by design.

The nvim config is deliberately not loaded (it needs its plugins). Runtime validation is
running the installer.

## Layout

| Path | What |
|---|---|
| `zsh/` | `.zshrc` (interactive), `.zshenv` (env), `path.zsh` (PATH, sourced by `.zshenv` and again by `.zprofile` after macOS's `path_helper`), `functions.zsh` |
| `ghostty/` | `config.ghostty`, `config.local.default`, `shaders/` |
| `mouser/` | `config.json` for Mouser (mac only; no cask, `install.sh` pulls the release zip) |
| `nvim/` | lazy.nvim, `lua/plugins/*` one file per plugin |
| `claude/` | User-level Claude Code: `CLAUDE.md`, `statusline.{sh,ps1}`, `statusline-command.{sh,ps1}` (edited with `/statusline`), `hooks/`, `install/` |
| `plugins/` | Plugins shared by Claude Code and Antigravity. `logbook/` carries two manifests (`.claude-plugin/plugin.json`, `plugin.json`), `skills/`, `rules/`, `hooks/` |
| `scripts/` | `lib.sh` (shared by both bash installers), `claude-api-env`, `claude-wt` |
| `runbook/` | Operator bring-up per OS |

`README.md` is the map of the repo; this file is the rationale.

## Architecture

### Shared installer core

`scripts/lib.sh` holds what both bash installers use: `link()`, `link_portable()` (the
portable symlink list — adding a file is one edit, not one per installer),
`install_claude()`, `bootstrap_gh_stack()`. `install-windows.ps1`
replicates the Claude Code parts by hand; PowerShell cannot source bash.

### Claude Code config: three mechanisms

`claude/install/` is split by **who writes `settings.json`**:

| | File | Who writes | Idempotency |
|---|---|---|---|
| 1 | `settings.sh` | We do, with `jq` | Our guard |
| 2 | `binaries.sh` | The external binary | The binary |
| 3 | `plugins.sh` | The `claude plugin` CLI | The CLI |

Sourced in that fixed order by `install_claude`. `permissions.json` is the single source
of truth for permissions, read by `settings.sh` with `jq --slurpfile` and by
`install-windows.ps1` with `ConvertFrom-Json`.

### Themes are not here

Colours belong to rex, outside this repo: no config here selects a theme or carries a
palette (no `theme =` in Ghostty, no nvim colorscheme plugin, no lazygit `theme:` block,
no Claude Code custom theme, no Windows Terminal scheme). What stays is
theme-agnostic: everything that needs a colour asks for an ANSI index (the zsh prompt,
`statusline.sh`, `claude-wt`, `BAT_THEME=ansi`, fzf's `--color=16`) or derives it from
the active nvim colorscheme's highlight groups (incline, bufferline, lualine `auto`), so
it follows whatever rex applies. Don't add a theme back here.

The installers carry TEMPORARY convergent cleanups for what older versions linked
(`~/.local/bin/theme`, `~/.config/ghostty/themes`, `~/.claude/themes/*.json`, and a
`custom:<id>` Claude Code `theme` naming one of the removed themes). They only remove
symlinks that point into this repo (`unlink_ours` in `lib.sh`), so anything rex writes
there is left alone.

### The per-machine split

Some things are versioned, some deliberately are not:

| Versioned | Per-machine |
|---|---|
| `zsh/.zshrc` | `~/.zshrc.local` (sourced last) |
| `zsh/.zshenv` | `~/.zshenv.local` (sourced last) |
| `zsh/.zprofile` | `~/.zprofile.local` (sourced last) |
| `ghostty/config.ghostty` | `~/.config/ghostty/config.local` (`config-file`, wins; the font and its size, seeded once from `ghostty/config.local.default`) |
| `git/.gitignore_global` | `~/.gitconfig` (not symlinked at all) |
| `claude/CLAUDE.md` | `~/.claude/settings.json` |
| `claude/install/*` | `~/.claude/skills/`, `~/.claude/projects/*/memory/` |
