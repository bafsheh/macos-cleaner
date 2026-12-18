#!/usr/bin/env bash
# =============================================================================
# tests/test_diskscan.sh  ·  Tests for the folder scanner and what is built on it
#
#   Sourced by tests/run_tests.sh. Covers lib/helpers/duscan.sh (the parallel
#   scanner), the cleanup's disk usage report, and the disk map.
#
#   2026-11-25 · user report (screenshot): "Clean up" sat at
#       ▸ [Home directory (~) - top 30 by size]
#           path    : /Users/…  (depth 1)
#     for minutes "without any reason and not showing anything".
#     Root cause: the report ran one `du -hd 1 ~` in the foreground. It prints
#     nothing until it has walked the whole home folder on a single core, had
#     no progress display, no time limit and no way to skip it. On that Mac
#     one tree of git worktrees five levels down took 72 s on its own.
#     The same single slow tree also set the pace of the disk map.
#     Fix: both now use a scanner that splits a folder that takes too long over
#     all workers; the report shows live progress, can be skipped with `s`,
#     and stops after REPORT_TIMEOUT.
# =============================================================================

# A small tree with known content: two levels of folders, files at each level,
# a folder that is pre-split by name (Library), and a deeper tree.
make_tree() {
    local r=$1
    mkdir -p "$r/alpha/sub1" "$r/alpha/sub2/deep/deeper" "$r/beta" "$r/Library/Caches/x" "$r/Library/Logs" "$r/empty"
    dd if=/dev/zero of="$r/top.bin"                          bs=1024 count=20  2>/dev/null
    dd if=/dev/zero of="$r/alpha/a.bin"                      bs=1024 count=100 2>/dev/null
    dd if=/dev/zero of="$r/alpha/sub1/b.bin"                 bs=1024 count=200 2>/dev/null
    dd if=/dev/zero of="$r/alpha/sub2/deep/deeper/c.bin"     bs=1024 count=300 2>/dev/null
    dd if=/dev/zero of="$r/beta/d.bin"                       bs=1024 count=50  2>/dev/null
    dd if=/dev/zero of="$r/Library/loose.bin"                bs=1024 count=10  2>/dev/null
    dd if=/dev/zero of="$r/Library/Caches/x/e.bin"           bs=1024 count=400 2>/dev/null
}

# Scans ROOT to the end and writes the listing to $TEST_TMP/listing.
scan_to_the_end() {
    local root=$1 work="$TEST_TMP/scanwork"
    rm -rf "$work"; mkdir -p "$work"
    du_scan_start "$root" "$work"
    while du_scan_running; do sleep 0.1; done
    du_scan_progress "$work"
    du_scan_merge "$root" "$work" "$(du_loose_kb "$root")" > "$TEST_TMP/listing"
}

# KB the listing gives for PATH ('' when it is not listed).
listed_kb() { awk -F'\t' -v p="$1" '$2 == p { print $1 }' "$TEST_TMP/listing"; }
# KB plain du gives for PATH.
du_kb() { /usr/bin/du -sk "$1" | cut -f1; }

# ── the scanner ─────────────────────────────────────────────────────────────

test_scan_reports_the_same_sizes_as_du() {
    local r="$TEST_TMP/tree" p
    make_tree "$r"
    scan_to_the_end "$r"

    for p in "$r" "$r/alpha" "$r/alpha/sub1" "$r/alpha/sub2" "$r/beta" "$r/Library" "$r/Library/Caches"; do
        assert "size of ${p#"$TEST_TMP"/}: scan $(listed_kb "$p") KB, du $(du_kb "$p") KB" \
            test "$(listed_kb "$p")" = "$(du_kb "$p")"
    done
    assert "every job finished ($DU_SCAN_DONE of $DU_SCAN_TOTAL)" test "$DU_SCAN_DONE" -eq "$DU_SCAN_TOTAL"
    assert "nothing is marked as still growing" test -z "$(awk -F'\t' '$3 == 1' "$TEST_TMP/listing")"
    assert "folders three levels down are not listed" test -z "$(listed_kb "$r/alpha/sub2/deep")"
}

# Splitting a folder over several jobs must not change what it adds up to.
test_scan_split_into_pieces_adds_up_to_the_same_sizes() {
    local r="$TEST_TMP/tree" p
    make_tree "$r"
    export DU_SPLIT_SECS=0            # split every folder, as deep as allowed
    scan_to_the_end "$r"

    assert "the folders really were split into more jobs ($DU_SCAN_TOTAL)" test "$DU_SCAN_TOTAL" -gt 6
    for p in "$r" "$r/alpha" "$r/alpha/sub1" "$r/alpha/sub2" "$r/beta" "$r/Library" "$r/Library/Caches"; do
        assert "size of ${p#"$TEST_TMP"/}: scan $(listed_kb "$p") KB, du $(du_kb "$p") KB" \
            test "$(listed_kb "$p")" = "$(du_kb "$p")"
    done
}

# A stand-in for du that makes some folders slow:
#   w1, w2 …   take 1 s each
#   a folder that CONTAINS w* folders takes SLOW_SECS (default 30) - like one
#              `du` over a huge tree; splitting it up is the way out
#   stuck*     takes SLOW_SECS and has nothing to split - only a time limit
#              or the user can end the wait
make_slow_du() {
    cat > "$TEST_TMP/bin/du" <<'STUB'
#!/bin/bash
for last; do :; done                                   # the path is the last argument
trap 'kill $nap 2>/dev/null; exit 143' TERM
case ${last##*/} in
    w[0-9]*) sleep 1 & nap=$!; wait $nap ;;
    stuck*)  sleep "${SLOW_SECS:-30}" & nap=$!; wait $nap ;;
    *) if [[ -n $(find "$last" -type d -name 'w[0-9]*' -print -quit 2>/dev/null) ]]; then
           sleep "${SLOW_SECS:-30}" & nap=$!; wait $nap
       fi ;;
esac
exec /usr/bin/du "$@"
STUB
    chmod +x "$TEST_TMP/bin/du"
}

# User saw: the scan waited on one deep folder while every other worker idled.
test_scan_spreads_one_slow_deep_folder_over_all_workers() {
    local r="$TEST_TMP/home2" i
    mkdir -p "$r/small"; echo x > "$r/small/f"
    for i in 1 2 3 4 5 6 7 8; do
        mkdir -p "$r/work/client/trees/w$i"; echo x > "$r/work/client/trees/w$i/f"
    done
    make_slow_du
    export DM_JOBS=8

    local -i t0=$SECONDS
    scan_to_the_end "$r"
    local -i took=$(( SECONDS - t0 ))

    # One du over "work" would take 30 s. Split level by level (1 s each) and
    # then measured side by side (1 s), it is a handful of seconds.
    assert "the scan took ${took}s - the slow tree was not split up" test "$took" -lt 15
    assert "the slow tree is still measured in full" test -n "$(listed_kb "$r/work")"
    assert "and so is its sub-folder" test -n "$(listed_kb "$r/work/client")"
}

test_scan_can_be_stopped_and_keeps_what_it_measured() {
    local r="$TEST_TMP/home3" work="$TEST_TMP/scanwork"
    mkdir -p "$r/quick" "$r/stuck" "$work"
    dd if=/dev/zero of="$r/quick/f" bs=1024 count=64 2>/dev/null
    make_slow_du

    du_scan_start "$r" "$work"
    sleep 2
    local -i t0=$SECONDS
    du_scan_stop "$work"
    refute "no worker is left running" du_scan_running
    assert "stopping is quick ($(( SECONDS - t0 ))s)" test $(( SECONDS - t0 )) -lt 5
    du_scan_merge "$r" "$work" 0 > "$TEST_TMP/listing"
    assert "what was measured before the stop is kept" test "$(listed_kb "$r/quick")" = "$(du_kb "$r/quick")"
}

# ── the cleanup's disk usage report ─────────────────────────────────────────

# User saw: the report line appeared and then nothing, for minutes.
test_disk_report_does_not_freeze_on_a_slow_folder() {
    local r="$HOME/data" out
    mkdir -p "$r/photos" "$r/stuck"
    dd if=/dev/zero of="$r/photos/p" bs=1024 count=2048 2>/dev/null
    make_slow_du
    export REPORT_TIMEOUT=2

    local -i t0=$SECONDS
    out=$(report_largest_dirs "$r" "Data folder" 10)
    local -i took=$(( SECONDS - t0 ))

    assert "the report came back after ${took}s instead of waiting 30s for the slow folder" test "$took" -lt 12
    assert "the folders that were measured are listed: $out" grep -q "2.0 MB  ~/data/photos" <<< "$out"
    assert "it says the measuring was cut short"            grep -q "stopped after 2s" <<< "$out"
}

test_disk_report_shows_progress_and_can_be_skipped() {
    local r="$HOME/data" out
    mkdir -p "$r/photos" "$r/stuck"
    dd if=/dev/zero of="$r/photos/p" bs=1024 count=2048 2>/dev/null
    make_slow_du

    local -i t0=$SECONDS
    out=$(run_on_terminal 2 s "report_largest_dirs '$r' 'Data folder' 10")
    local -i took=$(( SECONDS - t0 ))

    assert "a progress line is shown while it measures" grep -q "folders measured" <<< "$out"
    assert "the progress line says how to skip"          grep -q "s to skip" <<< "$out"
    assert "pressing s ends the wait (took ${took}s)"    test "$took" -lt 12
    assert "the report says it was skipped"              grep -q "skipped" <<< "$out"
    assert "what was measured is still listed"           grep -q "photos" <<< "$out"
}

test_disk_report_measures_the_home_folder_once_for_both_lists() {
    make_tree "$HOME"
    report_reset
    report_largest_dirs "$HOME" "Home" 10 > "$TEST_TMP/first.out"
    # A second scan would call du again: let it fail loudly if that happens.
    printf '#!/bin/bash\necho "du was called again: $*" >> "%s/again"\nexec /usr/bin/du "$@"\n' "$TEST_TMP" > "$TEST_TMP/bin/du"
    chmod +x "$TEST_TMP/bin/du"
    local out; out=$(report_largest_dirs "$HOME/Library" "Library" 10)

    assert "the Library list comes from the first measurement" test ! -e "$TEST_TMP/again"
    assert "it lists the folders inside Library: $out" grep -q "Library/Caches" <<< "$out"
    assert "largest first"  test "$(grep -n 'alpha' "$TEST_TMP/first.out" | cut -d: -f1)" -lt "$(grep -n 'beta' "$TEST_TMP/first.out" | cut -d: -f1)"
}

# ── the disk map ────────────────────────────────────────────────────────────

test_disk_map_recommendations_arrive_one_by_one_and_then_report_ready() {
    export TMPDIR="$TEST_TMP/tmp"; mkdir -p "$TMPDIR"
    DM_DIR="$TEST_TMP/dm"; mkdir -p "$DM_DIR"
    mkdir -p "$HOME/.npm/_cacache" "$HOME/.gradle/caches"
    dd if=/dev/zero of="$HOME/.npm/_cacache/big" bs=1024 count=3072 2>/dev/null
    echo tiny > "$HOME/.gradle/caches/small"          # under 1 MB: no row

    # Half-way: two rows are in, the measurement is not complete.
    mkdir -p "$DM_DIR/recs.d"
    DM_RECS_READY=0 DM_RECS_DONE=0 DM_RECS_TOTAL=20
    printf 'trash\tsafe\t2048\tTrash\t~/.Trash\n' > "$DM_DIR/recs.d/00.row"
    : > "$DM_DIR/recs.d/01.row"
    assert "new rows are noticed" _dm_recs_poll
    assert "one row is shown, two are counted as checked" test "${#REC_KEY[@]}" -eq 1 -a "$DM_RECS_DONE" -eq 2
    assert "not ready yet" test "$DM_RECS_READY" -eq 0
    refute "nothing new: no redraw needed" _dm_recs_poll

    # The real thing, to the end.
    _dm_recs_start
    local -i waited=0
    until [[ -e $DM_DIR/recs.d/complete ]] || (( waited++ > 300 )); do sleep 0.1; done
    assert "the measurement finishes" test -e "$DM_DIR/recs.d/complete"
    _dm_recs_poll
    assert "ready once everything is in" test "$DM_RECS_READY" -eq 1
    assert "every recommendation was checked ($DM_RECS_DONE/$DM_RECS_TOTAL)" test "$DM_RECS_DONE" -eq "$DM_RECS_TOTAL"
    local keys=" ${REC_KEY[*]:-} "
    assert "the npm cache (3 MB) is recommended:$keys"  test "${keys/ npm /}" != "$keys"
    assert "a folder under 1 MB gets no row:$keys"      test "${keys/ gradle /}" = "$keys"
    _dm_stop_all
}

test_disk_map_draws_the_home_folder_without_a_terminal() {
    export TMPDIR="$TEST_TMP/tmp"; mkdir -p "$TMPDIR"
    make_tree "$HOME"
    local out; out=$(run_disk_map)
    assert "the map has its title: $out"      grep -q "Disk map" <<< "$out"
    assert "the biggest folder is on the map" grep -q "Library" <<< "$out"
    assert "the header is filled in"          grep -q "Safe to remove" <<< "$out"
    assert "nothing is left running"          test -z "$(pgrep -f "$TEST_TMP" || true)"
}

test_status_line_sizes_match_the_slower_formatter() {
    local kb
    for kb in 0 512 1023 1024 5000 1048575 1048576 3500000 104857599 104857600 500000000; do
        _dm_fmt_r "$kb"
        assert "size text for $kb KB: fast [$REPLY], reference [$(_dm_fmt "$kb")]" test "$REPLY" = "$(_dm_fmt "$kb")"
    done
}

test_disk_map_explorer_includes_hidden_tiles_and_large_files() {
    local i rows
    DM_DIR="$TEST_TMP/map"; mkdir -p "$DM_DIR"
    for (( i=1; i<=18; i++ )); do
        mkdir "$HOME/folder $i"
        echo data > "$HOME/folder $i/item"
    done
    dd if=/dev/zero of="$HOME/VM disk.raw" bs=1024 count=1536 2>/dev/null
    dd if=/dev/zero of="$HOME/VM disk.raw" bs=1024 seek=500000 count=1 conv=notrunc 2>/dev/null
    ln -s "$TEST_TMP" "$HOME/link"
    _dm_scan "$HOME"
    assert "the sparse file is shown by name" grep -Fq 'VM disk.raw' "$DM_DIR/render.tsv"
    assert "allocated space counted once" test "$DM_ROOT_KB" = "$(du_kb "$HOME")"
    rows=$(_dm_rows "$HOME" folders)
    assert "open includes all 18 folders, even those grouped together" test "$(grep -c 'folder ' <<< "$rows")" -eq 18
    refute "files are never offered for navigation" grep -q 'VM disk' <<< "$rows"
    rows=$(_dm_rows "$HOME" finder)
    assert "Finder can reveal a large file" grep -Fq "$HOME/VM disk.raw" <<< "$rows"
    refute "symlinks are not destinations" grep -q '/link' <<< "$rows"
    assert "an exact path survives the picker" test "$(printf '%s\n' "$rows" | cut -f1 | grep 'VM disk')" = "$HOME/VM disk.raw"
}

test_disk_map_owners_partition_the_full_scan() {
    local owners paths
    DM_DIR="$TEST_TMP/map"; mkdir "$DM_DIR"
    DM_LISTING="$DM_DIR/listing"
    printf '%s\n' "500	$HOME/Library" "300	$HOME/Library/Caches" "150	$HOME/Library/Developer" \
        "50	$HOME/.npm" "40	$HOME/.npm/_cacache" "30	$HOME/.npm-backup" "600	$HOME" > "$DM_LISTING"
    owners=$(_dm_rows "$HOME" owners)
    assert "owners add up to the folder once" test "$(awk -F'\t' '{s+=$4} END {print s}' <<< "$owners")" = 600
    assert "npm keeps its own and inherited bytes only" test "$(awk -F'\t' '$1=="npm" {print $4}' <<< "$owners")" = 50
    assert "a nested owner overrides its parent" test "$(awk -F'\t' '$1=="App caches" {print $4}' <<< "$owners")" = 300
    paths=$(_dm_rows "$HOME" paths npm)
    assert "owner details reconcile to its total" test "$(awk -F'\t' '{s+=$4} END {print s}' <<< "$paths")" = 50
    refute "similar names are unrelated" grep -q 'npm-backup' <<< "$paths"
}

test_disk_map_marks_incomplete_scans_and_remembers_on_return() {
    DM_DIR="$TEST_TMP/map"; mkdir -p "$DM_DIR" "$HOME/locked" "$HOME/ok"
    echo x > "$HOME/ok/item"
    cat > "$TEST_TMP/bin/du" <<'STUB'
#!/bin/bash
for last; do :; done
[[ ${last##*/} == locked ]] && exit 1
exec /usr/bin/du "$@"
STUB
    chmod +x "$TEST_TMP/bin/du"
    _dm_scan "$HOME"
    _dm_scan "$HOME/ok"
    _dm_scan "$HOME"
    local frame; frame=$(_dm_frame "$HOME" 0)
    assert "the cached map warns about missing data" grep -qi 'partial' <<< "$frame"
    assert "the folder picker identifies the affected folder" grep -q 'locked.*partial' <<< "$(_dm_rows "$HOME" folders)"
    assert "readable data is retained" grep -q 'ok' <<< "$frame"
    refute "the gap cannot be attributed to system files" grep -q 'system & apps' <<< "$frame"
}

test_disk_map_project_cleanup_requires_evidence_and_rechecks_it() {
    local app="$HOME/Projects/app" fake="$HOME/Projects/notes"
    DM_DIR="$TEST_TMP/map"; mkdir -p "$DM_DIR" "$app/.next" "$fake/.next"
    git -C "$app" init -q
    touch "$app/package.json"; echo .next > "$app/.gitignore"
    _dm_scan_projects
    assert "recognized build output is listed" grep -Fxq "$app/.next" "$DM_DIR/list_projects"
    refute "a lookalike is kept" grep -Fxq "$fake/.next" "$DM_DIR/list_projects"
    _dm_status "$fake/.next"
    assert "a name alone cannot mark personal data safe" test "$REPLY" = -
    local stamp; stamp=$(_dm_stamp "$app/.next")
    rm "$app/package.json"
    refute "the project marker must still exist" _dm_apply projects "$app/.next" "$stamp"
    assert "a changed project is kept" test -d "$app/.next"
    assert "unrelated folders survive" test -d "$fake/.next"
}

test_disk_map_never_preselects_trash_or_project_output() {
    local table; table=$(_dm_recs_table)
    assert "Trash needs review" grep -q '^trash|review|' <<< "$table"
    assert "project output needs review" grep -q '^projects|review|' <<< "$table"
}

test_disk_map_keyboard_filters_and_opens_one_folder() {
    local out
    mkdir "$HOME/Big" "$HOME/Smaller"
    printf '2048\t%s/Big\n1024\t%s/Smaller\n3072\t%s\n' "$HOME" "$HOME" "$HOME" > "$TEST_TMP/map"
    out=$(run_on_terminal 1 $'a /small\n' '
        DM_DIR=$TEST_TMP DM_LISTING=$TEST_TMP/map
        ui_keys_lost() { (( SECONDS > 4 )); }
        _dm_explore "$HOME" o
        echo "chosen=$DM_DEST"')
    assert "single mode offers filtering" grep -q '/ filter' <<< "$out"
    refute "no checkboxes in navigation" grep -q 'space tick' <<< "$out"
    assert "one filtered folder opens" grep -Fq "chosen=$HOME/Smaller" <<< "$out"
}

test_disk_map_owner_drilldown_only_reveals_exact_path() {
    DM_DIR=$TEST_TMP DM_LISTING=$TEST_TMP/map
    mkdir -p "$HOME/Library/Caches" "$HOME/My files"
    printf '2000\t%s/Library\n2000\t%s/Library/Caches\n10\t%s/My files\n2010\t%s\n' \
        "$HOME" "$HOME" "$HOME" "$HOME" > "$DM_LISTING"
    make_stub open
    _dm_explore "$HOME" a <<< $'1\n1' > /dev/null
    assert "reveals the largest owner's folder" grep -Fxq "open -R $HOME/Library/Caches" "$TEST_TMP/calls.log"
    _dm_explore "$HOME" f <<< '2' > /dev/null
    assert "reveals a folder with spaces" grep -Fxq "open -R $HOME/My files" "$TEST_TMP/calls.log"
    _dm_explore "$HOME" f <<< '' > /dev/null
    assert "cancelling does nothing" test "$(wc -l < "$TEST_TMP/calls.log")" -eq 2
}

test_disk_map_refuses_a_redirected_parent_and_tracked_files() {
    local app="$HOME/Projects/app"
    mkdir -p "$app/.next"
    git -C "$app" init -q
    touch "$app/package.json" "$app/.next/keep"
    echo .next > "$app/.gitignore"
    git -C "$app" add -f -- .next/keep
    refute "tracked output is protected" _dm_project_candidate "$app/.next"
    mv "$app" "$TEST_TMP/elsewhere"
    ln -s "$TEST_TMP/elsewhere" "$app"
    refute "a symlinked parent is rejected" _dm_under_home "$app/.next"
    refute "parent traversal is rejected" _dm_under_home "$HOME/Projects/../Documents"
    refute "a sibling home is rejected" _dm_under_home "${HOME}2"
}

test_disk_map_home_owners_include_apps_inside_library() {
    local owners base="$HOME/Library" mode
    DM_DIR="$TEST_TMP/map"
    mkdir -p "$DM_DIR" "$base/Containers/com.docker.docker/Data" "$base/Caches/Homebrew" "$base/Caches/Other"
    echo x > "$base/Containers/com.docker.docker/Data/VM.raw"
    echo y > "$base/Caches/Homebrew/archive"
    echo z > "$base/Caches/Other/data"
    for mode in 1 0; do
        DU_SPLIT_SECS=$mode
        rm -f "$DM_DIR"/du_*
        _dm_scan "$HOME"
        owners=$(_dm_rows "$HOME" owners)
        assert "Docker is visible from home" grep -q '^Docker Desktop' <<< "$owners"
        assert "Homebrew has its own total" grep -q '^Homebrew' <<< "$owners"
        assert "only other caches remain" test "$(awk -F'\t' '$1=="App caches" {print $4}' <<< "$owners")" = "$(du_kb "$base/Caches/Other")"
        assert "the extra level never inflates the map" test "$DM_ROOT_KB" = "$(du_kb "$HOME")"
    done
}

test_disk_map_volume_gap_uses_the_current_folder_volume() {
    DM_DIR=$TEST_TMP
    : > "$DM_DIR/render.tsv"
    DM_ROOT_KB=1024
    make_stub df $'header\n/dev/test 10000 4096 1000 80% /test'
    local out; out=$(_dm_frame "$HOME" 0)
    assert "reads the mapped volume" grep -Fq "df -kP $HOME" "$TEST_TMP/calls.log"
    assert "uses volume used, excluding other APFS volumes" grep -q '3 MB outside map' <<< "$out"
    DM_PARTIAL='partial scan (stopped)'
    out=$(_dm_frame "$HOME" 0)
    assert "the stopped scan stays labelled" grep -Fq "$DM_PARTIAL" <<< "$out"
    refute "no gap inferred after cancellation" grep -q 'outside map' <<< "$out"
}
