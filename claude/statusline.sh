#!/bin/bash
# Claude Code status line, in two zones:
#   left  — WHERE you are:    model + effort, folder, git branch
#   right — WHAT you've spent: the context capsule, the 5h quota capsule
# The split is the whole layout decision. Everything on the right is a meter
# that only grows; everything on the left changes when you move. Reading order
# follows that: you scan left to orient, right to check the budget, and the two
# never interleave. The left is plain coloured text; only the meters get a
# filled capsule, so the eye finds the budget without reading the line.
# JSON session data arrives on stdin (see: https://code.claude.com/docs/en/statusline).
shopt -s extglob   # needed by vis() to match an ANSI escape; see below

# ONE jq for every field, one value per line. This script runs every second
# (`statusLine.refreshInterval`, set by claude/install/settings.sh, is what
# drives the bar's animation), so every process counts. `now` gives the clock
# from inside jq and `floor` truncates the percentages: no `cut`, no `date`.
#
# Line-per-value rather than @tsv: `read` with a tab IFS collapses empty
# fields, and EFFORT / the quota are empty often.
{
  read -r MODEL
  read -r DIR
  read -r PCT
  read -r USED
  read -r SIZE
  read -r EFFORT
  read -r FIVE_H
  read -r RESETS_AT
  read -r SESSION
  read -r NOW
} < <(jq -r '
  # The display name ("Opus 5.5") reads as a name where the id does not. A
  # trailing "(1M context)" is cut: the window size belongs to the context
  # capsule, and it would cost a dozen columns on every line.
  (.model.display_name // .model.id // "" | sub(" *\\([^)]*\\)$"; "")),
  (.workspace.current_dir // ""),
  (.context_window.used_percentage // 0 | floor),
  (.context_window.total_input_tokens // 0),
  (.context_window.context_window_size // 0),
  # `effort.level` is the LIVE value — a mid-session `/effort` is reflected
  # here. Absent when the model has no effort parameter, and ultracode
  # reports as `xhigh` rather than a level of its own.
  (.effort.level // ""),
  (.rate_limits.five_hour.used_percentage // "" | if . == "" then . else floor end),
  (.rate_limits.five_hour.resets_at // ""),
  (.session_id // "" | gsub("[^A-Za-z0-9_-]"; "")),
  (now | floor)
')

# $'…' (ANSI-C quoting), NOT '\033[…m': these have to be REAL escape characters,
# not a backslash-0-3-3 string that only becomes an escape inside `echo -e`. The
# literal form costs 7 invisible-but-counted characters per reset in vis()
# below, which silently eats columns of the right-alignment. One representation only.
#
# Colours are plain ANSI indices (not hex) on purpose: the terminal theme
# remaps them, so the statusline follows whatever the terminal is wearing.
# FAINT dims the theme's own foreground — the only "grey" that is readable on
# every palette, since ANSI 8 is not (a theme that mirrors its brights makes 8
# near-invisible).
#
# ACCENT is ANSI 12, bright blue by name, but whatever the theme puts in that
# slot. The left zone uses 5/3/2 — the normal half, never the brights, for the
# same mirrored-palette reason the zsh prompt gives.
ACCENT=$'\033[94m'; RED=$'\033[31m'; RESET=$'\033[0m'
FAINT=$'\033[2m'; BOLD=$'\033[1m'
MAGENTA=$'\033[35m'; YELLOW=$'\033[33m'; GREEN=$'\033[32m'

# Inside a capsule a full reset would also drop its background, so runs switch
# with these instead: 22 clears bold AND faint, 39 restores the foreground, and
# the 40 background survives both.
PLAIN=$'\033[22;39m'
# ANSI 0 as the capsule fill. There is no ANSI index for "slightly off the
# background"; on a dark palette 0 is exactly that, and this stack is dark by
# decision. On a light theme it would be a black slab — accepted.
CAP_BG=$'\033[40m'; CAP_EDGE=$'\033[30m'
# A capsule past the threshold is drawn in reverse video: the fill becomes red
# and the ink becomes the terminal's own canvas, readable on any theme without
# naming a colour for "the background" (which ANSI does not have).
HOT_FILL=$'\033[31;7m'

# Spelled as their UTF-8 bytes, never pasted: the Private Use ones (the caps,
# the folder) are dropped in silence by editors and tools, and the gauge glyphs
# sit beside them so the whole set is named by codepoint in one place. `\xHH` rather
# than `\U` because macOS runs this under /bin/bash 3.2, which predates both
# `\u` and `\U`.
CAP_L=$'\xee\x82\xb6'          # U+E0B6, left rounded cap
CAP_R=$'\xee\x82\xb4'          # U+E0B4, right rounded cap
FOLDER=$'\xf3\xb0\x89\x8b'     # U+F024B, nf-md-folder
SPARK=$'\xe2\x9c\xb1'          # U+2731 ✱
CTX_ICON=$'\xe2\x97\x94'       # U+25D4 ◔
QUOTA_ICON=$'\xe2\x97\xb1'     # U+25F1 ◱
LINE_FULL=$'\xe2\x94\x81'      # U+2501 ━
LINE_HEAD=$'\xe2\x95\xb8'      # U+2578 ╸
LINE_EMPTY=$'\xe2\x94\x84'     # U+2504 ┄
PACE_FULL=$'\xe2\x96\xb0'      # U+25B0 ▰
PACE_EMPTY=$'\xe2\x96\xb1'     # U+25B1 ▱
PACE_OVER=$'\xe2\x97\x86'      # U+25C6 ◆
PACE_UNDER=$'\xe2\x97\x87'     # U+25C7 ◇

# One threshold for every gauge on the line (ctx, quota) so red means the same
# thing wherever it appears. Red is kept for the point where a meter asks for
# action; a green/yellow stage before it would put a status colour on every
# line of every session.
HOT_AT=90

# rep GLYPH COUNT → the glyph COUNT times, with no subshell.
rep() { local o; printf -v o '%*s' "$2" ''; REP=${o// /$1}; }

# ─── state across runs ────────────────────────────────────────
# Two things need memory between runs: the age of the last context growth (the
# bar's animation) and the git answer (cached, see below). One small file each
# per session under $TMPDIR, read with `read` and written with `printf` so the
# state costs no process.
#
# ⚠️ Nothing in that state is trusted. On Linux $TMPDIR is usually unset, so
# the dir lands in the world-writable /tmp under a predictable name, and any
# local user can create it first. What is read back goes into `(( … ))`, where
# bash expands a value like `a[$(cmd)]` — runs cmd — so a planted file is code
# execution as whoever renders this line. Hence: the dir must be a real
# directory (no symlink) that WE own, or the state is skipped; and every
# numeric field must be a plain decimal (no leading zero either, which `(( ))`
# would read as octal and choke on `08`) before it reaches arithmetic, or the
# state counts as absent. No `mkdir -p`: its -m applies only to the last
# component, so a missing parent would be created with the umask's looser mode.
state_dir="${TMPDIR:-/tmp}/claude-statusline-${UID}"
[[ -d $state_dir ]] || mkdir -m 700 "$state_dir" 2>/dev/null
state_ok=0
[[ -d $state_dir && ! -L $state_dir && -O $state_dir ]] && state_ok=1
nat='^(0|[1-9][0-9]*)$'

# The state file holds "tokens-now changed-at tokens-before". A DROP in tokens
# is /compact or /clear: the file resets and nothing animates — the bar just
# jumps down.
last_used=0 changed_at=0 from_used=0
if (( state_ok )); then
  state_file="$state_dir/${SESSION:-default}"
  [[ -r $state_file ]] && read -r last_used changed_at from_used < "$state_file"
  [[ $last_used =~ $nat && $changed_at =~ $nat && $from_used =~ $nat ]] \
    || last_used=0 changed_at=0 from_used=0
  if (( USED > last_used )); then
    from_used=$last_used changed_at=$NOW
    printf '%s %s %s\n' "$USED" "$NOW" "$from_used" > "$state_file" 2>/dev/null
  elif (( USED < last_used )); then
    from_used=$USED changed_at=0
    printf '%s %s %s\n' "$USED" 0 "$USED" > "$state_file" 2>/dev/null
  fi
fi
AGE=$(( NOW - changed_at ))

# capsule HOT BODY → BODY between rounded caps. BODY may switch colours with
# PLAIN/ACCENT/FAINT/BOLD but must never carry a full reset, or the fill ends
# where the reset is.
capsule() {
  if (( $1 )); then
    CAPSULE="${RED}${CAP_L}${HOT_FILL} $2 ${RESET}${RED}${CAP_R}${RESET}"
  else
    CAPSULE="${CAP_EDGE}${CAP_L}${CAP_BG}${PLAIN} $2 ${RESET}${CAP_EDGE}${CAP_R}${RESET}"
  fi
}

# ─── context capsule ──────────────────────────────────────────
# A ten-cell line gauge: `━` for each full 10%, a `╸` head on the cell in
# progress, `┄` for the rest. Filled and empty differ in GLYPH, not only in
# colour, so the gauge still reads where the theme's accent and faint sit close
# together.
#
# The head is there from the first token: an empty gauge has to mean an empty
# context. At 100% the head is dropped, all ten cells are full.
#
# THE ANIMATION: when the context grows, the cells it grew into (and the head)
# flash in the bold foreground for one frame, the plain foreground for the
# next, then settle into the accent. A turn often adds less than a cell (5k
# tokens on 1M is a twentieth of one), so the head flashes anyway, or the
# animation would be invisible exactly when it is most frequent. It only ever
# plays on growth: an idle session is a still gauge, never a shimmer, and a hot
# capsule (single-colour reverse video) skips it.
# The frames come from `statusLine.refreshInterval = 1`; each run of this
# script is one frame, drawn from the age of the last change.
#
# The token count rides beside the %: on a 1M window the gauge moves one cell
# per 100k, and the count is what tells two adjacent cells apart.
ctx_capsule() {
  local hot=0 full=$(( PCT / 10 )) head=1 settled tokens body=""
  (( PCT >= HOT_AT )) && hot=1
  (( full >= 10 )) && full=10 head=0
  (( USED == 0 )) && full=0 head=0
  settled=$full
  if (( !hot && changed_at > 0 && AGE < 2 && full + head > 0 && SIZE > 0 )); then
    settled=$(( from_used * 10 / SIZE ))
    (( settled > full )) && settled=$full
    (( head == 0 && settled == full )) && settled=$(( full - 1 ))
  fi

  if (( USED >= 1000000 )); then
    tokens="$(( USED / 1000000 )).$(( USED % 1000000 / 100000 ))M"
  elif (( USED >= 1000 )); then
    tokens="$(( (USED + 500) / 1000 ))k"
  else
    tokens=$USED
  fi

  local c_fill=$ACCENT c_flash=$ACCENT c_empty=$FAINT c_text=$PLAIN c_dim=$FAINT
  if (( hot )); then
    c_fill="" c_flash="" c_empty="" c_text="" c_dim=""
  elif (( settled < full + head )); then
    (( AGE == 0 )) && c_flash="${PLAIN}${BOLD}" || c_flash=$PLAIN
  fi

  rep "$LINE_FULL" "$settled";              body+="${c_fill}${REP}"
  rep "$LINE_FULL" $(( full - settled ));   body+="${c_flash}${REP}"
  (( head )) && body+="${c_flash}${LINE_HEAD}"
  rep "$LINE_EMPTY" $(( 10 - full - head )); body+="${c_text}${c_empty}${REP}"
  body="${c_text}${CTX_ICON} ${body}${c_text} ${PCT}% ${c_dim}${tokens}"

  (( $1 )) && body="${c_text}${CTX_ICON} ${PCT}% ${c_dim}${tokens}"
  capsule "$hot" "$body"
}

# ─── quota capsule ────────────────────────────────────────────
# The subscription's rolling 5-hour window (Pro/Max). Ten cells of `▰` for what
# is used, with ONE marker where an even spend would be by now: elapsed time
# over the window's 5h. `◆` when usage is past that point (spending faster than
# the window refills), `◇` when behind it. The `37%/55%` text says the same in
# numbers: used / elapsed. The countdown follows, dimmed.
#
# The weekly window (`.rate_limits.seven_day`, same two fields) is left out: it
# isn't a budget this user acts on. It is NOT missing by oversight.
#
# ⚠️ Only a PERCENTAGE is on stdin — there is NO token count for the window, and
# it is not derivable: the limit weights models and output differently, so
# summing the transcript's tokens (what ccusage does) yields a different number
# wearing the same label. The % *is* the quantity here; `resets_at` is what
# makes it actionable.
#
# Optional throughout: `rate_limits` is absent for API-key users and until the
# first API response of the session, and `resets_at` can be absent on its own —
# hence `// ""` on both and a guard each, so the % still renders without it
# (no marker, no elapsed, no countdown).
#
# `resets_at` is epoch seconds rendered as time-REMAINING: pure arithmetic
# against jq's `now`, so no `date -r` (BSD) vs `date -d @` (GNU) branch on a
# file both OSes symlink.
WINDOW_SECS=18000
quota_capsule() {
  CAPSULE=""
  [ -n "$FIVE_H" ] || return
  local hot=0 elapsed="" remain="" left mins used_cells mark=-1 i gauge="" text
  (( FIVE_H >= HOT_AT )) && hot=1
  if [ -n "$RESETS_AT" ]; then
    left=$(( RESETS_AT - NOW ))
    if (( left > 0 )); then
      (( left > WINDOW_SECS )) && left=$WINDOW_SECS
      elapsed=$(( (WINDOW_SECS - left) * 100 / WINDOW_SECS ))
      mins=$(( left / 60 ))
      (( mins >= 60 )) && remain="$(( mins / 60 ))h$(( mins % 60 ))m" || remain="${mins}m"
      mark=$(( elapsed / 10 ))
      (( mark > 9 )) && mark=9
    fi
  fi

  local c_fill=$ACCENT c_empty=$FAINT c_text=$PLAIN c_dim=$FAINT
  (( hot )) && c_fill="" c_empty="" c_text="" c_dim=""

  used_cells=$(( (FIVE_H * 10 + 50) / 100 ))
  (( used_cells > 10 )) && used_cells=10
  for (( i = 0; i < 10; i++ )); do
    if (( i == mark )); then
      (( FIVE_H > elapsed )) && gauge+="${c_text}${PACE_OVER}" || gauge+="${c_text}${PACE_UNDER}"
    elif (( i < used_cells )); then
      gauge+="${c_fill}${PACE_FULL}"
    else
      gauge+="${c_text}${c_empty}${PACE_EMPTY}"
    fi
  done

  text="${FIVE_H}%${elapsed:+/${elapsed}%}"
  local tail=""
  [ -n "$remain" ] && tail=" ${c_dim}↻${remain}"
  if (( $1 )); then
    capsule "$hot" "${c_text}${QUOTA_ICON} ${text}${tail}"
  else
    capsule "$hot" "${c_text}${QUOTA_ICON} ${gauge}${c_text} ${text}${tail}"
  fi
}

# ─── git: branch and clean/dirty, cached ──────────────────────
# `status --porcelain=v2 --branch` answers both in one process: the
# `# branch.head` header, and any non-`#` line means the tree is dirty
# (untracked files count, same as the zsh prompt's `•`). Status walks the
# working tree, which a once-per-second refresh can't afford on a big repo, so
# the answer is kept for GIT_TTL seconds per session and redone early only when
# the directory changes. A branch switch shows up within that window.
#
# `-C "$DIR"`: the repo of the directory this line SHOWS, not of whatever cwd
# Claude Code launched us from. --no-optional-locks: a plain status refreshes
# the index under index.lock, which can fail a commit the session is making.
#
# The cache line is "checked-at dirty branch dir": branch names cannot hold a
# space (git refuses them), so the dir — which can — goes last and `read`
# hands it the remainder whole. `-` stands for "no branch" (not a repo, or a
# detached HEAD — both hide the segment, a bare `⎇` would say nothing).
GIT_TTL=5
BRANCH="" DIRTY=0
git_cached=0
if (( state_ok )); then
  git_file="$state_dir/git-${SESSION:-default}"
  if [[ -r $git_file ]] && read -r g_at g_dirty g_branch g_dir < "$git_file" \
     && [[ $g_at =~ $nat && $g_dirty =~ ^[01]$ && $g_dir == "$DIR" ]] \
     && (( NOW - g_at < GIT_TTL )); then
    git_cached=1 DIRTY=$g_dirty
    [[ $g_branch != - ]] && BRANCH=$g_branch
  fi
fi
if (( !git_cached )); then
  while IFS= read -r line; do
    case $line in
      '# branch.head '*) BRANCH=${line#'# branch.head '} ;;
      '#'*) ;;
      *) DIRTY=1; break ;;
    esac
  done < <(git --no-optional-locks -C "$DIR" status --porcelain=v2 --branch \
             --ignore-submodules=dirty 2>/dev/null)
  [[ $BRANCH == '(detached)' ]] && BRANCH=""
  (( state_ok )) && printf '%s %s %s %s\n' "$NOW" "$DIRTY" "${BRANCH:--}" "$DIR" \
    > "$git_file" 2>/dev/null
fi

# ─── left zone ────────────────────────────────────────────────
# The folder's leaf only: the project is what you orient by, and the full path
# belongs to the shell prompt one pane over. $HOME itself shows as `~`.
#
# Effort rides inside the model segment, dimmed, rather than getting a segment
# of its own: it IS a model parameter, and the level names
# (low/medium/high/xhigh/max) can't be mistaken for part of the name.
LEAF=${DIR##*/}
[[ $DIR == "$HOME" ]] && LEAF='~'
[ -z "$LEAF" ] && LEAF=$DIR

SEP="${FAINT} · ${RESET}"
LEFT="${MAGENTA}${SPARK} ${MODEL}${RESET}"
[ -n "$EFFORT" ] && LEFT+="${FAINT} ${EFFORT}${RESET}"
LEFT+="${SEP}${YELLOW}${FOLDER} ${LEAF}${RESET}"
if [ -n "$BRANCH" ]; then
  (( DIRTY )) && mark='•' || mark='✓'
  LEFT+="${SEP}${GREEN}⎇ ${BRANCH} ${mark}${RESET}"
fi

# ─── layout: meters flushed right ─────────────────────────────
# What you're working ON stays left; the capsules get pushed to the far edge as
# one block, because they're a budget you glance at rather than something you
# read in sequence with the rest. The empty gap IS the separator between the two
# zones.
#
# COLUMNS is the only way to know the width: Claude Code captures our stdout
# instead of wiring it to the tty, so `tput cols` is blind from in here (docs:
# COLUMNS/LINES are exported for us, Claude Code >= 2.1.153). If it's ever
# missing — older build, or anything else piping into this script — the two
# zones are just joined with a space instead of guessing a width.
#
# ⚠️ EDGE_RESERVE is EMPIRICAL — tune this number, not the arithmetic, if the
# line clips. Too small and Claude Code truncates the tail to `↻3h…`, because
# two separate widths are invisible from in here and they stack:
#
#   1. COLUMNS is the whole terminal, not this row. The status line renders
#      inside a bordered box with its own border and padding (what the `padding`
#      setting adds *to*), and that chrome's width is not on stdin.
#   2. Nerd Font glyphs count 1 CHARACTER but can render 2 CELLS. The caps and
#      the folder are one codepoint each to `${#s}` and there is no way to ask
#      the terminal how wide the font drew them. Block and box-drawing glyphs
#      (the gauges) are safe: most terminals draw those themselves, one cell each.
#
# So the true usable width is COLUMNS minus an unknown, and the only safe move
# is to under-fill it. Overshooting costs a truncated tail with an ellipsis —
# visibly broken. Undershooting costs a slightly wider gap on a 164-column
# terminal — nobody can see it. Bias hard toward undershooting.
EDGE_RESERVE=8

# Visible width: the colour escapes are zero-width and have to come out before
# counting, or the block would jump left the moment a capsule turns red. This
# is the reason the colours above are real escapes — one form to strip, and
# anything it misses is counted as if it were printable.
#
# `${#s}` counts CHARACTERS rather than bytes only under a UTF-8 locale. Claude
# Code runs us with LANG=en_US.UTF-8 (verified), which is what keeps every
# glyph and any non-ASCII folder from counting 3:1 and dragging the block
# leftward.
vis() { local s=${1//$'\033'\[*([0-9;])m/}; printf '%d' "${#s}"; }

# right COMPACT → RIGHT. Compact drops the two gauges and keeps the numbers:
# a terminal too narrow for both zones loses the drawing before the facts.
right() {
  ctx_capsule "$1"; RIGHT=$CAPSULE
  quota_capsule "$1"; [ -n "$CAPSULE" ] && RIGHT+=" $CAPSULE"
}

right 0
if [ -n "$COLUMNS" ]; then
  GAP=$((COLUMNS - EDGE_RESERVE - $(vis "$LEFT") - $(vis "$RIGHT")))
  if (( GAP < 3 )); then
    right 1
    GAP=$((COLUMNS - EDGE_RESERVE - $(vis "$LEFT") - $(vis "$RIGHT")))
  fi
  # Under 3 columns of gap it stops reading as separation, so a narrow terminal
  # gets a plain space. This doubles as the no-wrap guard: a negative gap can
  # never reach printf.
  if (( GAP >= 3 )); then
    printf -v PAD '%*s' "$GAP" ''
    OUT="${LEFT}${PAD}${RIGHT}"
  else
    OUT="${LEFT} ${RIGHT}"
  fi
else
  OUT="${LEFT} ${RIGHT}"
fi

# Plain `echo`, no -e: every escape in $OUT is already a real one, so -e would
# only add a way for a backslash in a folder or branch name to get interpreted.
echo "$OUT"
echo
