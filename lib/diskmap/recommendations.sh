#!/usr/bin/env bash
# Each worker publishes a complete group atomically, even when it found
# nothing. Each line is a separate choice with the path and its scan identity.
# TSV: key, risk, allocated KB, label, display path, target, identity.
_dm_measure_group() {
    local key=$1 risk=$2 title=$3 p kb stamp
    case $key in
        docker) _dm_docker_rows; return ;;
        projects) _dm_scan_projects ;;
        gobuild|gomod) command -v go >/dev/null || return 0 ;;
    esac
    local -a paths=()
    if [[ $key == sims ]]; then
        local id
        while IFS= read -r id; do
            p="$HOME/Library/Developer/CoreSimulator/Devices/$id"
            [[ -n $id && -d $p ]] && _dm_under_home "$p" && paths+=("$p")
        done <<< "$(_dm_dead_devices)"
    else
        while IFS= read -r p; do
            [[ -n $p && -d $p && -O $p ]] && _dm_under_home "$p" && paths+=("$p")
        done <<< "$(_dm_rec_paths "$key")"
    fi
    (( ${#paths[@]} )) || return 0

    # Batch the du calls so hundreds of app caches do not start hundreds
    # of processes. Only paths from discovery can become actionable rows.
    local sizefile="$DM_DIR/recs.d/$key.sizes" label
    run_timeout "$SCAN_TIMEOUT" du -skx "${paths[@]}" > "$sizefile" 2>/dev/null || : > "$DM_DIR/recs.d/partial"
    while IFS=$'\t' read -r kb p; do
        [[ $kb =~ ^[0-9]+$ ]] && (( kb >= 1024 )) || continue
        stamp=$(_dm_stamp "$p") || continue
        label=$title
        case $key in
            appcache) _dm_cache_risk "$p"; risk=$REPLY; label="Cache · ${p##*/}" ;;
            projects) label="${p##*/} · ${p%/*}"; label=${label/"$HOME"/\~} ;;
            sims)     label="Unavailable simulator · ${p##*/}" ;;
        esac
        printf '%s\t%s\t%s\t%s\t~%s\t%s\t%s\n' "$key" "$risk" "$kb" "$label" "${p#"$HOME"}" "$p" "$stamp"
    done < "$sizefile"
}

_dm_recs_row() {
    local file="$DM_DIR/recs.d/$1"
    _dm_measure_group "$2" "$3" "$4" > "$file.tmp"
    mv "$file.tmp" "$file.row"
}

_dm_recs_measure() {
    local dir="$DM_DIR/recs.d" key status label
    local -i i=0
    while IFS='|' read -r key status label; do
        _dm_recs_row "$(printf '%02d' "$i")" "$key" "$status" "$label" &
        (( i++ ))
    done <<< "$(_dm_recs_table)"
    wait
    : > "$dir/complete"
}

# § _dm_recs_start
#
#   Starts measuring the recommendations in the background, alongside the map
#   scan, and returns at once. A measurement still running from before (the
#   user asked for a rescan) is stopped first.
#
#   Globals:
#     writes DM_RECS_PID, DM_RECS_READY, DM_RECS_DONE, DM_RECS_TOTAL, REC_*
# =============================================================================
# shellcheck disable=SC2034  # results read by actions/disk_map.sh
_dm_recs_start() {
    [[ -n $DM_RECS_PID ]] && kill -0 "$DM_RECS_PID" 2>/dev/null && kill_tree "$DM_RECS_PID"
    DM_RECS_READY=0 DM_RECS_DONE=0
    DM_RECS_TOTAL=$(( $(_dm_recs_table | wc -l) + 0 ))
    REC_KEY=(); REC_STATUS=(); REC_KB=(); REC_LABEL=(); REC_SHOW=(); REC_TARGET=(); REC_STAMP=()
    rm -rf "$DM_DIR/recs.d"; mkdir -p "$DM_DIR/recs.d"
    ( _dm_recs_measure ) > /dev/null 2>&1 &
    DM_RECS_PID=$!
}

# =============================================================================
# § _dm_recs_poll
#
#   Loads the recommendations measured so far.
#
#   Globals:
#     writes REC_* (the rows known so far, in table order), DM_RECS_DONE,
#            DM_RECS_READY (1 once all of them are in)
#   Returns:
#     0 when something changed since the last call - the caller should redraw;
#     1 when nothing is new
# =============================================================================
_dm_recs_poll() {
    (( DM_RECS_READY )) && return 1
    local dir="$DM_DIR/recs.d" f k s b l w p stamp
    local -i n=0 complete=0
    [[ -e $dir/complete ]] && complete=1
    for f in "$dir"/*.row; do [[ -e $f ]] && (( n++ )); done
    (( n == DM_RECS_DONE && ! complete )) && return 1

    REC_KEY=(); REC_STATUS=(); REC_KB=(); REC_LABEL=(); REC_SHOW=(); REC_TARGET=(); REC_STAMP=()
    for f in "$dir"/*.row; do
        [[ -s $f ]] || continue
        while IFS=$'\t' read -r k s b l w p stamp; do
            [[ $b =~ ^[0-9]+$ ]] || continue
            REC_KEY+=("$k"); REC_STATUS+=("$s"); REC_KB+=("$b"); REC_LABEL+=("$l")
            REC_SHOW+=("$w"); REC_TARGET+=("$p"); REC_STAMP+=("$stamp")
        done < "$f"
    done
    DM_RECS_DONE=$n DM_RECS_READY=$complete
    return 0
}

# _dm_wait_pid PID → returns once the process has exited.
_dm_wait_pid() { while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; }

# Blocks (with a spinner) until every recommendation has been measured.
_dm_recs_wait() {
    (( DM_RECS_READY )) && return 0
    kill -0 "${DM_RECS_PID:-0}" 2>/dev/null \
        && spinner_run "Finishing the space measurements" _dm_wait_pid "$DM_RECS_PID"
    _dm_recs_poll
    return 0
}

# Totals for the header: REPLY="safe_kb safe_n review_kb review_n"
_dm_rec_totals() {
    local -i i sk=0 sn=0 rk=0 rn=0 b
    for (( i=0; i<${#REC_KEY[@]}; i++ )); do
        b=${REC_KB[i]}; (( b < 0 )) && b=0
        if [[ ${REC_STATUS[i]} == safe ]]; then (( sk += b, sn++ )); else (( rk += b, rn++ )); fi
    done
    REPLY="$sk $sn $rk $rn"
}

# =============================================================================
# Show the same measured choices in both the picker and the final prompt.
# Clearing the Trash is deliberately a separate transaction.
_dm_recommend() {
    local -i n=${#REC_KEY[@]} i empty=0 commands=0 moved=0 failed=0
    local rows="$DM_DIR/choices.tsv" answer action hint='Only known caches start checked'
    if (( ! n )); then say "No eligible cleanup items found."; sleep 1; return 1; fi
    [[ -e $DM_DIR/recs.d/partial ]] && hint="Partial results · some paths skipped"
    for (( i=0; i<n; i++ )); do
        printf '%s\t%s\t%s\t%s\t%s\n' "$i" "${REC_LABEL[i]}" "${REC_SHOW[i]}" "${REC_KB[i]}" "${REC_STATUS[i]}"
    done > "$rows"
    ui_picker --sort size --verb preview --hint "$hint" --preselect all "Disk map cleanup" "$rows"
    (( ! PICKER_CANCELLED && ${#PICKER_RESULT[@]} )) || return 1

    _ui_wrap_on
    say "Review selected actions"
    for i in "${PICKER_RESULT[@]}"; do
        case ${REC_KEY[i]} in
            trash) empty=1 ;;
            docker*|sims|gobuild|gomod) commands=1 ;;
        esac
        info "${REC_LABEL[i]} · $(_dm_fmt "${REC_KB[i]}") · ${REC_SHOW[i]}"
        _dm_action_text "${REC_KEY[i]}" "${REC_TARGET[i]}"
        info "  $REPLY"
    done
    if (( empty )); then
        if (( ${#PICKER_RESULT[@]} != 1 )); then
            warn "Choose Empty Trash alone so newly moved files stay recoverable."
            sleep 2; return 1
        fi
        printf '  Type EMPTY to permanently delete everything in ~/.Trash: '
        IFS= read -r answer && [[ $answer == EMPTY ]] || return 1
    elif (( commands )); then
        warn "Tool commands bypass Trash and cannot be undone."
        printf '  Type RUN to confirm all selected actions: '
        IFS= read -r answer && [[ $answer == RUN ]] || return 1
    else
        printf '  Move the selected folders to Trash? [y/N] '
        IFS= read -r answer && [[ $answer == [yY] ]] || return 1
    fi

    for i in "${PICKER_RESULT[@]}"; do
        _dm_action_text "${REC_KEY[i]}" "${REC_TARGET[i]}"; action=$REPLY
        step "$action · ${REC_SHOW[i]}"
        if _dm_apply "${REC_KEY[i]}" "${REC_TARGET[i]}" "${REC_STAMP[i]}"; then
            if [[ $action == 'Move to Trash' ]]; then (( moved += REC_KB[i] )); fi
            ok "Completed · ${REC_LABEL[i]}"
        else
            (( failed++ ))
            warn "Skipped or failed · ${REC_SHOW[i]} (changed, blocked or in use)"
        fi
    done
    (( moved )) && info "$(human_size "$moved") moved to Trash. Space is released when you empty it."
    info "$failed skipped or failed · $(disk_free)"
    printf '  Press any key to rescan…'
    IFS= read -rsn1 _
    return 0
}
