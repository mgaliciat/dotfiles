# Claude Code status line for NATIVE Windows — faithful port of
# claude/statusline.sh: same two zones, same segments, same capsules.
#   left  — WHERE you are:    model + effort, folder, git branch
#   right — WHAT you've spent: the context capsule, the 5h quota capsule
# The .sh is the CANONICAL file: every design decision (the gauges' glyphs, the
# pace marker, why the capsule fill is ANSI 0, why EDGE_RESERVE exists)
# is documented there and deliberately NOT duplicated here. Comments below are
# only what is Windows-specific. If you change one file, change both.
#
# Two deliberate differences, both from the same cause: install-windows.ps1
# keeps refreshInterval at 60, because a PowerShell start per second costs far
# more than the .sh's bash + jq.
#   1. The context gauge does NOT animate: there are no frames to play it in.
#   2. git status is NOT cached: one run a minute needs no cache.
#
# No bash and no jq on native Windows (the only `bash` on PATH is WSL's, and
# Git Bash bundles no jq), hence PowerShell + ConvertFrom-Json.
# JSON session data arrives on stdin (see: https://code.claude.com/docs/en/statusline).
#
# Every non-ASCII glyph is built with [char] on purpose: this file has no BOM,
# so Windows PowerShell 5.1 reads it as the ANSI codepage — a literal glyph in
# source would be corrupted on read. Codepoints survive that; literals don't.

# UTF-8 out is load-bearing too: PS 5.1 defaults stdout to the OEM codepage,
# which mangles those same glyphs on the way to Claude Code. Force UTF-8.
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false

$session = [Console]::In.ReadToEnd() | ConvertFrom-Json

# `// 0` equivalents throughout: a missing/null property is $null, and casting
# $null to a number yields 0. [math]::Floor mirrors the .sh's jq `floor` —
# a plain [int] cast would round 42.7 up to 43.
$Model = $session.model.display_name
if (-not $Model) { $Model = $session.model.id }
$Model  = "$Model" -replace '\s*\([^)]*\)$', ''
$Dir    = $session.workspace.current_dir
$Pct    = [int][math]::Floor([double]$session.context_window.used_percentage)
$Used   = [long]$session.context_window.total_input_tokens
$Effort = $session.effort.level
$Now    = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

$ESC     = [char]27
$Accent  = "$ESC[94m"; $Red = "$ESC[31m"; $Reset = "$ESC[0m"
$Faint   = "$ESC[2m"
$Magenta = "$ESC[35m"; $Yellow = "$ESC[33m"; $Green = "$ESC[32m"
$Plain   = "$ESC[22;39m"
$CapBg   = "$ESC[40m"; $CapEdge = "$ESC[30m"
$HotFill = "$ESC[31;7m"
$HotAt   = 90

$CapL      = [char]0xE0B6
$CapR      = [char]0xE0B4
# nf-md-folder sits above the BMP, past what one [char] holds, so it arrives as
# a surrogate pair that Get-VisibleWidth counts as 2. The right block lands one
# column further left than the .sh's — the undershooting side, which is safe.
$Folder    = [char]::ConvertFromUtf32(0xF024B)
$Spark     = [char]0x2731  # ✱
$Branch    = [char]0x2387  # ⎇
$Check     = [char]0x2713  # ✓
$Dot       = [char]0x2022  # •
$Middot    = [char]0x00B7  # ·
$Cycle     = [char]0x21BB  # ↻
$CtxIcon   = [char]0x25D4  # ◔
$QuotaIcon = [char]0x25F1  # ◱
$LineFull  = [char]0x2501  # ━
$LineHead  = [char]0x2578  # ╸
$LineEmpty = [char]0x2504  # ┄
$PaceFull  = [char]0x25B0  # ▰
$PaceEmpty = [char]0x25B1  # ▱
$PaceOver  = [char]0x25C6  # ◆
$PaceUnder = [char]0x25C7  # ◇

function Get-Capsule([bool]$hot, [string]$body) {
    if ($hot) { "$Red$CapL$HotFill $body $Reset$Red$CapR$Reset" }
    else      { "$CapEdge$CapL$CapBg$Plain $body $Reset$CapEdge$CapR$Reset" }
}

function Get-CtxCapsule([bool]$compact) {
    $hot = $Pct -ge $HotAt
    $full = [int][math]::Floor($Pct / 10); $head = 1
    if ($full -ge 10) { $full = 10; $head = 0 }
    if ($Used -eq 0)  { $full = 0;  $head = 0 }
    $tokens = if ($Used -ge 1000000) { "$([math]::Floor($Used / 1000000)).$([math]::Floor(($Used % 1000000) / 100000))M" }
              elseif ($Used -ge 1000) { "$([math]::Floor(($Used + 500) / 1000))k" }
              else { "$Used" }
    $cFill = $Accent; $cEmpty = $Faint; $cText = $Plain; $cDim = $Faint
    if ($hot) { $cFill = ""; $cEmpty = ""; $cText = ""; $cDim = "" }
    if ($compact) { return Get-Capsule $hot "$cText$CtxIcon $Pct% $cDim$tokens" }
    $gauge = "$cFill$([string]$LineFull * $full)"
    if ($head) { $gauge += "$LineHead" }
    $gauge += "$cText$cEmpty$([string]$LineEmpty * (10 - $full - $head))"
    Get-Capsule $hot "$cText$CtxIcon $gauge$cText $Pct% $cDim$tokens"
}

$WindowSecs = 18000
function Get-QuotaCapsule([bool]$compact) {
    $fiveH = $session.rate_limits.five_hour.used_percentage
    if ($null -eq $fiveH) { return "" }
    $fiveH = [int][math]::Floor([double]$fiveH)
    $hot = $fiveH -ge $HotAt
    $elapsed = $null; $remain = ""; $mark = -1
    $resetsAt = $session.rate_limits.five_hour.resets_at
    if ($null -ne $resetsAt) {
        $left = [long]$resetsAt - $Now
        if ($left -gt 0) {
            if ($left -gt $WindowSecs) { $left = $WindowSecs }
            $elapsed = [int][math]::Floor(($WindowSecs - $left) * 100 / $WindowSecs)
            $mins = [int][math]::Floor($left / 60)
            $remain = if ($mins -ge 60) { "$([math]::Floor($mins / 60))h$($mins % 60)m" } else { "${mins}m" }
            $mark = [math]::Min(9, [int][math]::Floor($elapsed / 10))
        }
    }
    $cFill = $Accent; $cEmpty = $Faint; $cText = $Plain; $cDim = $Faint
    if ($hot) { $cFill = ""; $cEmpty = ""; $cText = ""; $cDim = "" }

    $usedCells = [math]::Min(10, [int][math]::Floor(($fiveH * 10 + 50) / 100))
    $gauge = ""
    for ($i = 0; $i -lt 10; $i++) {
        if ($i -eq $mark) {
            if ($fiveH -gt $elapsed) { $gauge += "$cText$PaceOver" } else { $gauge += "$cText$PaceUnder" }
        } elseif ($i -lt $usedCells) {
            $gauge += "$cFill$PaceFull"
        } else {
            $gauge += "$cText$cEmpty$PaceEmpty"
        }
    }
    $text = if ($null -ne $elapsed) { "$fiveH%/$elapsed%" } else { "$fiveH%" }
    $tail = if ($remain) { " $cDim$Cycle$remain" } else { "" }
    if ($compact) { Get-Capsule $hot "$cText$QuotaIcon $text$tail" }
    else          { Get-Capsule $hot "$cText$QuotaIcon $gauge$cText $text$tail" }
}

# --no-optional-locks and -C $Dir for the same reasons as the .sh.
$BranchName = ""; $Dirty = $false
if ($Dir) {
    foreach ($line in @(git --no-optional-locks -C $Dir status --porcelain=v2 --branch --ignore-submodules=dirty 2>$null)) {
        if ($line.StartsWith('# branch.head ')) { $BranchName = $line.Substring(14) }
        elseif (-not $line.StartsWith('#')) { $Dirty = $true; break }
    }
    if ($BranchName -eq '(detached)') { $BranchName = "" }
}

# Split-Path -Leaf, not a regex on the separator: Windows paths can mix `\`
# and `/`. $HOME itself shows as `~`, as in the .sh.
$Leaf = if (-not $Dir) { "" }
        elseif ($Dir.TrimEnd('\', '/') -ieq $HOME.TrimEnd('\', '/')) { "~" }
        else { Split-Path -Leaf $Dir }
if (-not $Leaf) { $Leaf = $Dir }

$Sep  = "$Faint $Middot $Reset"
$Left = "$Magenta$Spark $Model$Reset"
if ($Effort) { $Left += "$Faint $Effort$Reset" }
$Left += "$Sep$Yellow$Folder $Leaf$Reset"
if ($BranchName) {
    $mark = if ($Dirty) { $Dot } else { $Check }
    $Left += "$Sep$Green$Branch $BranchName $mark$Reset"
}

function Get-Right([bool]$compact) {
    $r = Get-CtxCapsule $compact
    $q = Get-QuotaCapsule $compact
    if ($q) { $r += " $q" }
    $r
}

# See the .sh for why EDGE_RESERVE is empirical and biased toward undershooting.
$EdgeReserve = 8
function Get-VisibleWidth([string]$s) { ($s -replace "$ESC\[[0-9;]*m", "").Length }

# COLUMNS is exported by Claude Code (>= 2.1.153). [Console]::WindowWidth is NOT
# a fallback here: our stdout is a pipe, and with no console attached it throws.
# No width -> the two zones joined by a space, exactly like the .sh.
$Right = Get-Right $false
$Columns = 0
if ($env:COLUMNS) { $Columns = [int]$env:COLUMNS }
if ($Columns -gt 0) {
    $Gap = $Columns - $EdgeReserve - (Get-VisibleWidth $Left) - (Get-VisibleWidth $Right)
    if ($Gap -lt 3) {
        $Right = Get-Right $true
        $Gap = $Columns - $EdgeReserve - (Get-VisibleWidth $Left) - (Get-VisibleWidth $Right)
    }
    $Out = if ($Gap -ge 3) { $Left + (" " * $Gap) + $Right } else { "$Left $Right" }
} else {
    $Out = "$Left $Right"
}

Write-Output $Out
Write-Output ""
