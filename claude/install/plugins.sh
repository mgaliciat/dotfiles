# shellcheck shell=bash
# ─── Claude Code: marketplace plugins ───
#
# Mechanism 3 of 3 (see claude/install/README.md). No binaries, no jq: the Claude
# Code CLI does all the work (clones the marketplace, installs the plugin, writes
# extraKnownMarketplaces + enabledPlugins into settings.json).
# It is the cheapest way to add new skills/hooks — two lines.
#
# Sourced by install.sh and install-linux.sh — NOT a standalone executable.
# install-windows.ps1 replicates this by hand (PowerShell cannot source bash);
# there the block must run AFTER the script writes settings.json, or our write
# clobbers the enabledPlugins the CLI just put there.

# $1 = marketplace URL, $2 = plugin@marketplace, $3 = human-readable name.
#
# FULL https:// URL, never the `owner/repo` shorthand: the shorthand clones over
# SSH (git@github.com:...) and fails on a fresh machine with no SSH key registered
# on GitHub (verified by comparing the clone log of both forms).
#
# `</dev/null` on both commands: running install.sh in a real terminal, one of
# them hangs waiting for an invisible interactive prompt. Closed stdin → EOF → the
# command continues with its default (same fix as in binaries.sh).
#
# Idempotence: handled by the CLI itself (verified by running both commands twice
# in a row — the second detects "already on disk" / "already installed", it does
# not fail nor duplicate), so we invoke them on every run with no guard.
_claude_plugin_install() {
  local url="$1" plugin="$2" label="$3"

  if claude plugin marketplace add "$url" >/dev/null 2>&1 </dev/null; then
    echo "✓ $label: marketplace added (or already there)"
  else
    echo "⚠️  could not add the $label marketplace — check by hand"
  fi

  # Scope `-s user`: active in ALL projects, not just this repo.
  if claude plugin install "$plugin" -s user >/dev/null 2>&1 </dev/null; then
    echo "✓ $label: plugin installed (or already there)"
  else
    echo "⚠️  could not install $label — check by hand (claude plugin install $plugin)"
  fi
}

if ! command -v claude >/dev/null 2>&1; then
  echo "ℹ️  claude not detected in PATH — skipping plugins"
  return 0 2>/dev/null || exit 0
fi

# ── ponytail and andrej-karpathy-skills: retired, and uninstalled ──
# Both used to be installed from here. Dropping the install calls left them
# active on every machine that already had them, so this takes them back off.
# Guarded on the CLI's own lists: `uninstall` and `marketplace remove` exit 1
# both when there is nothing to remove and when they fail.
# TEMPORARY: delete once every machine has run this version.
#
# $1 = plugin@marketplace, $2 = human-readable name.
_claude_plugin_retire() {
  local plugin="$1" market="${1#*@}" label="$2" cache

  if claude plugin list 2>/dev/null </dev/null | grep -F "$plugin" >/dev/null; then
    if claude plugin uninstall "$plugin" -s user >/dev/null 2>&1 </dev/null; then
      echo "✓ $label: plugin uninstalled"
    else
      echo "⚠️  could not uninstall $label — by hand: claude plugin uninstall $plugin"
    fi
  fi
  if claude plugin marketplace list 2>/dev/null </dev/null | grep -E "[[:space:]]$market\$" >/dev/null; then
    if claude plugin marketplace remove "$market" >/dev/null 2>&1 </dev/null; then
      echo "✓ $label: marketplace removed"
    else
      echo "⚠️  could not remove its marketplace — by hand: claude plugin marketplace remove $market"
    fi
  fi
  # The CLI leaves the downloaded copy behind.
  cache="$HOME/.claude/plugins/cache/$market"
  if [[ -d "$cache" ]]; then
    rm -rf "$cache"
    echo "✓ $label: removed $cache"
  fi
}

_claude_plugin_retire "ponytail@ponytail" "ponytail"
_claude_plugin_retire "andrej-karpathy-skills@karpathy-skills" "andrej-karpathy-skills"

# What ponytail's hooks wrote outside the plugin dir: mode flags and config.
for _pony_left in "$HOME"/.claude/.ponytail-* \
                  "$HOME/.claude/ponytail-modes" \
                  "${XDG_CONFIG_HOME:-$HOME/.config}/ponytail"; do
  if [[ -e "$_pony_left" || -L "$_pony_left" ]]; then
    rm -rf "$_pony_left"
    echo "✓ ponytail: removed $_pony_left"
  fi
done
unset _pony_left

# ── no plugins installed right now ──
# The mechanism stays — adding one is a single
# _claude_plugin_install call with the full https:// marketplace URL, the
# `plugin@marketplace` id from the repo's .claude-plugin/marketplace.json (NOT
# from its README, which often lags a transfer), and a label.
