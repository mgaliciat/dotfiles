# macOS

Full stack: zsh, lazygit, Claude Code, fonts. Entry point
`./install.sh`. Read [`README.md`](README.md) in this folder first for the
per-machine files and the two silent guards.

## Prerequisites

- **Xcode Command Line Tools** (gives you `git`): `xcode-select --install`.
- **Homebrew.** Without it the installer only symlinks, prints the install
  command and stops short of every dependency.

  ```bash
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  ```

- **Claude Code**. Neither installer installs it.
- **1Password** running, only if this machine signs commits through
  `op-ssh-sign`. Unrelated to the installer; it bites on the first `git commit`.
- **Rust toolchain via rustup**, only for Rust work — the installer never
  touches it.

## First install

1. Clone and run. Any path works (the scripts locate themselves); `~/dotfiles`
   is the convention the docs assume.

   ```bash
   git clone https://github.com/mgaliciat/dotfiles.git ~/dotfiles
   cd ~/dotfiles
   ./install.sh
   ```

   What it does, in order:
   - symlinks the portable set (`.zshrc`, `.zshenv`, `.zprofile`,
     `.gitignore_global`, lazygit, `~/.local/bin/{claude-api-env,claude-wt}`),
     and drops the links of the retired Ghostty and nvim configs (the apps stay);
   - installs the missing Homebrew formulae and casks (fonts included);
   - configures Claude Code: `settings.json` keys (additive, guarded), the
     `CLAUDE.md` / statusline / hook symlinks,
     and takes `rtk`, `codebase-memory-mcp`, `gh-stack`, `context7` and the `ponytail` and
     `andrej-karpathy-skills` plugins back off a machine an earlier version put
     them on (hooks, binaries, skills, data dirs);
   - takes tmux back off a machine an earlier version set it up on: the
     `~/.config/tmux` link and the tmux-claude-hatch clone (the formula stays);
   - installs Mouser and links its config.

   On a machine that already has a `~/.zprofile` (OrbStack writes its init line
   there), the run moves it aside as `~/.zprofile.backup.<ts>` like any other
   real file. Put what it held into `~/.zprofile.local`, which `.zprofile`
   sources last:

   ```bash
   echo 'source ~/.orbstack/shell/init.zsh 2>/dev/null || :' >> ~/.zprofile.local
   ```

   Leave out Homebrew's `eval "$(/opt/homebrew/bin/brew shellenv)"`, which its
   installer asks for in the same file. `zsh/path.zsh` already
   puts `/opt/homebrew/{bin,sbin}` on PATH, and re-prepending them last would
   put Homebrew's `python3` ahead of the pyenv shims.

   From then on a tool that appends to `~/.zprofile` writes into the versioned
   file and shows up in `git status`: move its line to `~/.zprofile.local`,
   revert the repo file, and turn off that tool's automatic shell setup if it
   has one, or the line comes back.

2. Bring the per-machine git config: `~/.gitconfig` with an `[include]` of
   `~/.gitconfig.local` as its **last** line, identity and signing in the
   `.local`. Neither file is in the repo.

   Three keys the repo leans on and no installer can set, since nothing here owns
   that file:

   ```bash
   git config --global core.editor vim
   git config --global pull.rebase true
   git config --global core.excludesfile ~/.gitignore_global
   ```

   `core.excludesfile` is what turns on `git/.gitignore_global`: the installer
   only symlinks it to `~/.gitignore_global`, and git never reads that path
   unless the key names it (its default is `~/.config/git/ignore`).

   `pull.rebase` is where rebase-by-default lives: lazygit dropped its own
   `git.pull.mode` and now honours git's, so `lazygit/config.yml` documents the
   key but cannot carry it. `core.editor` is what `git commit` without `-m` and
   an interactive rebase open — lazygit itself no longer depends on it, it
   states `os.editPreset` outright.

3. If this machine talks to an API gateway:

   ```bash
   install -m 600 /dev/null ~/.claude/claude-api.env
   cat >> ~/.claude/claude-api.env <<'EOF'
   ANTHROPIC_BASE_URL=https://<gateway>
   ANTHROPIC_AUTH_TOKEN=…
   EOF
   ```

   Real `ANTHROPIC_*` names, passed through verbatim. `ANTHROPIC_BASE_URL` is
   the one required key; without it `claude --api` refuses to launch.

4. `exec zsh`.

5. **Caps Lock → Option**: System Settings → Keyboard → Keyboard Shortcuts →
   Modifier Keys. Per device, not in the repo. Do not use Karabiner for this on
   a Latin American layout — it swaps `<>` with `|°`.

## Verify

```bash
readlink ~/.zshrc ~/.zprofile ~/.local/bin/claude-api-env   # all into the repo
readlink ~/.claude/CLAUDE.md ~/.claude/hooks/no-bash-edits.py
ls ~/.claude/skills/logbook 2>/dev/null                             # prints nothing: retired, the run unlinks it
claude mcp list | grep -E 'context7|codebase-memory'                # prints nothing: retired, the run unregisters them
command -v rtk codebase-memory-mcp                                  # prints nothing: retired, the run uninstalls them
claude plugin list | grep -E 'ponytail|karpathy'                    # prints nothing: retired, same
tgrep --version                                                     # brew formula; index/serve are per-repo, opt-in
```

## Re-run after a pull

```bash
cd ~/dotfiles && git pull && ./install.sh && exec zsh
```

Then the reload table in the folder README.

## Troubleshooting

- **`claude --api` says the env file is missing.** Step 3 above. The path can be
  overridden with `CLAUDE_API_ENV_FILE` for a second gateway.
- **`git commit` fails with "1Password: Could not connect to socket".** The
  1Password app is not running (the browser helper alone is not enough):
  `open -a 1Password`.

## Undo

Every file the installer replaced is beside its symlink as
`<file>.backup.<ts>`. Remove the symlink, move the backup back. Homebrew
packages stay.
