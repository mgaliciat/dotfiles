#!/usr/bin/env bash
# Symlinks dotfiles into their expected locations.
# Idempotent: backs up existing files before linking.

set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d_%H%M%S)"

# link(), link_portable(), install_claude() and the bootstraps, shared with
# install-linux.sh.
source "$DOTFILES/scripts/lib.sh"

# zsh, git, lazygit, ~/.local/bin tools — the list is in lib.sh so
# both installers link the same set.
link_portable

# The Ghostty config is retired: these links would dangle. The app and
# ~/.config/ghostty/config.local (a real file, edited per machine) are left
# alone. TEMPORARY: delete once every machine has run this version.
GHOSTTY_DIR="$HOME/Library/Application Support/com.mitchellh.ghostty"
unlink_ours "$GHOSTTY_DIR/config.ghostty"
unlink_ours "$GHOSTTY_DIR/shaders"
unlink_ours "$HOME/.config/ghostty/themes"

# ─── theme ────────────────────────────────────────────────────
# Nothing here: colours are rex's job, outside this repo. No versioned config selects a theme.

# Caps Lock → Option: System Settings → Keyboard → Keyboard Shortcuts →
# Modifier Keys → Caps Lock = Option ⌥. It is per-device and per-machine, not
# versionable; that is why it lives in the UI and not in the repo.
# Not Karabiner-Elements: its virtual HID only supports the generic ansi/iso
# layouts, which swaps <> with |° on the MacBook built-in keyboard + Latin
# American layout.

# ~/.gitconfig is NOT symlinked — each machine keeps its own 100%
# (credentials, 1Password vaults, signing keys are per-machine).

# Claude Code: all per-machine, not versioned. settings.json is NOT symlinked
# (it is 100% each host's own, like ~/.gitconfig): permissions/UI diverge per
# machine and symlinking it would drag personal state into a public repo.
#
# skills/ is not symlinked either. ~/.claude/skills is the REAL path where
# Claude Code reads the user's skills, and its content (the `learned` skill that
# Claude writes, whatever `/plugin` or a CLI drops there) is
# 100% per-machine. A symlink into the repo buys nothing, and a `git add -f` or
# a loosened .gitignore would leak personal state into a public repo.
#
# memory/ is NOT symlinked, for a DIFFERENT reason: Claude Code derives the
# project-id from the REAL path of the directory (e.g. working in ~/dotfiles it
# uses ...projects/-Users-foo-dotfiles/memory), so a symlink there points at
# the wrong path and is ignored. Memory is per-project and Claude Code handles
# it on its own.

# ─── dependencies (Homebrew) ──────────────────────────────────
# Auto-installs whatever is missing. Idempotent: re-runs detect what is already
# installed and skip it. If there is no brew, it prints how to install it and
# ends without failing the script.
# It goes BEFORE the settings.json blocks below: those use jq (installed here) —
# if they ran first, on a fresh machine they would silently skip and only apply
# on the second run.
if command -v brew >/dev/null 2>&1; then
  REQUIRED_FORMULAE=(
    zsh-syntax-highlighting
    zsh-autosuggestions
    zsh-history-substring-search
    eza
    bat
    fd
    ripgrep
    gomi                  # `rm` with trash + interactive restore (alias `gm`)
    zoxide
    fzf
    jq                    # required by claude/install/settings.sh
    gh                    # GitHub CLI
    ghq                   # clone manager — $GHQ_ROOT tree, and the source the Ctrl+F widget lists
    git-delta
    pyenv
    lazygit
    # Trigram-indexed grep (microsoft/tgrep). It is NOT an `rg` drop-in — the
    # README says so itself — so nothing here aliases or replaces ripgrep, and
    # `rg` stays what Claude Code's Grep tool and telescope shell out to.
    # What it buys is a persistent index + server (`tgrep index .`, then
    # `tgrep serve .`, index in `.tgrep/`), which only pays off on trees far
    # larger than anything in ~/Developer: measured here on the biggest one
    # (console, 594 indexed files) it is 6.9ms vs ripgrep's 12.6ms per search
    # — a 5.7ms difference, for an 8 MB index and a daemon per repo. Installed
    # for the checkouts where that ratio inverts (kernel/gecko-scale), not as
    # a replacement for the everyday search.
    tgrep
  )
  REQUIRED_CASKS=(
    1password-cli         # `op` — a cask on Homebrew, not a formula (lives in Caskroom)
    # Terminal fonts. No config here names one: the terminal picks its own.
    # Recursive, iA Writer Mono, Intel One Mono, Datatype, Google Sans Code and
    # Paper Mono are NOT Nerd Fonts; the prompt, eza and lazygit draw icons, so
    # with one of those as primary the terminal needs an NF family to fall back to.
    font-google-sans-code
    font-0xproto-nerd-font
    font-maple-mono-nf
    font-plemol-jp-nf
    font-monaspace-nf
    font-ia-writer-mono
    font-caskaydia-cove-nerd-font   # Cascadia Code NF
    font-intel-one-mono
    font-datatype
    font-lilex-nerd-font
    font-recursive
    font-paper-mono
  )

  MISSING_FORMULAE=()
  for pkg in "${REQUIRED_FORMULAE[@]}"; do
    brew list --formula "$pkg" >/dev/null 2>&1 || MISSING_FORMULAE+=("$pkg")
  done

  MISSING_CASKS=()
  for pkg in "${REQUIRED_CASKS[@]}"; do
    brew list --cask "$pkg" >/dev/null 2>&1 || MISSING_CASKS+=("$pkg")
  done

  if [[ ${#MISSING_FORMULAE[@]} -gt 0 ]]; then
    echo ""
    echo "→ Installing missing formulae: ${MISSING_FORMULAE[*]}"
    brew install "${MISSING_FORMULAE[@]}" \
      || echo "⚠️  brew install failed for some formulae — re-run ./install.sh or install them by hand"
  fi

  if [[ ${#MISSING_CASKS[@]} -gt 0 ]]; then
    echo ""
    echo "→ Installing missing casks: ${MISSING_CASKS[*]}"
    brew install --cask "${MISSING_CASKS[@]}" \
      || echo "⚠️  brew install --cask failed for some casks — re-run ./install.sh or install them by hand"
  fi

  if [[ ${#MISSING_FORMULAE[@]} -eq 0 && ${#MISSING_CASKS[@]} -eq 0 ]]; then
    echo "✓ All Homebrew dependencies are already installed"
  fi
else
  echo ""
  echo "⚠️  Homebrew not detected — skipping dependency auto-install."
  echo "   To install it:"
  echo "     /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
  echo "   Then re-run: ./install.sh"
fi

# ─── Claude Code ──────────────────────────────────────────────
# Three mechanisms, one per file, split by WHO writes to settings.json: us with
# jq (settings.sh), the external binary in its own setup command (binaries.sh),
# or the plugin CLI (plugins.sh). The full detail — and which mechanism to use
# to add something new — is in claude/install/README.md.
#
# Sourced in a load-bearing order by install_claude (scripts/lib.sh). It goes
# AFTER the Homebrew block: settings.sh needs jq.
install_claude

# ─── tmux: retired ────────────────────────────────────────────
# tmux/ used to live here: every terminal tab started inside it, and it hosted
# craftzdog's tmux-claude-hatch, cloned into tmux/plugins/. What an earlier run
# left on the machine comes back off: the ~/.config/tmux link, only while it
# still points into this repo, and the plugin clone, which was untracked and
# would otherwise keep tmux/ in the working tree after the pull.
#
# The formula stays (`brew uninstall tmux` if nothing else wants it), and so
# does a running server: this may well be running inside it. Its config is
# gone from disk, so it is worth ending by hand.
if [[ -L "$HOME/.config/tmux" && "$(readlink "$HOME/.config/tmux")" == "$DOTFILES/tmux" ]]; then
  rm "$HOME/.config/tmux" && echo "✓ tmux: ~/.config/tmux link removed"
fi
if [[ -d "$DOTFILES/tmux/plugins/tmux-claude-hatch/.git" ]]; then
  rm -rf "$DOTFILES/tmux/plugins/tmux-claude-hatch" && echo "✓ tmux: tmux-claude-hatch clone removed"
fi
rmdir "$DOTFILES/tmux/plugins" "$DOTFILES/tmux" 2>/dev/null || true
if command -v tmux >/dev/null 2>&1 && tmux info >/dev/null 2>&1; then
  echo "⚠️  a tmux server is still running with the retired config — \`tmux kill-server\` once nothing in it is needed"
fi

# ─── Mouser ───────────────────────────────────────────────────
# Mouser (TomBadash/Mouser) — button remapping for Logitech mice without
# Logi Options+. It is NOT in REQUIRED_CASKS because there is no cask: neither
# homebrew/cask nor a tap ships it, only release zips. So it comes from the
# latest GitHub release, one zip per arch.
#
# Guarded on the .app existing: deliberately NOT convergent —
# Mouser checks for its own updates, and bumping the version is the user's
# call. curl does not set com.apple.quarantine, so there is no Gatekeeper
# prompt; the Accessibility grant it needs is still a click in System Settings.
if [[ ! -d "/Applications/Mouser.app" ]]; then
  if [[ "$(uname -m)" == "arm64" ]]; then
    MOUSER_ZIP="Mouser-macOS.zip"
  else
    MOUSER_ZIP="Mouser-macOS-intel.zip"
  fi
  MOUSER_TMP="$(mktemp -d)"
  echo ""
  echo "→ Installing Mouser from github.com/TomBadash/Mouser ($MOUSER_ZIP)"
  if curl -fsSL -o "$MOUSER_TMP/$MOUSER_ZIP" \
       "https://github.com/TomBadash/Mouser/releases/latest/download/$MOUSER_ZIP" \
     && ditto -x -k "$MOUSER_TMP/$MOUSER_ZIP" "$MOUSER_TMP/x"; then
    # The .app may sit at the zip's root or one folder down.
    MOUSER_APP="$(find "$MOUSER_TMP/x" -maxdepth 2 -name 'Mouser.app' -type d -print -quit)"
    if [[ -n "$MOUSER_APP" ]]; then
      mv "$MOUSER_APP" /Applications/
      echo "✓ Mouser installed — grant it Accessibility in System Settings → Privacy & Security"
    else
      echo "⚠️  Mouser.app not found inside $MOUSER_ZIP — install it by hand"
    fi
  else
    echo "⚠️  Mouser download failed — re-run ./install.sh or install it by hand"
  fi
  rm -rf "$MOUSER_TMP"
fi
# Its config is a plain JSON file, and Mouser saves it atomically while keeping
# a symlinked config.json a symlink, so it is linked like any other config.
link "$DOTFILES/mouser/config.json" "$HOME/Library/Application Support/Mouser/config.json"

echo ""
echo "✅ Done. Next steps:"
echo "   1. If this machine has its own credentials/env vars: create ~/.zshenv.local"
echo "   2. If this machine has its own aliases/functions: create ~/.zshrc.local"
echo "   3. Open a new shell: exec zsh"
