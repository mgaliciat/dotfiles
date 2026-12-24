# shellcheck shell=bash
# Shared by install.sh (macOS) and install-linux.sh. Sourced, not executed:
# it expects $DOTFILES and $TS from the parent installer.

# The installer's own PATH. On a fresh machine it runs from a shell that has
# not sourced zsh/path.zsh yet, and the runbook says to leave out Homebrew's
# `brew shellenv`, so neither /opt/homebrew/bin nor ~/.local/bin is there:
# `command -v brew` fails and every dependency is skipped, and a binary just
# installed into ~/.local/bin is not found by the step that registers it (so
# the next run downloads it again). Same order as path.zsh: ~/.local/bin
# first, then Homebrew. ~/.local/bin goes in even before it exists, since the
# installers create it and fill it.
for _dir in /home/linuxbrew/.linuxbrew/sbin /home/linuxbrew/.linuxbrew/bin \
            /opt/homebrew/sbin /opt/homebrew/bin "$HOME/.local/bin"; do
  [[ -d $_dir || $_dir == "$HOME/.local/bin" ]] || continue
  case ":$PATH:" in
    *":$_dir:"*) ;;
    *) PATH="$_dir:$PATH" ;;
  esac
done
unset _dir
export PATH

# Symlink $1 → $2, backing up whatever was there first. Idempotent: an existing
# symlink is replaced silently, a real file is moved aside with a timestamp so a
# fresh machine never loses a config it already had.
#
# A missing source is a soft failure checked BEFORE touching $dst: `ln -s`
# happily creates a dangling link, so a renamed repo path would otherwise
# replace a working config with a broken one and still print ✓.
link() {
  local src="$1" dst="$2"
  if [[ ! -e "$src" ]]; then
    echo "⚠️  missing $src — not linking $dst"
    return 0
  fi
  if [[ -L "$dst" ]]; then
    rm "$dst"
  elif [[ -e "$dst" ]]; then
    echo "→ backing up existing $dst to $dst.backup.$TS"
    mv "$dst" "$dst.backup.$TS"
  fi
  mkdir -p "$(dirname "$dst")"
  ln -s "$src" "$dst"
  echo "✓ $dst → $src"
}

# Remove $1 only when it is a symlink into this repo. For convergent cleanup of
# a path the repo used to link and no longer ships: on a machine that ran an
# older version the link DANGLES, and a dangling link where another tool wants
# to write (rex, for the theme paths) fails it. A real file or dir, or a link
# pointing anywhere else, belongs to someone else and is left alone.
unlink_ours() {
  local dst="$1"
  [[ -L "$dst" ]] || return 0
  case "$(readlink "$dst")" in
    "$DOTFILES"/*) rm -f "$dst"; echo "✓ removed stale symlink $dst" ;;
  esac
}

# The portable symlink set — everything that lands in the same place on mac
# and Linux. Lives here so that adding a file to the repo is ONE edit, not one
# per installer. install.sh adds the mac-only Mouser config on top;
# install-linux.sh adds nothing.
#
# ~/.local/bin entries are tools that must resolve by NAME, not by repo path,
# from non-interactive shells too (scripts, hooks): ~/.local/bin is first on
# PATH via zsh/.zshenv, which every zsh sources.
link_portable() {
  link "$DOTFILES/zsh/.zshrc"             "$HOME/.zshrc"
  link "$DOTFILES/zsh/.zshenv"            "$HOME/.zshenv"
  link "$DOTFILES/zsh/.zprofile"          "$HOME/.zprofile"
  link "$DOTFILES/git/.gitignore_global"  "$HOME/.gitignore_global"
  link "$DOTFILES/lazygit/config.yml"     "$HOME/.config/lazygit/config.yml"
  link "$DOTFILES/scripts/claude-api-env" "$HOME/.local/bin/claude-api-env"
  link "$DOTFILES/scripts/claude-wt"      "$HOME/.local/bin/claude-wt"
  # The `theme` switcher is gone (themes are rex's now).
  # TEMPORARY: delete once every machine has run this version.
  unlink_ours "$HOME/.local/bin/theme"
  # So is the nvim config. Same terms.
  unlink_ours "$HOME/.config/nvim"
}

# Claude Code: three mechanisms, one file each, split by WHO writes to
# settings.json — us with jq (settings.sh), the external binary in its own
# setup command (binaries.sh), the plugin CLI (plugins.sh). Same on every
# platform that can run bash, hence one call here instead of three `source`
# lines per installer. Detail in claude/install/README.md.
#
# The order is fixed by contract: settings.sh first, since binaries.sh rewrites
# settings.json through its `_settings_apply`.
#
# Call it AFTER the platform's package block: settings.sh needs jq, and on a
# fresh machine running first would silently skip every settings.json write
# until the second run.
install_claude() {
  source "$DOTFILES/claude/install/settings.sh"
  source "$DOTFILES/claude/install/binaries.sh"
  source "$DOTFILES/claude/install/plugins.sh"
}
