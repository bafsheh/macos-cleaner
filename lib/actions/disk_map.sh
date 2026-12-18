#!/usr/bin/env bash
# =============================================================================
# § lib/actions/disk_map.sh  ·  Interactive disk map + cleanup recommendations
#
#   run_disk_map - a colour treemap of your home folder drawn in the terminal,
#   sized by space used, two levels deep, plus a "what's safe to remove" panel:
#
#     ┌ header ─ Free now · Safe to remove · Needs review · Volume gap
#     │ treemap  one tile per folder, biggest subfolders nested inside
#     │          colour = category (code, documents, SDKs, AI models, caches)
#     │          green hatch = safe to remove (or press v for the cleanup view)
#     └ keys     1-9 tiles · o folders · a owners · f Finder · v view · r cleanup
#
#   Each cleanup choice is a measured path or a tool command. Ordinary
#   folders move to Trash. Emptying Trash requires a separate confirmation.
#
#   Everything slow runs in the background, so the screen never waits:
#     • the scan    - a pool of workers (helpers/duscan.sh) measures the folder;
#                     a folder that takes long is split over all workers, however
#                     deep it sits. DM_JOBS workers (default = CPU count, max 16)
#     • the picture - a renderer turns what is known so far into a new frame a
#                     few times a second; folders still growing show a "~"
#     • the advice  - each recommendation is measured by its own job and joins
#                     the header as soon as it is known
#   The foreground only paints: the newest frame when there is one, and ten
#   times a second the bottom line - a spinner, a progress bar, the folder just
#   measured. Keys work the whole time; q stops a scan early.
#
#   Scans are cached for the session, so opening a folder and coming back is
#   instant. Layout/rendering lives in lib/diskmap.awk.
#
#   Requires (sourced earlier): colors.sh, core.sh, logging.sh, helpers.sh,
#                               ui.sh
#   Public entry: run_disk_map
# =============================================================================

DM_DIR=''               # per-session scratch dir (du results, node lists)
DM_VIEW=category        # category | cleanup
DM_TTY=0                # 1 when we can draw frames and read keys
DM_ROOT_KB=0            # size of the folder currently shown
DM_TILE_PATHS=()        # tile number (1-9) → folder path
DM_LISTING=''           # current snapshot, including folders grouped into "more"
DM_PARTIAL=''           # empty, stopped, or incomplete
DM_SCAN_WORK=''         # working folder of the scan in progress ('' = none)
DM_RENDER_PID=''        # background renderer of the scan in progress
DM_RENDER=''            # tile list a frame is drawn from ('' = DM_DIR/render.tsv)
DM_LAST_DU=''           # du listing of an interrupted scan (not cached)
DM_COLS=100; DM_LINES=32
DM_STATUS_ROW=2         # screen row of the bottom line (status / key help)

# Recommendation rows (parallel arrays, refilled by _dm_recs_poll while the
# background measurement started by _dm_recs_start reports its results).
REC_KEY=(); REC_STATUS=(); REC_KB=(); REC_LABEL=(); REC_SHOW=(); REC_TARGET=(); REC_STAMP=()
DM_RECS_READY=0         # 1 once every recommendation has been measured
DM_RECS_DONE=0          # recommendations measured so far
DM_RECS_TOTAL=0         # recommendations in all
DM_RECS_PID=''
DM_LOCATIONS_PID=''

# =============================================================================
# § size formatting  (same rules as diskmap.awk: "41.7 GB", "640 MB")
# =============================================================================
_dm_fmt() {
    awk -v k="$1" 'BEGIN {
        if (k < 0)               print "?"
        else if (k >= 104857600) printf "%.0f GB\n", k / 1048576
        else if (k >= 1048576)   printf "%.1f GB\n", k / 1048576
        else if (k >= 1024)      printf "%.0f MB\n", k / 1024
        else                     printf "%d KB\n", k }'
}

# _dm_fmt_r KB → the same text as _dm_fmt, in REPLY, without starting a process
# (the status line is rebuilt ten times a second).
_dm_fmt_r() {
    local -i k=$1 t
    if   (( k < 0 ));          then REPLY='?'
    elif (( k >= 104857600 )); then REPLY="$(( (k + 524288) / 1048576 )) GB"
    elif (( k >= 1048576 ));   then t=$(( (k * 10 + 524288) / 1048576 )); REPLY="$(( t / 10 )).$(( t % 10 )) GB"
    elif (( k >= 1024 ));      then REPLY="$(( (k + 512) / 1024 )) MB"
    else                            REPLY="${k} KB"
    fi
}

# Shorten a path for display: /Users/me/Desktop → ~/Desktop
_dm_tilde() { local p=$1; [[ $p == "$HOME"* ]] && p="~${p#"$HOME"}"; printf '%s' "$p"; }

# shellcheck source=lib/diskmap/targets.sh
source "$LIB_DIR/diskmap/targets.sh"
# shellcheck source=lib/diskmap/actions.sh
source "$LIB_DIR/diskmap/actions.sh"
# shellcheck source=lib/diskmap/tiles.sh
source "$LIB_DIR/diskmap/tiles.sh"
# shellcheck source=lib/diskmap/recommendations.sh
source "$LIB_DIR/diskmap/recommendations.sh"
# shellcheck source=lib/diskmap/explorer.sh
source "$LIB_DIR/diskmap/explorer.sh"

# =============================================================================
# § scanning
# =============================================================================
_dm_cache_file() { printf '%s/du_%s' "$DM_DIR" "$(printf '%s' "$1" | cksum | awk '{print $1}')"; }

# =============================================================================
# § live scan
#
#   The measuring itself is done by the worker pool of helpers/duscan.sh. Here
#   it is put on screen. Three things run at once:
#
#     workers    (background)  measure folders and append their results
#     renderer   (background)  every 0.3 s: results so far → tiles → a frame
#                              file, written whole and swapped in with `mv`
#     this shell (foreground)  ten times a second: paint the newest frame if
#                              there is a new one, repaint the status line,
#                              read the keyboard
#
#   Building a frame takes a few hundred milliseconds. With the renderer in
#   the background that cost never blocks the spinner or a key press.
# =============================================================================

# =============================================================================
# § _dm_stop_all
#
#   Stops everything the disk map has running in the background - the scan
#   workers, the renderer, the recommendation jobs - and whatever they
#   started. Safe to call when nothing is running.
# =============================================================================
_dm_stop_all() {
    local pid
    [[ -n $DM_SCAN_WORK && -d $DM_SCAN_WORK ]] && du_scan_stop "$DM_SCAN_WORK"
    for pid in ${DM_RENDER_PID:-} ${DM_RECS_PID:-} ${DM_LOCATIONS_PID:-}; do
        kill -0 "$pid" 2>/dev/null && kill_tree "$pid"
    done
    DM_RENDER_PID='' DM_SCAN_WORK=''
}

# =============================================================================
# § _dm_render_loop ROOT WORK
#
#   The background renderer of a live scan. Writes WORK/frame: a sequence
#   number on the first line (so the foreground can tell a new frame from the
#   one it already painted), then the packed frame (_dm_frame_packed).
#   The view (category / cleanup) is read from WORK/view each round, so the v
#   key takes effect on the next frame. Ends when the scan finishes or stops.
# =============================================================================
_dm_render_loop() {
    local root=$1 work=$2
    local -i seq=0
    DM_RENDER="$work/render.tsv"
    while [[ ! -e $work/stop && ! -e $work/finished ]]; do
        [[ -s $work/view ]] && read -r DM_VIEW < "$work/view"
        # Loose files join only in the final listing: on their own they would
        # fill the whole map before the first folder arrives.
        du_scan_merge "$root" "$work" 0 > "$work/merged.live"
        _dm_recs_poll
        _dm_build "$root" "$work/merged.live"
        _dm_term_size
        { printf '%d\n' "$(( ++seq ))"; _dm_frame_packed "$root" 1; } > "$work/frame.new"
        mv "$work/frame.new" "$work/frame"
        sleep 0.3
    done
}

# =============================================================================
# § _dm_scan_status FRAME ELAPSED
#
#   Builds the bottom line of a running scan:
#
#     ⠹ ██████████▌        412/980 folders · 9s  ·  ~/Library/Developer 34.1 GB  (q stop · v view)
#
#   No process is started here - it runs ten times a second.
#
#   Globals:
#     reads  DU_SCAN_DONE / DU_SCAN_TOTAL / DU_SCAN_LATEST, DM_COLS
#     writes REPLY
# =============================================================================
_dm_scan_status() {
    local spin bar latest='' size=''
    local -i room=$(( DM_COLS - 62 ))
    ui_spin "$1"; spin=$REPLY
    ui_bar "$DU_SCAN_DONE" "$DU_SCAN_TOTAL" 18; bar=$REPLY
    if [[ -n $DU_SCAN_LATEST ]]; then
        latest=${DU_SCAN_LATEST#*$'\t'}
        [[ $latest == "$HOME"* ]] && latest="~${latest#"$HOME"}"
        (( room < 12 )) && room=12
        (( ${#latest} > room )) && latest="…${latest: -$(( room - 1 ))}"
        _dm_fmt_r "${DU_SCAN_LATEST%%$'\t'*}"; size=$REPLY
        latest="  ${DIM}·${NC}  ${YLW}${latest}${NC} ${size}"
    fi
    REPLY="  ${spin} ${bar} ${BOLD}${DU_SCAN_DONE}/${DU_SCAN_TOTAL}${NC} folders ${DIM}· ${2}s${NC}${latest}  ${DIM}(q stop · v view)${NC}"
}

# =============================================================================
# § _dm_scan_live ROOT CACHE
#
#   Scans ROOT and shows it happening (see "live scan" above). Without a
#   terminal it just waits for the workers.
#
#   Arguments:
#     ROOT   folder to scan
#     CACHE  file that receives the finished listing
#   Globals:
#     writes DM_SCAN_WORK, DM_RENDER_PID, DM_LAST_DU, DM_VIEW (v key)
#   Returns:
#     0 when the scan finished and CACHE was written; 1 when the user stopped
#     it with q - the partial listing is then in DM_LAST_DU
# =============================================================================
_dm_scan_live() {
    local root=$1 cache=$2 work key txt body='' seq='' newseq status rows
    local -i files_kb frame=0 stopped=0 t0=$SECONDS keys=0
    work=$(mktemp -d "$DM_DIR/scan.XXXXXX") || return 1
    DM_SCAN_WORK=$work
    printf '%s\n' "$DM_VIEW" > "$work/view"

    # On a home scan keep app-level totals under Library without walking
    # those folders again. Only the explorer consumes the extra level.
    local detail=''
    [[ $root == "$HOME" ]] && detail="$HOME/Library"
    du_scan_start "$root" "$work" "$detail"

    if (( DM_TTY )); then
        ( _dm_render_loop "$root" "$work" ) > /dev/null 2>&1 &
        DM_RENDER_PID=$!
        ui_keys_begin && keys=1
        _dm_term_size
        # Something to look at while the first frame is on its way.
        printf '\033[H  %sDisk map%s  %s%s%s\033[K\n\033[J' \
            "${ACCENT}${BOLD}" "$NC" "$WHT" "$(_dm_tilde "$root")" "$NC"
        DM_STATUS_ROW=3
    fi
    : > "$work/files"
    files_kb=$(du_loose_kb "$root" "$work/files") || printf '%s\n' "$root" >> "$work/issues"

    while du_scan_running; do
        if (( ! DM_TTY )); then sleep 0.5; continue; fi

        du_scan_progress "$work"
        _dm_scan_status "$frame" "$(( SECONDS - t0 ))"; status=$REPLY

        # A new frame from the renderer? Paint it; otherwise just the status.
        newseq=''
        [[ -s $work/frame ]] && IFS= read -r newseq < "$work/frame"
        if [[ -n $newseq && $newseq != "$seq" ]]; then
            seq=$newseq
            IFS= read -r -d '' txt < "$work/frame"
            txt=${txt#*$'\n'}                       # drop the sequence line
            rows=${txt%%$'\n'*}; body=${txt#*$'\n'}; body=${body%$'\n'}
            [[ $rows =~ ^[0-9]+$ ]] && _dm_paint "$body" "$status" "$rows"
            _dm_term_size
        else
            _dm_bottom "$status"
        fi
        (( frame++ ))

        if (( keys )); then
            if ! ui_keys_poll; then
                ui_keys_lost && { stopped=1; break; }       # no keyboard: do not wait forever
                continue
            fi
            for key in "${UI_KEYS[@]}"; do
                case $key in
                    q|Q|ESC) stopped=1 ;;
                    v|V)     [[ $DM_VIEW == category ]] && DM_VIEW=cleanup || DM_VIEW=category
                             printf '%s\n' "$DM_VIEW" > "$work/view" ;;
                esac
            done
            (( stopped )) && break
        else
            sleep 0.1
        fi
    done

    (( keys )) && ui_keys_end
    : > "$work/finished"
    if [[ -n $DM_RENDER_PID ]]; then
        kill_tree "$DM_RENDER_PID"; wait "$DM_RENDER_PID" 2>/dev/null
        DM_RENDER_PID=''
    fi

    if (( stopped )); then
        du_scan_stop "$work"
        cache="$work/merged"
        DM_LAST_DU=$cache
    fi
    # The root already includes these files. Individual entries let the
    # renderer and explorer break them out without a second trip to disk.
    cat "$work/files" > "$cache"
    du_scan_merge "$root" "$work" "$files_kb" >> "$cache"
    mv "$work/issues" "$cache.issues"
    DM_SCAN_WORK=''
    (( stopped )) && return 1
    rm -rf "$work"
    return 0
}

# Keep the entire snapshot for the explorer, including the smallest folders.
_dm_scan() {
    local root=$1 cache
    cache=$(_dm_cache_file "$root")
    DM_LISTING=$cache DM_PARTIAL='' DM_LAST_DU=''
    if [[ ! -s $cache ]] && ! _dm_scan_live "$root" "$cache"; then
        DM_LISTING=${DM_LAST_DU:-/dev/null}
        DM_PARTIAL='partial scan (stopped)'
    elif [[ -s $cache.issues ]]; then
        DM_PARTIAL='partial scan (some paths skipped)'
    fi
    _dm_build "$root" "$DM_LISTING"
}

# =============================================================================
# § drawing
#
#   The screen has two parts: the frame (header · map · legend) and, under it,
#   one bottom line (a status while something is being measured, the key help
#   otherwise). A frame is built off-screen and painted in one write: cursor
#   home, every line ending in "clear to end of line", then "clear below".
#   Nothing is blanked first, so repainting does not flicker. The bottom line
#   can be repainted on its own, which is what makes its animation cheap.
# =============================================================================

# =============================================================================
# § _dm_frame ROOT LIVE
#
#   Prints the frame for ROOT at the size set by _dm_term_size: a title line,
#   the four header figures, the treemap with its legend, and a blank line.
#
#   Arguments:
#     ROOT  the folder shown
#     LIVE  1 while ROOT is still being scanned ("found so far")
#   Globals:
#     reads DM_COLS, DM_LINES, DM_VIEW, DM_ROOT_KB, DM_RENDER and
#           the recommendation state (REC_*, DM_RECS_*)
# =============================================================================
_dm_frame() {
    local root=$1 scanning=${2:-0} mode=plain note='in this folder'
    local -i W=$(( DM_COLS - 3 )) H=$(( DM_LINES - 9 ))
    (( W > 220 )) && W=220
    local msg='No allocated space found here.'
    if (( scanning )); then
        note='found so far'; msg='Scanning - folders appear as they are measured...'
    elif [[ -n $DM_PARTIAL ]]; then
        note=$DM_PARTIAL; msg='No readable results yet. Press s to rescan.'
    fi
    if (( _COLOR )); then (( _TRUECOLOR )) && mode=truecolor || mode=256; fi

    local -i sk sn rk rn avail=0 used=0 capacity=0
    _dm_rec_totals
    read -r sk sn rk rn <<< "$REPLY"
    # All figures come from one snapshot of the volume containing this folder.
    read -r capacity used avail <<< "$(df -kP "$root" 2>/dev/null | awk 'NR==2 {print $2, $3, $4}')"

    printf "  ${ACCENT}${BOLD}Disk map${NC}  ${WHT}%s${NC}   ${DIM}%s %s · %s view${NC}\n" \
        "$(_dm_tilde "$root")" "$(_dm_fmt "$DM_ROOT_KB")" "$note" "$DM_VIEW"

    # The header figures fill in as the recommendations are measured.
    local c1 c2 c3 c4 v1 v2 v3 v4 safe_unit=items review_unit=items
    c1="Free now"; c2="Safe to remove"; c3="Needs review"; c4="Volume gap"
    v1=$(_dm_fmt "$avail")
    if (( DM_RECS_READY )); then
        (( sn == 1 )) && safe_unit=item
        (( rn == 1 )) && review_unit=item
        v2="$(_dm_fmt "$sk")  $sn $safe_unit"
        v3="$(_dm_fmt "$rk")  $rn $review_unit"
    elif (( DM_RECS_DONE > 0 )); then
        v2="$(_dm_fmt "$sk")  ${DM_RECS_DONE}/${DM_RECS_TOTAL} checked"
        v3="$(_dm_fmt "$rk")  so far"
    else
        v2="measuring…"; v3="measuring…"
    fi
    [[ -e $DM_DIR/recs.d/partial ]] && c3="Needs review (partial)"
    v4="-"
    if (( capacity <= 0 )); then
        v1="Unavailable"
    elif (( ! scanning )) && [[ -z $DM_PARTIAL ]]; then
        if (( used >= DM_ROOT_KB )); then
            v4="$(_dm_fmt $(( used - DM_ROOT_KB ))) outside map"
        else
            v4="$(_dm_fmt $(( DM_ROOT_KB - used ))) over volume"
        fi
    fi
    if (( DM_COLS < 98 )); then
        printf "  $BGRN%s$NC  %s    $ORG%s$NC  %s\n" "$c2" "$v2" "$c3" "$v3"
        printf "  %s  %s    %s  %s\n" "$c1" "$v1" "$c4" "$v4"
    else
        printf "  ${DIM}%-24s${NC}${BGRN}●${NC} ${DIM}%-22s${NC}${ORG}●${NC} ${DIM}%-22s${NC}${DIM}%s${NC}\n" \
            "$c1" "$c2" "$c3" "$c4"
        printf "  ${BOLD}%-24s${NC}  ${BOLD}%-22s${NC}  ${BOLD}%-22s${NC}${BOLD}%s${NC}\n" "$v1" "$v2" "$v3" "$v4"
    fi
    printf '\n'

    awk -v W="$W" -v H="$H" -v mode="$mode" -v view="$DM_VIEW" \
        -v msg="$msg" \
        -f "$LIB_DIR/diskmap.awk" "${DM_RENDER:-$DM_DIR/render.tsv}"
    printf '\n'
}

# =============================================================================
# § _dm_frame_packed ROOT LIVE
#
#   The frame, ready to paint: the first line is its number of rows, every
#   row after it ends in "clear to end of line".
# =============================================================================
_dm_frame_packed() {
    _dm_frame "$1" "${2:-0}" | awk '{ row[NR] = $0 } END { print NR; for (i = 1; i <= NR; i++) printf "%s\033[K\n", row[i] }'
}

# =============================================================================
# § _dm_paint BODY BOTTOM ROWS
#
#   Paints a packed frame and the bottom line in one write.
#
#   Globals:
#     writes DM_STATUS_ROW  the screen row the bottom line is on
# =============================================================================
_dm_paint() {
    # Line-wrap off: a line wider than the window is cut at the edge instead
    # of wrapping, which would push everything after it down a line.
    _ui_wrap_off
    printf '\033[H%s\n%s\033[K\033[J' "$1" "$2"
    DM_STATUS_ROW=$(( $3 + 1 ))
}

# _dm_bottom TEXT → repaints only the bottom line.
_dm_bottom() { printf '\033[%d;1H%s\033[K' "$DM_STATUS_ROW" "$1"; }

# _dm_help → sets REPLY to the key help shown on the bottom line.
_dm_help() {
    REPLY="  ${DIM}1-9 open  o list  a owners  f Finder  d disk  u up  v view  r clean  s scan  q${NC}"
}

# =============================================================================
# § _dm_recs_status FRAME
#
#   Bottom line while the map is ready but the recommendations are not:
#
#     ⠹ ████████▌     14/20  checking what is safe to remove  ·  keys work: 1-9 o u v s q
#
#   Globals:
#     writes REPLY
# =============================================================================
_dm_recs_status() {
    local spin
    ui_spin "$1"; spin=$REPLY
    ui_bar "$DM_RECS_DONE" "$DM_RECS_TOTAL" 14
    REPLY="  ${spin} ${REPLY} ${BOLD}${DM_RECS_DONE}/${DM_RECS_TOTAL}${NC} checking what is safe to remove  ${DIM}·  keys: 1-9 o a f d u v s q${NC}"
}

# =============================================================================
# § _dm_term_size
#
#   Sets DM_COLS / DM_LINES. Asks the terminal device itself: inside $(…) with
#   stderr silenced, tput sees no terminal at all and falls back to 80 columns.
# =============================================================================
_dm_term_size() {
    local size; size=$(stty size 2>/dev/null < /dev/tty) || size=''
    if [[ $size =~ ^([0-9]+)\ ([0-9]+)$ ]]; then
        DM_LINES=${BASH_REMATCH[1]}; DM_COLS=${BASH_REMATCH[2]}
    else
        DM_COLS=$(tput cols 2>/dev/null || echo 100); DM_LINES=$(tput lines 2>/dev/null || echo 32)
    fi
    (( DM_COLS < 40 )) && DM_COLS=100; (( DM_LINES < 16 )) && DM_LINES=32
    return 0
}

# =============================================================================
# § _dm_draw ROOT
#
#   Paints the finished map of ROOT with the key help under it. Without a
#   terminal it prints the frame once, as plain output.
# =============================================================================
_dm_draw() {
    local root=$1 packed
    _dm_term_size
    if (( ! DM_TTY )); then _dm_frame "$root" 0; return; fi
    packed=$(_dm_frame_packed "$root" 0)
    _dm_help
    _dm_paint "${packed#*$'\n'}" "$REPLY" "${packed%%$'\n'*}"
}

# =============================================================================
# § run_disk_map  (main-menu entry)
#
#   Opens the map of the home folder and handles the keys until the user goes
#   back. The loop wakes ten times a second (key polling): it repaints the map
#   when something changed, and animates the bottom line while the
#   recommendations are still being measured.
# =============================================================================
run_disk_map() {
    local tmp=${TMPDIR:-/tmp}
    DM_DIR=$(mktemp -d "${tmp%/}/mac_cleaner_map.XXXXXX") || { fail "could not create a temp folder"; return 1; }
    DM_VIEW=category; DM_PARTIAL=''; DM_TTY=0; DM_RENDER=''; DM_SCAN_WORK=''; DM_RENDER_PID=''
    [[ -t 0 && -t 1 ]] && DM_TTY=1
    : > "$DM_DIR/render.tsv"

    # Ctrl-C must not leave background workers running.
    trap '_dm_stop_all; _ui_term_restore; exit 130' INT
    if (( DM_TTY )); then clear 2>/dev/null || true; ui_cursor_hide; ui_keys_begin; fi

    local root=$HOME key
    local -i redraw=1 frame=0 leave=0

    _dm_recs_start
    _dm_scan "$root"
    (( DM_TTY )) || _dm_recs_wait
    _dm_recs_poll

    while (( ! leave )); do
        _dm_recs_poll && redraw=1
        if (( redraw )); then _dm_draw "$root"; redraw=0; fi

        # Not interactive: one static picture is all we can do.
        (( DM_TTY )) || { printf '\n'; break; }

        if (( ! DM_RECS_READY )); then
            _dm_recs_status "$frame"; _dm_bottom "$REPLY"; (( frame++ ))
        fi

        if ! ui_keys_poll; then
            ui_keys_lost && leave=1                         # no keyboard: go back instead of spinning
            continue
        fi
        redraw=1
        for key in "${UI_KEYS[@]}"; do
            case $key in
                [1-9])
                    if [[ -d ${DM_TILE_PATHS[key]:-} ]] && _dm_under_home "${DM_TILE_PATHS[key]}"; then
                        root=${DM_TILE_PATHS[key]}; _dm_scan "$root"
                    fi ;;
                d|D)
                    _dm_inspect_disk
                    ui_cursor_hide
                    break ;;
                o|O|a|A|f|F)
                    _dm_explore "$root" "$key"
                    ui_cursor_hide
                    if [[ -n $DM_DEST ]]; then root=$DM_DEST; _dm_scan "$root"; fi
                    break ;;  # discard keys buffered before the picker opened
                u|U|LEFT|BACKSPACE)
                    if [[ $root != "$HOME" ]]; then root=${root%/*}; _dm_scan "$root"; fi ;;
                v|V)
                    [[ $DM_VIEW == category ]] && DM_VIEW=cleanup || DM_VIEW=category ;;
                r|R|c|C)
                    ui_keys_end                      # prompts and password entry need a normal terminal
                    ui_cursor_show
                    _dm_bottom ''; printf '\n'
                    _dm_recs_wait
                    if _dm_recommend; then
                        rm -f "$DM_DIR"/du_*
                        clear 2>/dev/null || true; ui_cursor_hide; ui_keys_begin
                        _dm_recs_start
                        if [[ ! -d $root ]] || ! _dm_under_home "$root"; then root=$HOME; fi
                        _dm_scan "$root"
                    else
                        ui_cursor_hide; ui_keys_begin
                    fi
                    break ;;
                s|S)
                    rm -f "$DM_DIR"/du_*
                    _dm_recs_start
                    _dm_scan "$root" ;;
                q|Q|b|B|ESC)
                    leave=1 ;;
            esac
            (( leave )) && break
        done
    done

    _dm_stop_all
    if (( DM_TTY )); then ui_keys_end; ui_cursor_show; _ui_wrap_on; fi
    trap '_ui_term_restore; exit 130' INT
    printf '\n'
    rm -rf "$DM_DIR"
}
