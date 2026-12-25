# Claude Code pieces for NATIVE Windows (no WSL2 — WSL2 uses
# install-linux.sh, which already detects it and gives specific hints).
#
# Intentionally narrow scope: zsh does not run natively on Windows, so
# this script is NOT a port of the rest of the dotfiles — see CLAUDE.md, the
# "per-machine split" section. It covers only:
#   - symlinks for claude/statusline-command.ps1 and claude/statusline.ps1,
#     claude/CLAUDE.md, and git/.gitignore_global
#   - statusLine (+ refreshInterval), base permissions, attribution,
#     outputStyle, fallbackModel, autoContinueAtUsageLimit,
#     preferredNotifChannel, the PowerShell-tool and experimental-feature env
#     vars in settings.json (CI checks this list against settings.sh)
#     (equivalent to the jq blocks in install.sh/install-linux.sh, native JSON here)
#   - the cleanup of the retired logbook plugin: its links and its PostToolUse hook
#   - the cleanup of rtk, which an earlier version installed (twin of binaries.sh)
#   - the cleanup of codebase-memory-mcp and gh-stack, same story
#   - the cleanup of the ponytail and andrej-karpathy-skills plugins (twin of plugins.sh)
#   - the context7 HTTP-endpoint MCP — mechanism 2, credential from an env var
#   - Nerd Fonts (the ONE stack layer that DOES exist on Windows: Windows
#     Terminal, unlike zsh — so the fonts install.sh puts on the Mac
#     are useful here too). Maple + Monaspace via scoop; PlemolJP by direct
#     download (not in any scoop bucket). Best-effort, both guarded/try-catch.
#   - the font on that same layer (Windows Terminal), and the REST of
#     its look — font size, opacity + acrylic,
#     cursor shape, padding, bell, history, contrast ($WtAppearance).
#     Additive-only. No colour scheme: themes are rex's job, outside this repo.
#   - Windows Terminal keybindings for Claude (ctrl+shift+l / ctrl+shift+y), on
#     the one layer this box shares.
#     ctrl+shift+ is the ONLY safe family in a terminal — see $WtBinds.
#
# Those bullets are the three mechanisms of claude/install/ (settings.sh /
# binaries.sh / plugins.sh) replicated by hand: PowerShell cannot source the bash
# scripts. If you touch something over there, check whether it applies here.
#
# What is still deliberately ABSENT vs install.sh, and why: zsh
# and its symlinks (does not run natively), the shell tools behind their aliases
# (eza/bat/fd/gomi/zoxide/fzf — no zsh to alias them from), 1password-cli
# (nothing in this repo references `op`), the scripts/ tools install.sh puts on
# ~/.local/bin (claude-api-env, claude-wt: bash scripts, and claude-wt's
# picker is fzf; WSL2 gets both from install-linux.sh), and the
# rest of install.sh's fonts (the ones below are what Windows Terminal needs).
#
# Usage: open PowerShell (5.1 or pwsh 7+) in this folder and run
#   ./install-windows.ps1
# If it errors with an execution policy problem:
#   PowerShell -ExecutionPolicy Bypass -File .\install-windows.ps1
#
# Symlinks on Windows require Developer Mode enabled (Settings >
# Privacy & security > For developers) or running as Administrator. If that is
# not available, the script falls back to copying the file (it warns on screen)
# — future `git pull`s will not propagate until you enable Developer Mode and
# re-run the script.

$ErrorActionPreference = "Stop"

$Dotfiles  = $PSScriptRoot
$ClaudeDir = Join-Path $HOME ".claude"
New-Item -ItemType Directory -Path $ClaudeDir -Force | Out-Null

# True if $a and $b have identical content (recursively for dirs) -- used to make
# the no-Developer-Mode copy path IDEMPOTENT: without it, every re-run backs up and
# re-copies our own prior copy, piling up `.backup.<timestamp>` files beside the
# real one. Same content -> no-op. The dir arm covers a directory target (a
# skill dir), whose `.backup` copies would otherwise load as phantom skills.
function Test-SameContent {
    param([string]$A, [string]$B)
    $la = Test-Path $A -PathType Leaf; $lb = Test-Path $B -PathType Leaf
    if ($la -and $lb) { return (Get-FileHash $A).Hash -eq (Get-FileHash $B).Hash }
    if ((Test-Path $A -PathType Container) -and (Test-Path $B -PathType Container)) {
        $h = { param($root) Get-ChildItem $root -Recurse -File | ForEach-Object {
            "$($_.FullName.Substring($root.Length))|$((Get-FileHash $_.FullName).Hash)" } | Sort-Object }
        return ((& $h $A) -join "`n") -eq ((& $h $B) -join "`n")
    }
    return $false
}

# Run a native command (claude/rtk/scoop/mklink...) reporting success via its exit
# code, WITHOUT letting stderr kill the script. Under this script's
# $ErrorActionPreference='Stop', PowerShell 5.1 turns ANY stderr write by a native
# exe into a TERMINATING NativeCommandError -- even through 2>&1 -- and `claude mcp
# get` (server absent) / `claude plugin add` ("already installed") write to stderr
# on perfectly benign paths. Flip EAP to Continue for just the call and return the
# exit code; it never throws. Output is swallowed unless the caller passes a [ref] to receive it
# (stdout lines as strings and stderr lines as ErrorRecords, interleaved;
# stringify before matching).
#
# $LASTEXITCODE is zeroed first, both through `$global:`. A PowerShell SCRIPT (scoop is
# one) sets it only when it calls `exit`, so without the reset a script that simply
# finishes would report whatever the previous native command left behind. Plain
# `$LASTEXITCODE = 0` here would create a function-local shadow that the native
# call never updates.
#
# The scriptblock runs in a child of THIS function's scope, so it resolves the
# caller's variables dynamically -- and a caller variable named like one of the
# locals below would be shadowed by it. Hence the unusual names.
function Invoke-Native {
    param([scriptblock]$Cmd, [ref]$NativeOutputRef)
    $NativePrevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $global:LASTEXITCODE = 0
        $NativeLines = @(& $Cmd 2>&1)
        if ($NativeOutputRef) { $NativeOutputRef.Value = $NativeLines }
        return $global:LASTEXITCODE
    }
    catch {
        # A command that cannot even start (not found, blocked by policy) is a
        # failure like any non-zero exit, not a reason to kill the installer.
        if ($NativeOutputRef) { $NativeOutputRef.Value = @("$_") }
        return 1
    }
    finally { $ErrorActionPreference = $NativePrevEap }
}

# Append $Dir to the user PATH (persistent) and to this process's PATH, once.
# Compared entry by entry, not as a substring of the whole string: `-like "*$Dir*"`
# would match `...\tgrep` inside `...\tgrep2` and read `[` in a path as a wildcard. An
# empty user PATH must not become ";<dir>" either -- hence the join over the
# non-empty entries.
function Add-UserPath {
    param([string]$Dir)
    $Entries = @([Environment]::GetEnvironmentVariable("PATH", "User") -split ';' | Where-Object { $_ })
    if ($Entries | Where-Object { $_.TrimEnd('\') -eq $Dir.TrimEnd('\') }) { return }
    $NewUserPath = (@($Entries) + $Dir) -join ';'
    [Environment]::SetEnvironmentVariable("PATH", $NewUserPath, "User")
    $env:PATH = "$env:PATH;$Dir"
    Write-Host "OK  $Dir added to the user PATH"
}

function Set-DotfileSymlink {
    param([string]$Source, [string]$Destination)

    # Get-Item, NOT Test-Path: Test-Path follows the link and answers $false for a
    # DANGLING symlink, so the stale link would stay in place, mklink would fail
    # on it, and the fallback would copy the file onto the broken link.
    $existing = Get-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.LinkType -eq "SymbolicLink") {
            # .Delete() drops a DIRECTORY symlink's reparse point WITHOUT recursing
            # into the target -- `Remove-Item` on a dir symlink can delete the target's
            # contents (here: the versioned skill files in the repo). Safe for files too.
            $existing.Delete()
        } elseif (Test-SameContent $Destination $Source) {
            # Our own prior copy, unchanged (no Developer Mode -> we copy, not link).
            # DELETE rather than return: enabling Developer Mode later has to be able to
            # UPGRADE that copy into a real symlink, and an early return would freeze
            # it as a copy forever. No backup --
            # the content is identical to the repo by definition, and if the symlink
            # below still fails, the catch copies it straight back.
            Remove-Item $Destination -Recurse -Force
        } else {
            # Back up into ~/.claude/backups/, NOT next to $Destination: a `.backup`
            # sitting beside a symlinked skill dir would itself be loaded as a skill.
            $backupRoot = Join-Path $ClaudeDir "backups"
            New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
            $backup = Join-Path $backupRoot "$(Split-Path $Destination -Leaf).backup.$(Get-Date -Format 'yyyyMMdd_HHmmss')"
            Write-Host "-> backing up existing $Destination to $backup"
            Move-Item $Destination $backup
        }
    }

    # `mklink`, NOT `New-Item -ItemType SymbolicLink`: Windows PowerShell 5.1 (the
    # only PowerShell guaranteed present) predates the unprivileged-symlink flag, so
    # New-Item demands Administrator even with Developer Mode ON -- which is the whole
    # point of turning it on. cmd's mklink does pass SYMBOLIC_LINK_FLAG_ALLOW_
    # UNPRIVILEGED_CREATE, so it is the only way a normal user gets a real link here.
    # /D for a directory target.
    $mkArgs = @()
    if (Test-Path $Source -PathType Container) { $mkArgs += "/D" }
    $mkArgs += @($Destination, $Source)

    # mklink reports failure on stderr, which this script's $ErrorActionPreference
    # ='Stop' would turn into a terminating NativeCommandError -- hence Invoke-Native.
    if ((Invoke-Native { cmd /c mklink @mkArgs }) -eq 0) {
        Write-Host "OK  $Destination -> $Source"
    } else {
        Write-Host "!!  could not symlink $Destination (enable Developer Mode: Settings > System > For developers)" -ForegroundColor Yellow
        Write-Host "    copying instead -- future 'git pull's will not propagate until you re-run this script" -ForegroundColor Yellow
        # -Recurse so a directory target copies its contents, not just an empty
        # dir. Harmless/ignored for a single-file target.
        Copy-Item $Source $Destination -Recurse -Force
    }
}

# ─── symlinks ──────────────────────────────────────────────────
# The .PS1 status lines, not the .sh: on native Windows there is no bash to run
# the shell scripts (the only `bash` on PATH is WSL's) and no jq for them to
# call, so the .sh files are dead weight here. Each .ps1 is a port of its .sh;
# mac/Linux symlink the .sh files from their own installers. Same pair as
# settings.sh: statusline-command (the default, edited with `/statusline`) and
# statusline (the alternative).
Set-DotfileSymlink (Join-Path $Dotfiles "claude\statusline-command.ps1") (Join-Path $ClaudeDir "statusline-command.ps1")
Set-DotfileSymlink (Join-Path $Dotfiles "claude\statusline.ps1") (Join-Path $ClaudeDir "statusline.ps1")
Set-DotfileSymlink (Join-Path $Dotfiles "claude\CLAUDE.md")      (Join-Path $ClaudeDir "CLAUDE.md")

# ~/.claude/skills/ stays per-machine (`learned`, …): nothing of
# ours is linked into it any more, but the cleanups below sweep it.
#
# Keep the assignment up here, not inside a later block: with
# $ErrorActionPreference = "Stop", `Join-Path $null` throws and everything after
# it (Nerd Fonts, the Windows Terminal font and keybindings)
# silently stops installing.
$SkillsDir = Join-Path $ClaudeDir "skills"
New-Item -ItemType Directory -Path $SkillsDir -Force | Out-Null
$HooksDir = Join-Path $ClaudeDir "hooks"
New-Item -ItemType Directory -Path $HooksDir -Force | Out-Null

# Convergent cleanup of the retired logbook plugin, twin of the block in
# settings.sh. plugins\logbook is gone from the repo (the project is
# deprecated), so the links an earlier run made into
# ~/.claude/skills/, Antigravity's ~/.gemini/config/plugins/ and ~/.claude/hooks/
# dangle. Only a link whose target is inside this repo goes; .Delete(), not
# Remove-Item, which recurses into a directory symlink's target. The hook entry
# in settings.json is stripped in the settings block below.
# TEMPORARY: delete once every machine has run this version.
foreach ($LogbookPath in @(
    (Join-Path $SkillsDir "logbook"),
    (Join-Path $HOME ".gemini\config\plugins\logbook"),
    (Join-Path $HooksDir "logbook.ps1")
)) {
    $LogbookItem = Get-Item -LiteralPath $LogbookPath -Force -ErrorAction SilentlyContinue
    if ($LogbookItem -and $LogbookItem.LinkType -eq "SymbolicLink" -and
        "$($LogbookItem.Target)".StartsWith($Dotfiles, [StringComparison]::OrdinalIgnoreCase)) {
        $LogbookItem.Delete()
        Write-Host "OK  removed logbook symlink $LogbookPath"
    }
}

# ─── convergent cleanup: the agent-teams skill and agents ───
# Twin of the block in settings.sh. Sweeps DANGLING symlinks to the `team` skill
# and three agent definitions the repo does not ship (the env flags are written
# further down, these files are not) -- a dangling skill dir is one Claude Code
# tries to load and cannot. $AgentsDir is only swept, never created.
#
# ReparsePoint-guarded and .Delete() rather than Remove-Item, for the same two
# reasons the pre-rename cleanup further down gives: a real per-machine file of
# that name is left alone, and Remove-Item on a directory symlink recurses into
# the target and would wipe the repo's own files.
#
# TEMPORARY: delete once every machine has run this version.
$AgentsDir = Join-Path $ClaudeDir "agents"
foreach ($StaleAgentPath in @(
    (Join-Path $SkillsDir "team"),
    (Join-Path $AgentsDir "scope-guard.md"),
    (Join-Path $AgentsDir "regression-watch.md"),
    (Join-Path $AgentsDir "teammate-base.md")
)) {
    $StaleAgentItem = Get-Item -LiteralPath $StaleAgentPath -Force -ErrorAction SilentlyContinue
    if ($StaleAgentItem -and $StaleAgentItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        $StaleAgentItem.Delete()
        Write-Host "OK  removed agent-teams symlink $StaleAgentPath"
    }
}

# Convergent cleanup of the Claude Code colour themes, twin of the block in
# settings.sh. An older version linked claude\themes\*.json into
# ~/.claude/themes/; themes are rex's now, so those links dangle. Only a link
# whose target is inside this repo goes -- anything rex or `/theme` wrote there
# is left alone. .Delete(), same reason as the cleanup above.
# TEMPORARY: delete once every machine has run this version.
$ClaudeThemesDir = Join-Path $ClaudeDir "themes"
foreach ($ThemeItem in @(Get-ChildItem -LiteralPath $ClaudeThemesDir -Filter *.json -Force -ErrorAction SilentlyContinue)) {
    if ($ThemeItem.LinkType -eq "SymbolicLink" -and "$($ThemeItem.Target)".StartsWith($Dotfiles, [StringComparison]::OrdinalIgnoreCase)) {
        $ThemeItem.Delete()
        Write-Host "OK  removed stale theme symlink $($ThemeItem.FullName)"
    }
}

# Convergent cleanup of `wiki` and `bitacora`, the logbook plugin's pre-rename
# names: those symlinks dangle where present -- a dangling skill dir is a skill
# Claude Code tries to load and cannot. ReparsePoint-guarded so a REAL
# per-machine dir carrying one of those names is never touched, and .Delete() not
# Remove-Item for the same reason Set-DotfileSymlink uses it: Remove-Item on a
# directory symlink recurses into the target and would wipe the repo's own files.
# TEMPORARY: delete once every machine has run this version.
foreach ($StalePath in @(
    (Join-Path $SkillsDir "bitacora"),
    (Join-Path $SkillsDir "wiki"),
    (Join-Path $HooksDir  "bitacora.ps1")
)) {
    $StaleItem = Get-Item -LiteralPath $StalePath -Force -ErrorAction SilentlyContinue
    if ($StaleItem -and $StaleItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        $StaleItem.Delete()
        Write-Host "OK  removed pre-rename symlink $StalePath"
    }
}

# The one NON-Claude symlink from install.sh that is portable here: git runs
# natively on Windows, unlike zsh. Inert on its own -- it only
# takes effect once ~/.gitconfig points at it (`[core] excludesfile`), which is
# per-machine and NOT versioned, exactly as on mac. Linking it anyway means that
# when you do write that gitconfig, the file is already there and tracks the repo.
Set-DotfileSymlink (Join-Path $Dotfiles "git\.gitignore_global") (Join-Path $HOME ".gitignore_global")

# ─── settings.json: statusLine + base permissions ──────────────
# Additive-only, same as install.sh/install-linux.sh: if the key already exists
# (you built your own config by hand on this machine) it is not touched.
$SettingsPath = Join-Path $ClaudeDir "settings.json"
#
# ReadAllText(..., UTF8), not `Get-Content -Raw` -- same reason as the Windows
# Terminal block far below: PS 5.1 reads a BOM-less file as CP-1252, and the
# WriteAllText at the end of this block writes UTF-8, so the pair corrupts every
# non-ASCII byte a little more on each run.
$Settings = if (Test-Path $SettingsPath) {
    [System.IO.File]::ReadAllText($SettingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
} else {
    [PSCustomObject]@{}
}

if ($Settings.PSObject.Properties.Name -contains "statusLine") {
    Write-Host "OK  statusLine already set in settings.json -- leaving it alone"
} else {
    # Invoke the .ps1 through powershell.exe (guaranteed present) with an ABSOLUTE
    # path: unlike the mac/Linux `~/.claude/statusline.sh`, we cannot rely on `~`
    # expanding here (powershell -File does not tilde-expand, and the caller may be
    # cmd). settings.json is per-machine anyway, so baking $HOME\.claude is fine.
    # -NoProfile keeps it fast on every render; -ExecutionPolicy Bypass runs the
    # unsigned script regardless of the machine's policy.
    $StatuslinePs1 = Join-Path $ClaudeDir "statusline-command.ps1"
    $Settings | Add-Member -NotePropertyName "statusLine" -NotePropertyValue ([PSCustomObject]@{
        type    = "command"
        command = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$StatuslinePs1`""
    })
    Write-Host "OK  statusLine added to settings.json (powershell -> statusline-command.ps1)"
}

# A machine still on exactly the command this script used to write -- the old
# default, so never a hand-picked value -- moves to statusline-command.ps1, the
# way settings.sh moves an exact 60 off refreshInterval. Anything else is left
# alone, so keeping statusline.ps1 means spelling its command differently (pwsh
# instead of powershell, say).
$OldStatusline = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $ClaudeDir "statusline.ps1")`""
if ($Settings.statusLine -is [PSCustomObject] -and $Settings.statusLine.command -eq $OldStatusline) {
    $Settings.statusLine.command = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $ClaudeDir "statusline-command.ps1")`""
    Write-Host "OK  statusLine moved from statusline.ps1 to statusline-command.ps1"
}

# Keyed on the NESTED field, not on `.statusLine` -- mirror of settings.sh. The
# guard above is satisfied by ANY pre-existing statusLine, so a machine that
# already had one would otherwise never get the interval. Runs second so it lands
# on the object the block above may have just created.
#
# Without it the status line re-renders on EVENTS only, and the `↻` countdown to
# the 5h rate-limit reset freezes while the session is idle -- which is exactly
# when you are looking at it. 60s because the countdown is rendered in minutes.
#
# The type check is not paranoia about our own write: it guards a hand-edited
# settings.json where statusLine is a bare string. Add-Member on a string throws,
# and with $ErrorActionPreference='Stop' that kills the whole installer.
if ($Settings.statusLine -isnot [PSCustomObject]) {
    Write-Host "i   statusLine is not an object in settings.json -- skipping refreshInterval"
} elseif ($Settings.statusLine.PSObject.Properties.Name -contains "refreshInterval") {
    Write-Host "OK  statusLine.refreshInterval already set in settings.json -- leaving it alone"
} else {
    # 60, not the 1 settings.sh writes: neither .ps1 animates (statusline.ps1
    # drops the .sh's bar animation), and a PowerShell start every second costs
    # far more than bash + jq does.
    $Settings.statusLine | Add-Member -NotePropertyName "refreshInterval" -NotePropertyValue 60
    Write-Host "OK  statusLine.refreshInterval added to settings.json (60s)"
}

if (-not ($Settings.PSObject.Properties.Name -contains "permissions")) {
    $Settings | Add-Member -NotePropertyName "permissions" -NotePropertyValue ([PSCustomObject]@{})
}

# The lists come from claude/install/permissions.json -- the same file the bash
# side reads with jq. Single source of truth, so adding a permission never
# leaves the other platform silently behind.
#
# Same merge as settings.sh: "allow" only when the machine has none, "ask" and
# "deny" unioned with the repo's rules on every run, "retired" rules removed
# from all three. Existing entries keep their order; new ones append.
# -cnotcontains, not -notcontains: PowerShell compares case-INSENSITIVELY by
# default, and `fd *-x *` / `fd *-X *` are two different rules.
$Permissions = Get-Content (Join-Path $Dotfiles "claude\install\permissions.json") -Raw | ConvertFrom-Json
$Retired = @($Permissions.retired)
$PermsBefore = $Settings.permissions | ConvertTo-Json -Depth 5 -Compress

$Allow = if ($Settings.permissions.PSObject.Properties.Name -contains "allow") {
    @($Settings.permissions.allow)
} else {
    @($Permissions.allow)
}
$Settings.permissions | Add-Member -Force -NotePropertyName "allow" `
    -NotePropertyValue @($Allow | Where-Object { $Retired -cnotcontains $_ })

foreach ($List in "ask", "deny") {
    $Current = @()
    if ($Settings.permissions.PSObject.Properties.Name -contains $List) {
        $Current = @($Settings.permissions.$List | Where-Object { $Retired -cnotcontains $_ })
    }
    $Missing = @($Permissions.$List | Where-Object { $Current -cnotcontains $_ })
    $Settings.permissions | Add-Member -Force -NotePropertyName $List -NotePropertyValue @($Current + $Missing)
}

if (($Settings.permissions | ConvertTo-Json -Depth 5 -Compress) -ceq $PermsBefore) {
    Write-Host "OK  permissions already current (allow kept, ask/deny include the repo's rules)"
} else {
    Write-Host "OK  permissions updated (ask/deny unioned with permissions.json, retired rules removed)"
}

# ─── attribution: no Co-Authored-By trailer (mirror of settings.sh) ───
# `attribution.commit` / `.pr` override the text Claude Code appends to commit
# messages and PR bodies; an EMPTY STRING is the documented sentinel for "hide it
# entirely", not a no-op and not the same as omitting the key (which means "use
# the default trailer"). Supersedes `includeCoAuthoredBy`, deprecated in the
# CLI -- don't set it beside it. The prose half of this rule lives in
# claude/CLAUDE.md, symlinked above; both are needed (setting stops the harness
# injecting the trailer, prose stops it being written by hand).
#
# Per-FIELD guard for the same reason as refreshInterval: a settings.json that
# already has the object for one field would otherwise never get the other. The
# type check guards a hand-edited file where `attribution` is not an object --
# Add-Member would throw and, under $ErrorActionPreference='Stop', kill the run.
if (-not ($Settings.PSObject.Properties.Name -contains "attribution")) {
    $Settings | Add-Member -NotePropertyName "attribution" -NotePropertyValue ([PSCustomObject]@{})
}
if ($Settings.attribution -isnot [PSCustomObject]) {
    Write-Host "i   attribution is not an object in settings.json -- leaving it alone"
} else {
    foreach ($AttrField in @("commit", "pr")) {
        if ($Settings.attribution.PSObject.Properties.Name -contains $AttrField) {
            Write-Host "OK  attribution.$AttrField already set in settings.json -- leaving it alone"
        } else {
            $Settings.attribution | Add-Member -NotePropertyName $AttrField -NotePropertyValue ""
            Write-Host "OK  attribution.$AttrField added to settings.json (empty = no trailer)"
        }
    }
}

# ─── outputStyle: Concise (mirror of settings.sh) ───
# The one lever that edits Claude Code's SYSTEM PROMPT rather than appending to
# it. `Concise` is built-in: result first, no preamble, no narration -- same
# engineering work, full detail when asked for it, and errors / security warnings
# / destructive-action confirmations are never shortened.
#
# Not a custom style in ~/.claude/output-styles/ on purpose: a custom one DROPS
# the built-in software-engineering instructions unless `keep-coding-instructions:
# true`, which is a bad trade for a tone tweak. Rules about how code gets written
# go in claude/CLAUDE.md (symlinked above) -- that's the documented split.
#
# Needs Claude Code >= 2.1.237; on an older CLI an unknown style falls back to
# Default, so no version gate is needed. Guarded like the rest, and `/config`
# writes the user's pick to the project-local settings.local.json, which outranks
# this file anyway.
if ($Settings.PSObject.Properties.Name -contains "outputStyle") {
    Write-Host "OK  outputStyle already set in settings.json -- leaving it alone"
} else {
    $Settings | Add-Member -NotePropertyName "outputStyle" -NotePropertyValue "Concise"
    Write-Host "OK  outputStyle added to settings.json (Concise)"
}

# ─── fallbackModel / autoContinueAtUsageLimit / preferredNotifChannel (mirror of settings.sh) ───
# The three platform-neutral keys settings.sh writes, guarded the same way.
# The rationale is in settings.sh; the short version --
#   fallbackModel: the model that takes over when the primary is overloaded.
#     The schema wants an ARRAY even for one entry; a bare string is silently
#     ignored, which is the whole reason the value is spelled out here.
#   autoContinueAtUsageLimit: resume by itself when the usage window resets
#     instead of parking on a dialog nobody is watching.
#   preferredNotifChannel: `terminal_bell` is the one channel every terminal
#     has; `auto` detects the terminal from the environment and guesses wrong
#     often enough that the explicit value is the safer default.
foreach ($Pair in @(
    @{ Name = "fallbackModel";            Value = @("sonnet");     Label = "fallbackModel (sonnet)" },
    @{ Name = "autoContinueAtUsageLimit"; Value = $true;           Label = "autoContinueAtUsageLimit" },
    @{ Name = "preferredNotifChannel";    Value = "terminal_bell"; Label = "preferredNotifChannel (terminal_bell)" }
)) {
    if ($Settings.PSObject.Properties.Name -contains $Pair.Name) {
        Write-Host "OK  $($Pair.Label) already set in settings.json -- leaving it alone"
    } else {
        $Settings | Add-Member -NotePropertyName $Pair.Name -NotePropertyValue $Pair.Value
        Write-Host "OK  $($Pair.Label) added to settings.json"
    }
}

# ─── convergent cleanup: the env vars earlier versions wrote ───
# Mirror of the block in settings.sh, plus CLAUDE_CODE_USE_POWERSHELL_TOOL, which
# only this script wrote. Nothing is written into `env` any more: observer agents
# block watching pull requests from Claude Code, and the rest were experiments or
# pins of defaults (the PowerShell tool is already on by default for
# claude.ai/Console accounts). Each key goes only when it still holds the exact
# value we wrote -- anything else was set by hand and stays -- and `env` itself
# only if that leaves it empty.
# TEMPORARY: delete once every machine has run this version.
if (($Settings.PSObject.Properties.Name -contains "env") -and ($Settings.env -is [PSCustomObject])) {
    $StaleEnv = @{
        CLAUDE_CODE_USE_POWERSHELL_TOOL          = "1"
        CLAUDE_CODE_EXPERIMENTAL_OBSERVER_AGENTS = "1"
        CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS     = "1"
        CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS     = "6"
        CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH     = "3"
        CLAUDE_CODE_THRIFTY_SONIC                = "0"
    }
    foreach ($Name in $StaleEnv.Keys) {
        if (($Settings.env.PSObject.Properties.Name -contains $Name) -and
            ($Settings.env.$Name -ceq $StaleEnv[$Name])) {
            $Settings.env.PSObject.Properties.Remove($Name)
            Write-Host "OK  env.$Name removed from settings.json"
        }
    }
    if (@($Settings.env.PSObject.Properties).Count -eq 0) {
        $Settings.PSObject.Properties.Remove("env")
    }
}

# ─── convergent cleanup: the logbook PostToolUse hook ───────────
# Twin of the jq block in settings.sh. Earlier versions registered logbook.ps1
# (and, before the rename, bitacora.ps1) as a PostToolUse hook that reminded the
# model to write the vault entry after each commit. The plugin and its script
# are gone, so the entry would fail on every call. Matched on the script name;
# every other PostToolUse entry is kept.
# TEMPORARY: delete once every machine has run this version.
if (($Settings.PSObject.Properties.Name -contains "hooks") -and
    ($Settings.hooks.PSObject.Properties.Name -contains "PostToolUse")) {
    $KeptHooks = @(@($Settings.hooks.PostToolUse) | Where-Object {
        -not (@($_.hooks) | Where-Object { [string]$_.command -match '(logbook|bitacora)\.ps1' })
    })
    if ($KeptHooks.Count -ne @($Settings.hooks.PostToolUse).Count) {
        if ($KeptHooks.Count -eq 0) {
            $Settings.hooks.PSObject.Properties.Remove("PostToolUse")
            if (@($Settings.hooks.PSObject.Properties).Count -eq 0) {
                $Settings.PSObject.Properties.Remove("hooks")
            }
        } else {
            $Settings.hooks.PostToolUse = $KeptHooks
        }
        Write-Host "OK  logbook hook stripped from settings.json"
    }
}

$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($SettingsPath, ($Settings | ConvertTo-Json -Depth 10), $Utf8NoBom)

# ─── rtk: retired, and uninstalled (twin of binaries.sh) ────────
# rtk used to be installed here from its release zip, with a copied config.toml.
# This takes it back off a machine that had it -- the why and the order live in
# binaries.sh. TEMPORARY, same terms.
$RtkDir = Join-Path $env:LOCALAPPDATA "Programs\rtk"
$RtkExe = Join-Path $RtkDir "rtk.exe"
$RtkCmd = Get-Command rtk -ErrorAction SilentlyContinue
if ($RtkCmd) { $RtkUninstallExe = $RtkCmd.Source } else { $RtkUninstallExe = $RtkExe }
if (Test-Path $RtkUninstallExe) {
    if ((Invoke-Native { & $RtkUninstallExe init --global --uninstall }) -eq 0) {
        Write-Host "OK  rtk: its own uninstall ran (hook, RTK.md, settings.json entry)"
    } else {
        Write-Host "!!  rtk init --global --uninstall failed -- the cleanup below still runs" -ForegroundColor Yellow
    }
}

# Re-read, not $Settings: rtk's uninstall may just have rewritten the file.
# Matched on the command like the bash side: `rtk hook claude` and the legacy
# rtk-rewrite.sh. Whole entries go, the way _settings_strip_hooks drops them.
if (Test-Path $SettingsPath) {
    $RtkSettings = [System.IO.File]::ReadAllText($SettingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $RtkStripped = $false
    if ($RtkSettings.PSObject.Properties.Name -contains "hooks") {
        foreach ($HookEvent in @($RtkSettings.hooks.PSObject.Properties)) {
            $Kept = @(@($HookEvent.Value) | Where-Object {
                -not (@($_.hooks) | Where-Object { [string]$_.command -match 'rtk(\.exe)?"? hook claude|rtk-rewrite\.sh' })
            })
            if ($Kept.Count -eq @($HookEvent.Value).Count) { continue }
            $RtkStripped = $true
            if ($Kept.Count -eq 0) {
                $RtkSettings.hooks.PSObject.Properties.Remove($HookEvent.Name)
            } else {
                $RtkSettings.hooks.($HookEvent.Name) = $Kept
            }
        }
    }
    if ($RtkStripped) {
        [System.IO.File]::WriteAllText($SettingsPath, ($RtkSettings | ConvertTo-Json -Depth 10), $Utf8NoBom)
        Write-Host "OK  rtk hooks stripped from settings.json"
    }
}
foreach ($RtkFile in @((Join-Path $ClaudeDir "RTK.md"),
                       (Join-Path $HooksDir "rtk-rewrite.sh"),
                       (Join-Path $HooksDir ".rtk-hook.sha256"))) {
    Remove-Item $RtkFile -Force -ErrorAction SilentlyContinue
}

# The binary dir this script created, and its user PATH entry (compared entry by
# entry, for the reason Add-UserPath gives). An rtk elsewhere on PATH (winget,
# cargo) was not put there by this repo: reported and left alone.
if (Test-Path $RtkDir) {
    Remove-Item $RtkDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "OK  rtk: removed $RtkDir"
}
$RtkPathEntries = @([Environment]::GetEnvironmentVariable("PATH", "User") -split ';' | Where-Object { $_ })
$KeptEntries = @($RtkPathEntries | Where-Object { $_.TrimEnd('\') -ne $RtkDir.TrimEnd('\') })
if ($KeptEntries.Count -ne $RtkPathEntries.Count) {
    [Environment]::SetEnvironmentVariable("PATH", ($KeptEntries -join ';'), "User")
    $env:PATH = (@($env:PATH -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ne $RtkDir.TrimEnd('\') }) -join ';')
    Write-Host "OK  $RtkDir removed from the user PATH"
}
$RtkLeft = Get-Command rtk -ErrorAction SilentlyContinue
if ($RtkLeft) {
    Write-Host "!!  rtk is still on PATH at $($RtkLeft.Source) -- not installed by this repo, remove it by hand" -ForegroundColor Yellow
}

# rtk's own dirs: config (RoamingAppData) and data (LocalAppData) -- config.toml
# and its backups, filters.toml, the tracking db, the tee spool.
foreach ($RtkData in @((Join-Path $env:APPDATA "rtk"), (Join-Path $env:LOCALAPPDATA "rtk"))) {
    if (Test-Path $RtkData) {
        Remove-Item $RtkData -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "OK  rtk: removed $RtkData"
    }
}

# ─── codebase-memory-mcp: retired, and uninstalled (twin of binaries.sh) ───
# This script used to install its `-ui-` build into ~/.local/bin. TEMPORARY,
# same terms as rtk above.
$CbmDir = Join-Path $env:USERPROFILE ".local\bin"
$CbmExe = Join-Path $CbmDir "codebase-memory-mcp.exe"
$Cbm = if (Test-Path $CbmExe) { $CbmExe } else { (Get-Command codebase-memory-mcp -ErrorAction SilentlyContinue).Source }
if ($Cbm) {
    if ((Invoke-Native { $null | & $Cbm uninstall -y }) -eq 0) {
        Write-Host "OK  codebase-memory-mcp: its own uninstall ran (MCP server, hooks, skill)"
    } else {
        Write-Host "!!  codebase-memory-mcp uninstall failed -- the cleanup below still runs" -ForegroundColor Yellow
    }
}
if ((Get-Command claude -ErrorAction SilentlyContinue) -and
    (Invoke-Native { $null | claude mcp get codebase-memory-mcp }) -eq 0) {
    if ((Invoke-Native { $null | claude mcp remove codebase-memory-mcp -s user }) -eq 0) {
        Write-Host "OK  codebase-memory-mcp: MCP server unregistered"
    } else {
        Write-Host "!!  could not unregister it -- by hand: claude mcp remove codebase-memory-mcp" -ForegroundColor Yellow
    }
}

# Its hooks. settings.json is re-read, not taken from $Settings: the uninstall
# may just have rewritten it.
if (Test-Path $SettingsPath) {
    $CbmSettings = [System.IO.File]::ReadAllText($SettingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $CbmStripped = $false
    if ($CbmSettings.PSObject.Properties.Name -contains "hooks") {
        # $HookEvent, not $Event: $Event is a PowerShell automatic variable.
        foreach ($HookEvent in @($CbmSettings.hooks.PSObject.Properties)) {
            $Kept = @()
            foreach ($Entry in @($HookEvent.Value)) {
                $EntryHooks = @(@($Entry.hooks) | Where-Object { [string]$_.command -notmatch 'hooks[\\/]cbm-' })
                if ($EntryHooks.Count -ne @($Entry.hooks).Count) { $CbmStripped = $true }
                if ($EntryHooks.Count -gt 0) {
                    $Entry.hooks = $EntryHooks
                    $Kept += $Entry
                }
            }
            if ($Kept.Count -eq 0) {
                $CbmSettings.hooks.PSObject.Properties.Remove($HookEvent.Name)
            } else {
                $CbmSettings.hooks.($HookEvent.Name) = $Kept
            }
        }
    }
    if ($CbmStripped) {
        [System.IO.File]::WriteAllText($SettingsPath, ($CbmSettings | ConvertTo-Json -Depth 10), $Utf8NoBom)
        Write-Host "OK  codebase-memory-mcp hooks stripped from settings.json"
    }
}
Remove-Item (Join-Path $HooksDir "cbm-*") -Force -ErrorAction SilentlyContinue

# Binary, version stamp, skill and index cache. A running server (or the shared
# daemon) holds the .exe open, so it is stopped first. ~/.local/bin stays on the
# user PATH: other tools use it.
Get-Process -Name "codebase-memory-mcp" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
$CbmCache = if ($env:CBM_CACHE_DIR) { $env:CBM_CACHE_DIR } else { Join-Path $env:USERPROFILE ".cache\codebase-memory-mcp" }
foreach ($CbmLeft in @($CbmExe,
                       "$CbmExe.old",
                       (Join-Path $CbmDir ".codebase-memory-mcp-ui"),
                       $CbmCache) +
                     @(Get-ChildItem $SkillsDir -Filter "codebase-memory*" -Force -ErrorAction SilentlyContinue |
                       ForEach-Object { $_.FullName })) {
    if (-not (Test-Path $CbmLeft)) { continue }
    Remove-Item $CbmLeft -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path $CbmLeft) {
        Write-Host "!!  codebase-memory-mcp: could not remove $CbmLeft (in use?) -- close Claude Code and re-run" -ForegroundColor Yellow
    } else {
        Write-Host "OK  codebase-memory-mcp: removed $CbmLeft"
    }
}

# ─── tgrep (trigram-indexed grep) ───────────────────────────────
# Mirror of the `tgrep` entry in install.sh's REQUIRED_FORMULAE — the caveats
# live there and are not repeated: it is NOT an `rg` drop-in, and it earns its
# place only on trees far larger than anything in ~/Developer.
#
# Homebrew has a formula; Windows has nothing (no winget, no scoop bucket), so
# this is the release zip.
#
# Three things about that release:
#
#  1. The asset name carries the version (`tgrep-v1.0.4-<triple>.zip`), so
#     `latest/download/<asset>` cannot be spelled without already knowing the
#     tag. Hence the API call, matching the font helper further down.
#  2. `checksums.txt` exists in the release and covers ONLY the four .tar.gz
#     assets — the two `-pc-windows-msvc.zip` files are absent from it (checked
#     against v1.0.4). There is nothing to verify a Windows download against,
#     so there is no hash check here.
#  3. The zip has `tgrep.exe` at its root, no wrapper directory, so it expands
#     straight into the target dir.
$TgrepDir = Join-Path $env:LOCALAPPDATA "Programs\tgrep"
$TgrepExe = Join-Path $TgrepDir "tgrep.exe"

$TgrepCmd = Get-Command tgrep -ErrorAction SilentlyContinue
if (-not $TgrepCmd -and -not (Test-Path $TgrepExe)) {
    Write-Host ""
    Write-Host "-> Installing tgrep"
    $TmpZip = Join-Path $env:TEMP "tgrep.zip"
    try {
        $Triple = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "aarch64-pc-windows-msvc" } else { "x86_64-pc-windows-msvc" }
        $rel = Invoke-RestMethod "https://api.github.com/repos/microsoft/tgrep/releases/latest" -Headers @{ "User-Agent" = "dotfiles" }
        $Pattern = [regex]::Escape($Triple) + '\.zip$'
        $asset = $rel.assets | Where-Object { $_.name -match $Pattern } | Select-Object -First 1
        if (-not $asset) { throw "no tgrep asset for $Triple in the latest release" }
        Invoke-WebRequest $asset.browser_download_url -OutFile $TmpZip
        New-Item -ItemType Directory -Path $TgrepDir -Force | Out-Null
        Expand-Archive -Path $TmpZip -DestinationPath $TgrepDir -Force
    } catch {
        Write-Host "!!  tgrep install failed: $_" -ForegroundColor Yellow
    } finally {
        Remove-Item $TmpZip -Force -ErrorAction SilentlyContinue
    }
}

if ($TgrepCmd) { $TgrepExe = $TgrepCmd.Source }

if (Test-Path $TgrepExe) {
    Add-UserPath $TgrepDir
    $TgrepVerOut = @()
    if ((Invoke-Native { & $TgrepExe --version } ([ref]$TgrepVerOut)) -eq 0) {
        Write-Host "OK  tgrep installed ($(@($TgrepVerOut | ForEach-Object { "$_" }) -join ' '))"
    } else {
        Write-Host "!!  tgrep is present but '$TgrepExe --version' failed -- check by hand" -ForegroundColor Yellow
    }
}

# ─── marketplace plugins (mechanism 3) ──────────────────────────
# Port of claude/install/plugins.sh — PowerShell cannot source bash, so it is
# replicated. `claude plugin` is the same cross-platform CLI and it writes
# extraKnownMarketplaces + enabledPlugins into settings.json on its own; we do
# not touch the file here (that is why this block goes AFTER the WriteAllText
# above: if we wrote $Settings afterwards, we would clobber what the CLI put
# there).
#
# Full https:// URL, NOT the owner/repo shorthand: the shorthand clones over SSH
# and fails on a fresh machine with no key registered on GitHub. Idempotent: the
# second run detects "already installed" and does not duplicate.
#
# `$null |` closes stdin so no command can hang on an invisible interactive
# prompt (equivalent to the `</dev/null` in plugins.sh).
function Install-ClaudePlugin {
    param([string]$Url, [string]$Plugin, [string]$Label)

    if ((Invoke-Native { $null | claude plugin marketplace add $Url }) -eq 0) {
        Write-Host "OK  ${Label}: marketplace added (or already there)"
    } else {
        Write-Host "!!  could not add the $Label marketplace -- check by hand" -ForegroundColor Yellow
    }

    # Scope `-s user`: active in ALL projects, not just this repo.
    if ((Invoke-Native { $null | claude plugin install $Plugin -s user }) -eq 0) {
        Write-Host "OK  ${Label}: plugin installed (or already there)"
    } else {
        Write-Host "!!  could not install $Label -- check by hand (claude plugin install $Plugin)" -ForegroundColor Yellow
    }
}

# ─── context7 MCP (mechanism 2 — twin of binaries.sh) ───────────
# Hosted HTTP server (current library docs) — register the endpoint, no binary.
# Key from the ENVIRONMENT (a Windows user env var: `setx CONTEXT7_API_KEY <key>`),
# never the repo. Header is `CONTEXT7_API_KEY: <key>`, not Authorization/Bearer.
# No key -> skip cleanly. Idempotent via `claude mcp get`; a ROTATED key needs
# `claude mcp remove context7 -s user` first.
if ((Get-Command claude -ErrorAction SilentlyContinue) -and $env:CONTEXT7_API_KEY) {
    if ((Invoke-Native { claude mcp get context7 }) -eq 0) {
        Write-Host "OK  context7: already registered"
    } elseif ((Invoke-Native { $null | claude mcp add --transport http context7 https://mcp.context7.com/mcp -s user --header "CONTEXT7_API_KEY: $env:CONTEXT7_API_KEY" }) -eq 0) {
        Write-Host "OK  context7: MCP server registered (user scope)"
    } else {
        Write-Host "!!  context7 registration failed -- check by hand (claude mcp add ...)" -ForegroundColor Yellow
    }
} elseif (-not $env:CONTEXT7_API_KEY) {
    Write-Host "i   context7: skipped (no CONTEXT7_API_KEY env var -- setx CONTEXT7_API_KEY <key>)"
}

# ─── ponytail and andrej-karpathy-skills: retired, and uninstalled ───
# Twin of the block in plugins.sh. Guarded on the CLI's own lists: `uninstall`
# and `marketplace remove` exit 1 both when there is nothing to remove and when
# they fail. TEMPORARY, same terms.
function Uninstall-ClaudePlugin {
    param([string]$Plugin, [string]$Label)
    $Market = ($Plugin -split '@')[1]

    $PluginList = @()
    [void](Invoke-Native { $null | claude plugin list } ([ref]$PluginList))
    if (@($PluginList | Where-Object { "$_".Contains($Plugin) }).Count -gt 0) {
        if ((Invoke-Native { $null | claude plugin uninstall $Plugin -s user }) -eq 0) {
            Write-Host "OK  ${Label}: plugin uninstalled"
        } else {
            Write-Host "!!  could not uninstall $Label -- by hand: claude plugin uninstall $Plugin" -ForegroundColor Yellow
        }
    }
    $MarketList = @()
    [void](Invoke-Native { $null | claude plugin marketplace list } ([ref]$MarketList))
    if (@($MarketList | Where-Object { "$_" -match "\s$([regex]::Escape($Market))\s*$" }).Count -gt 0) {
        if ((Invoke-Native { $null | claude plugin marketplace remove $Market }) -eq 0) {
            Write-Host "OK  ${Label}: marketplace removed"
        } else {
            Write-Host "!!  could not remove its marketplace -- by hand: claude plugin marketplace remove $Market" -ForegroundColor Yellow
        }
    }
}

if (Get-Command claude -ErrorAction SilentlyContinue) {
    Uninstall-ClaudePlugin "ponytail@ponytail" "ponytail"
    Uninstall-ClaudePlugin "andrej-karpathy-skills@karpathy-skills" "andrej-karpathy-skills"

    # The CLI leaves the downloaded copies behind, and ponytail's hooks wrote mode
    # flags and a config dir outside the plugin.
    $PonyFlags = @(Get-ChildItem $ClaudeDir -Filter ".ponytail-*" -Force -ErrorAction SilentlyContinue |
                   ForEach-Object { $_.FullName })
    foreach ($PluginLeft in @((Join-Path $ClaudeDir "plugins\cache\ponytail"),
                              (Join-Path $ClaudeDir "plugins\cache\karpathy-skills"),
                              (Join-Path $ClaudeDir "ponytail-modes"),
                              (Join-Path $env:APPDATA "ponytail")) + $PonyFlags) {
        if (-not (Test-Path $PluginLeft)) { continue }
        Remove-Item $PluginLeft -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path $PluginLeft) {
            Write-Host "!!  could not remove $PluginLeft (in use?) -- close Claude Code and re-run" -ForegroundColor Yellow
        } else {
            Write-Host "OK  removed $PluginLeft"
        }
    }
}

# No plugins installed right now. Install-ClaudePlugin stays for the next one --
# same reasoning as the bash side (claude/install/plugins.sh).

# ─── gh-stack: retired, and uninstalled (twin of binaries.sh) ───
# The `gh` extension for stacked PRs and its skill. TEMPORARY, same terms.
if (Get-Command gh -ErrorAction SilentlyContinue) {
    $GhExts = @()
    [void](Invoke-Native { gh extension list } ([ref]$GhExts))
    if (@($GhExts | ForEach-Object { "$_" }) -match 'github/gh-stack') {
        if ((Invoke-Native { $null | gh extension remove stack }) -eq 0) {
            Write-Host "OK  gh-stack: extension removed"
        } else {
            Write-Host "!!  gh extension remove stack failed -- run it by hand" -ForegroundColor Yellow
        }
    }
}
$GhStackSkill = Join-Path $SkillsDir "gh-stack"
if (Test-Path $GhStackSkill) {
    if (Get-Command npx -ErrorAction SilentlyContinue) {
        [void](Invoke-Native { $null | npx -y skills@latest remove gh-stack -g -y })
    }
    # It may be a link into ~/.agents: .Delete() drops the link, never its target.
    $GhStackItem = Get-Item -LiteralPath $GhStackSkill -Force -ErrorAction SilentlyContinue
    if ($GhStackItem -and $GhStackItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        $GhStackItem.Delete()
    } elseif ($GhStackItem) {
        Remove-Item $GhStackSkill -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host "OK  gh-stack: skill removed"
}

# ─── Nerd Fonts via scoop ───────────────────────────────────────
# The subset of install.sh's REQUIRED_CASKS that (a) is an actual Nerd Font and
# (b) exists in scoop's `nerd-fonts` bucket: Maple Mono NF and Monaspace NF, both
# fallback coverage. Manifest names verified against the bucket, not guessed -- a
# typo would 404, not silently fall back. The primary
# ($WtFont below) is PlemolJP Console NF, and it is NOT in the bucket
# (it self-patches, it is not one of ryanoasis's fonts), so it is installed
# separately below by direct download. iA Writer Mono is left out -- it is not a
# Nerd Font.
#
# Guarded on scoop, NOT auto-installed: scoop's own installer refuses to run
# under an elevated shell, and this script may be running as Administrator (for
# the symlinks). Installing it here would break exactly when symlinks needed
# admin. If scoop is missing we print the one-liner and skip — best-effort, same
# tone as the rest of the script. scoop itself is idempotent (re-runs say
# "already installed"), so no guard around the install call.
#
# Through Invoke-Native although scoop is a PowerShell script, not an exe: a
# Write-Error inside it would otherwise be terminating under this script's EAP.
# `bucket add` is not branched on -- re-adding an existing bucket is not a
# failure worth reporting, and a bucket that truly failed to add surfaces as the
# install failing.
if (Get-Command scoop -ErrorAction SilentlyContinue) {
    Write-Host ""
    Write-Host "-> Installing Nerd Fonts via scoop"
    [void](Invoke-Native { scoop bucket add nerd-fonts })
    if ((Invoke-Native { scoop install nerd-fonts/Maple-Mono-NF nerd-fonts/Monaspace-NF }) -eq 0) {
        Write-Host "OK  Nerd Fonts installed (or already there)"
    } else {
        Write-Host "!!  scoop install of the Nerd Fonts failed -- check by hand (scoop install nerd-fonts/Maple-Mono-NF nerd-fonts/Monaspace-NF)" -ForegroundColor Yellow
    }
    Write-Host "    Set one in Windows Terminal: Settings > profile > Appearance > Font face"
    Write-Host "    Family names: 'Maple Mono NF', 'Monaspace ... NF' (check the exact"
    Write-Host "    name in the font viewer -- Nerd Fonts sometimes rename, e.g. MonaspiceNe)"
} else {
    Write-Host "i   scoop not found -- skipping Nerd Fonts. To get them, install scoop"
    Write-Host "    (https://scoop.sh) in a NON-admin shell, then re-run this script:"
    Write-Host "      Set-ExecutionPolicy -Scope CurrentUser RemoteSigned; irm get.scoop.sh | iex"
}

# ─── fonts by direct download (not in scoop) ────────────────────
# Two fonts this repo wants are absent from scoop's nerd-fonts bucket, for
# opposite reasons: PlemolJP self-patches its own Nerd Font build (it is not one
# of ryanoasis's), and Google Sans Code is not a Nerd Font at all. Both install
# the tgrep way: download the official release zip and register the .ttf per-user
# under %LOCALAPPDATA% (no admin needed, unlike the system Fonts dir).
# Independent of scoop — runs either way. Best-effort: on failure, print the
# manual link and continue.
#
# Both asset names embed the version, so — like tgrep's — we cannot use latest/download/<fixed-name>; we ask the API for the latest asset
# matching a pattern. The registry VALUE name is just a label; the family name
# Windows Terminal shows comes from the font's own name table, so the file
# basename as label is fine.
#
# ⚠️ Re-running while the font is IN USE (the terminal you are typing in is
# rendering with it) fails on Copy-Item with "being used by another process".
# That is benign — the file on disk is already the one we would copy — and it is
# why this is best-effort rather than a hard failure.
function Install-FontFromRelease {
    param(
        [string]$Repo,          # owner/name on GitHub
        [string]$AssetPattern,  # regex matched against the release asset names
        [string]$Label          # human name for the log lines
    )
    $Zip = $null; $Dst = $null
    try {
        Write-Host ""
        Write-Host "-> Installing $Label font (direct download)"
        $rel = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers @{ "User-Agent" = "dotfiles" }
        $asset = $rel.assets | Where-Object { $_.name -match $AssetPattern } | Select-Object -First 1
        if (-not $asset) { throw "no asset matching $AssetPattern in the latest release" }
        $Zip = Join-Path $env:TEMP $asset.name
        $Dst = Join-Path $env:TEMP ([System.IO.Path]::GetFileNameWithoutExtension($asset.name))
        Invoke-WebRequest $asset.browser_download_url -OutFile $Zip
        Expand-Archive $Zip -DestinationPath $Dst -Force

        $FontsDir = Join-Path $env:LOCALAPPDATA "Microsoft\Windows\Fonts"
        New-Item -ItemType Directory -Path $FontsDir -Force | Out-Null
        $RegKey = "HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts"
        # foreach, NOT ForEach-Object: `$Installed +=` inside a pipeline block
        # assigns to a block-scoped copy and the list comes out empty.
        $Installed = @()
        foreach ($FontFile in (Get-ChildItem $Dst -Recurse -Include *.ttf, *.otf)) {
            $target = Join-Path $FontsDir $FontFile.Name
            # -LiteralPath is NOT optional here, and the failure is SILENT: a
            # variable font ships as `GoogleSansCode[MONO,wght].ttf`, and `[...]`
            # is a WILDCARD character class to PowerShell's -Path. The pattern
            # matches nothing, a wildcard matching zero items is not an error,
            # so Copy-Item copies nothing and returns clean -- while the
            # New-ItemProperty below still registers a path to a file that was
            # never written. Symptom: the font is in the registry, absent from
            # disk, and invisible to every app. PlemolJP's filenames have no
            # brackets.
            Copy-Item -LiteralPath $FontFile.FullName -Destination $target -Force
            $title = [System.IO.Path]::GetFileNameWithoutExtension($FontFile.Name)
            New-ItemProperty -Path $RegKey -Name "$title (TrueType)" -Value $target -PropertyType String -Force | Out-Null
            $Installed += $target
        }
        # The HKCU entry above makes the font permanent, but ONLY from the next
        # logon: nothing running now knows the font table changed. AddFontResourceW
        # loads each face into the session and the WM_FONTCHANGE broadcast tells
        # every open app to re-read, which is what makes the font usable in the
        # terminal you are typing in RIGHT NOW instead of after a logout. Verified:
        # before the broadcast a fresh process enumerated zero of these families,
        # after it, all of them.
        if (-not ('W32.Fonts' -as [type])) {
            Add-Type -Name Fonts -Namespace W32 -MemberDefinition @'
[DllImport("gdi32.dll", CharSet=CharSet.Unicode)] public static extern int AddFontResourceW(string f);
[DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint fl, uint t, out IntPtr r);
'@
        }
        foreach ($f in $Installed) { [void][W32.Fonts]::AddFontResourceW($f) }
        $BroadcastResult = [IntPtr]::Zero
        [void][W32.Fonts]::SendMessageTimeout([IntPtr]0xffff, 0x001D, [IntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$BroadcastResult)

        Write-Host "OK  $Label installed per-user ($FontsDir)"
    } catch {
        Write-Host "!!  $Label install failed: $_" -ForegroundColor Yellow
        Write-Host "    Get it by hand: https://github.com/$Repo/releases" -ForegroundColor Yellow
    } finally {
        try { if ($Zip) { Remove-Item $Zip -Force -ErrorAction SilentlyContinue } } catch {}
        try { if ($Dst) { Remove-Item $Dst -Recurse -Force -ErrorAction SilentlyContinue } } catch {}
    }
}

Install-FontFromRelease -Repo "yuru7/PlemolJP" -AssetPattern '^PlemolJP_NF_.*\.zip$' -Label "PlemolJP NF"

# Kept installed as fallback coverage, not what $WtFont points at: a reasonable
# DirectWrite fallback, and listed in $WtFonts. NOT a Nerd Font.
# The desktop zip, NOT the -Android one, which ships a different name table.
Install-FontFromRelease -Repo "googlefonts/googlesans-code" -AssetPattern '^GoogleSansCode-v[\d.]+\.zip$' -Label "Google Sans Code"

# ─── Windows Terminal: font, appearance, keybindings ────────────
# Windows Terminal is the one layer of the stack that runs natively here
# No colour scheme is written: themes are rex's job,
# outside this repo, and a scheme an older version wrote is left as it is.
#
# $WtFont is the font. A family WT cannot resolve falls back SILENTLY, so verify
# the family name on the box, never trust the config.
# $WtFonts is what we are allowed to overwrite: the families this installer
# itself puts on the box. Anything else in that field was chosen by hand.
# The bare family name is right for PlemolJP, unlike for a variable font with
# a named-instance axis: Google Sans Code ships ONE variable font with a `MONO`
# axis and DirectWrite splits it into TWO families (`… Monospace` /
# `… Proportional`), so its bare name renders the fallback with no error at all.
# PlemolJP has no such
# axis — it ships plain static ttfs whose typographic family (name ID 16) is
# "PlemolJP Console NF" for every weight, which is the name DirectWrite groups
# them under. Not inferred from the Mac's cask either: brew's
# `font-plemol-jp-nf` and the `Install-FontFromRelease` call above pull the
# SAME asset from the SAME repo (yuru7/PlemolJP, `PlemolJP_NF_*.zip`), so the
# name tables on the two boxes are byte-identical.
# ⚠️ Still verify on the box when changing this: the oracle is
# `[System.Windows.Media.Fonts]::SystemFontFamilies`, the DirectWrite view that
# WT actually resolves against — GDI+ (System.Drawing) reports a different set
# and is the wrong one to ask. A family that does not exist falls back SILENTLY.
# ⚠️ NOT "PlemolJP35 Console NF", which also lands from that zip: it is the 3:5
# width cut for JP text, a different family, not a style of this one.
# $WtFontWeight is the weight. WT has no style field, it has `font.weight`, so a 500 is spelled
# `medium`. Without it the face resolves at Regular.
# $WtFontSize is picked by eye for a 1x display.
$WtFont       = "PlemolJP Console NF"
$WtFontWeight = "medium"
$WtFontSize   = 14
$WtFonts = @("PlemolJP Console NF", "PlemolJP35 Console NF", "Google Sans Code Monospace", "Google Sans Code", "Maple Mono NF", "Monaspace Neon", "MonaspiceNe NF")

# The rest of the look. Every key name below was read off Microsoft's
# own settings reference, not guessed -- an unknown key in settings.json is a
# silent no-op, the same failure this repo keeps hitting elsewhere.
#
# ADDITIVE-ONLY, unlike font.face above. That one gets a bounded clobber
# because there is a list of values we could have written ($WtFonts) so ours
# can be told apart from a hand-picked one. For an
# opacity or a padding no such list exists: any number is plausibly deliberate.
# So these are written when the key is ABSENT and reported when it is present.
#
# What is not obvious from the names:
#   opacity       an INTEGER percent, not a float
#   useAcrylic    Windows' own blur. `false` is unblurred transparency, which is
#                 Windows 11 only, so the blur is the safe one.
#   cursorShape   WT's own default is "bar"
#   historySize   CAPS AT 32767 (documented maximum)
#   adjustIndistinguishableColors  "never": no contrast enforcement
# No `foreground` / `background`: colours are the theme's, and the theme is rex's.
$WtAppearance = [ordered]@{
    opacity                       = 95
    useAcrylic                    = $true
    cursorShape                   = "filledBox"
    padding                       = "22, 18, 22, 18"
    bellStyle                     = "none"
    historySize                   = 32767
    adjustIndistinguishableColors = "never"
}

# Claude launchers, on the one layer this box shares with the rest of the
# stack. The chords follow a hard rule about terminal keys:
#
#   - `ctrl+<letter>` is free as far as WT is concerned (its defaults.json
#     reserves ZERO of them) and is still the wrong place to bind. That chord IS
#     a control character: binding it in WT eats it before the shell, and every
#     app inside loses a key -- PSReadLine's ctrl+r, vim's ctrl+w, Claude
#     Code's own ctrl+r / ctrl+b / ctrl+o. ctrl+c is only the loudest example.
#   - `ctrl+shift+<letter>` cannot be encoded as a control character at all, so
#     no app inside the terminal ever receives one. Nothing is stolen. That is
#     why WT's own shortcuts live there, and why ours do too.
#   - `ctrl+alt+<letter>` is AltGr on an ISO-LA keyboard (this box). Taking it
#     costs you a character you type daily -- ctrl+alt+q IS `@`. Never.
#
# So a with/without-Shift pair cannot exist here (its no-Shift half would be a
# control char) and yolo gets its own letter instead.
# Occupied by WT 1.24: a c d f k m n p t v w. Enumerated, not guessed --
# `(Get-AppxPackage Microsoft.WindowsTerminal).InstallLocation\defaults.json`
# is readable, and it is JSONC, so regex it rather than ConvertFrom-Json.
#
# `sendInput` TYPES at the prompt, it does not spawn: no popup, no dedicated
# session, no per-directory reuse -- WT has no equivalent of any of that. Press it mid-command and you inject text into that command's
# stdin, which is the whole (small) cost of doing this with 2 lines of config.
#
# Two arrays, not one: since WT 1.19 an `actions` entry DEFINES a command under
# an `id` and `keybindings` maps a chord to that id. The old shape (inline
# `keys` inside `actions`) still parses, but WT rewrites it into the split one
# the next time it saves settings itself -- at which point an upsert keyed on
# `keys` no longer recognises its own entry and appends a duplicate on every
# re-run. Keyed on the id instead, both halves survive that migration.
$WtBinds = @(
    @{ id = "User.claude";     keys = "ctrl+shift+l"; input = "claude`r" },
    @{ id = "User.claudeYolo"; keys = "ctrl+shift+y"; input = "claude --dangerously-skip-permissions`r" }
)

Write-Host ""
Write-Host "-> Windows Terminal: font $WtFont ($WtFontWeight, ${WtFontSize}pt)"

# Every WT install on the box: Store, Preview, and unpackaged all keep their
# own settings.json and none of them is authoritative.
$WtPaths = @(
    (Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"),
    (Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json"),
    (Join-Path $env:LOCALAPPDATA "Microsoft\Windows Terminal\settings.json")
) | Where-Object { Test-Path $_ }

if (-not $WtPaths) {
    Write-Host "i   Windows Terminal settings.json not found -- skipping (WT not installed?)"
}

foreach ($WtPath in $WtPaths) {
    # WT's settings.json is JSONC and ships with `//` comments; ConvertFrom-Json
    # rejects those. NOT stripped with a regex -- `"https://aka.ms/..."` is a
    # `//` inside a string and a naive strip would corrupt the user's file. Once
    # WT saves the file itself (any UI change) the comments are gone and this
    # works; until then we say so and touch nothing.
    #
    # ReadAllText(..., UTF8) and NOT `Get-Content -Raw`: in Windows PowerShell
    # 5.1 Get-Content falls back to the system ANSI codepage on a file with no
    # BOM, which is exactly what WT writes. Paired with the UTF-8 WriteAllText
    # below that turns every re-run into a mojibake amplifier -- the accented
    # profile names ("Simbolo del sistema") get decoded as CP-1252 and
    # re-encoded as UTF-8 once per install, so the damage doubles each time and
    # the file stays valid JSON the whole way, silently. Read and write must
    # name the SAME encoding; if you touch one, touch the other.
    try {
        $Wt = [System.IO.File]::ReadAllText($WtPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch {
        Write-Host "!!  could not parse $WtPath (JSON comments?) -- skipping" -ForegroundColor Yellow
        Write-Host "    change any setting from the WT UI once, then re-run" -ForegroundColor Yellow
        continue
    }

    # profiles.defaults so it covers every profile, present and future.
    if (-not ($Wt.PSObject.Properties.Name -contains "profiles")) {
        $Wt | Add-Member -NotePropertyName "profiles" -NotePropertyValue ([PSCustomObject]@{})
    }
    if (-not ($Wt.profiles.PSObject.Properties.Name -contains "defaults")) {
        $Wt.profiles | Add-Member -NotePropertyName "defaults" -NotePropertyValue ([PSCustomObject]@{})
    }

    # Font. The one write here that is NOT additive-only: a bounded clobber
    # against $WtFonts, the families this installer itself puts on the box, so
    # a font you picked by hand is left alone and reported instead.
    # `font` is an OBJECT in the modern schema (`font.face`); the flat
    # `fontFace` string is the deprecated one. We only write the modern
    # shape, and if a hand-edited file still carries the legacy key we say
    # so instead of writing both -- two keys for one setting is how a
    # config starts lying about what is actually rendering.
    if ($Wt.profiles.defaults.PSObject.Properties.Name -contains "fontFace") {
        Write-Host "i   $WtPath uses the deprecated 'fontFace' -- leaving the font alone"
    } else {
        if (-not ($Wt.profiles.defaults.PSObject.Properties.Name -contains "font")) {
            $Wt.profiles.defaults | Add-Member -NotePropertyName "font" -NotePropertyValue ([PSCustomObject]@{})
        }
        $CurrentFace = $Wt.profiles.defaults.font.face
        if ($CurrentFace -and ($WtFonts -notcontains $CurrentFace)) {
            Write-Host "i   $WtPath keeps its own font ('$CurrentFace') -- not applied"
        } else {
            if ($Wt.profiles.defaults.font.PSObject.Properties.Name -contains "face") {
                $Wt.profiles.defaults.font.face = $WtFont
            } else {
                $Wt.profiles.defaults.font | Add-Member -NotePropertyName "face" -NotePropertyValue $WtFont
            }
            # Weight, size and features ride with the face, never on their
            # own: any of them left behind on someone else's family is how a
            # hand-picked font ends up rendering at a thickness, a size or a
            # shaping nobody chose. Inside this branch it is always OUR face
            # being written, so the set stays coherent.
            #
            # `features`: `1` enables, `0` disables. PlemolJP ships an actual
            # `liga` table.
            $FontProps = [ordered]@{
                weight   = $WtFontWeight
                size     = $WtFontSize
                features = [PSCustomObject]@{ liga = 1 }
            }
            foreach ($FontKey in $FontProps.Keys) {
                if ($Wt.profiles.defaults.font.PSObject.Properties.Name -contains $FontKey) {
                    $Wt.profiles.defaults.font.$FontKey = $FontProps[$FontKey]
                } else {
                    $Wt.profiles.defaults.font | Add-Member -NotePropertyName $FontKey -NotePropertyValue $FontProps[$FontKey]
                }
            }
        }
    }

    # The rest of the appearance. Additive-only -- see $WtAppearance above for
    # why these do not get the bounded clobber that font.face does.
    foreach ($WtKey in $WtAppearance.Keys) {
        if ($Wt.profiles.defaults.PSObject.Properties.Name -contains $WtKey) {
            Write-Host "i   $WtPath keeps its own '$WtKey' ($($Wt.profiles.defaults.$WtKey)) -- not applied"
        } else {
            $Wt.profiles.defaults | Add-Member -NotePropertyName $WtKey -NotePropertyValue $WtAppearance[$WtKey]
        }
    }

    # Keybindings. Upsert by id in BOTH arrays: editing $WtBinds above has to
    # actually propagate on re-run instead of appending a second entry.
    # Bounded clobber, again: a chord already bound to someone else's id is
    # reported and left alone, never stolen. WT resolves a duplicate chord to
    # the last entry, so appending blindly would silently win that fight.
    foreach ($Arr in @("actions", "keybindings")) {
        if (-not ($Wt.PSObject.Properties.Name -contains $Arr)) {
            $Wt | Add-Member -NotePropertyName $Arr -NotePropertyValue @()
        }
    }
    foreach ($Bind in $WtBinds) {
        $Clash = @($Wt.keybindings | Where-Object { $_.keys -eq $Bind.keys -and $_.id -ne $Bind.id })[0]
        if ($Clash) {
            Write-Host "i   $WtPath binds $($Bind.keys) to '$($Clash.id)' -- not applied"
            continue
        }
        $Wt.actions = @(@($Wt.actions | Where-Object { $_.id -ne $Bind.id }) +
            [PSCustomObject]@{
                id      = $Bind.id
                command = [PSCustomObject]@{ action = "sendInput"; input = $Bind.input }
            })
        $Wt.keybindings = @(@($Wt.keybindings | Where-Object { $_.id -ne $Bind.id }) +
            [PSCustomObject]@{ id = $Bind.id; keys = $Bind.keys })
    }

    [System.IO.File]::WriteAllText($WtPath, ($Wt | ConvertTo-Json -Depth 100), $Utf8NoBom)
    Write-Host "OK  font and appearance applied to $WtPath"
}

Write-Host ""
Write-Host "Done. Next steps:"
Write-Host "  1. Restart the terminal so the new PATH takes effect."
Write-Host "  2. Restart Claude Code."
Write-Host "  3. If the symlinks failed: enable Developer Mode and re-run this script."
Write-Host "  4. Windows Terminal already has the font applied. If the"
Write-Host "     text looks unchanged, the family name did not resolve and WT fell back"
Write-Host "     SILENTLY -- check Appearance > Font face for what it really picked."
