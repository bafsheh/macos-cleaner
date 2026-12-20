#!/usr/bin/env bash
# All operations are argv-based. There is no permanent delete fallback when
# macOS refuses to move a folder to Trash.
_dm_trash() {
    if [[ -x /usr/bin/trash ]]; then
        run_timeout "$DIR_TIMEOUT" /usr/bin/trash "$1"
    else
        run_timeout "$DIR_TIMEOUT" /usr/bin/osascript \
            -e 'on run argv' \
            -e 'set targetFolder to POSIX file (item 1 of argv) as alias' \
            -e 'tell application "Finder" to delete targetFolder' \
            -e 'end run' "$1"
    fi
}

# Query the local Desktop socket explicitly, never a remote/default context.
_dm_docker_socket() {
    local sock="$HOME/.docker/run/docker.sock"
    [[ -S $sock && -O $sock && -z ${DOCKER_CONTEXT:-} && -z ${DOCKER_HOST:-} ]] || return 1
    _dm_under_home "$sock" && printf '%s' "$sock"
}

_dm_docker_rows() {
    local sock
    sock=$(_dm_docker_socket) || return 0
    run_timeout 15 docker --host "unix://$sock" system df --format $'{{.Type}}\t{{.Reclaimable}}' 2>/dev/null |
        DM_SOCKET="$sock" awk -F'\t' '
        BEGIN {
            key["Build Cache"]="dockerbuild"; title["Build Cache"]="Unused Docker build cache"
            key["Images"]="dockerimages"; title["Images"]="Unused Docker images"
            key["Containers"]="dockerstopped"; title["Containers"]="Stopped containers and their data"
            scale["B"]=1; scale["KB"]=1e3; scale["MB"]=1e6; scale["GB"]=1e9; scale["TB"]=1e12
        }
        $1 in key {
            raw = $2; sub(/ *\(.*/, "", raw)
            if (raw !~ /^[0-9]+([.][0-9]+)? *[kKMGT]?B$/) next
            unit = raw; sub(/^[0-9. ]+/, "", unit)
            kb = int(raw * scale[toupper(unit)] / 1024)
            if (kb > 0) printf "%s\treview\t%.0f\t%s\tLocal Docker Desktop\t%s\t-\n", key[$1], kb, title[$1], ENVIRON["DM_SOCKET"]
        }'
}

# Require an explicit false from CoreSimulator. Missing/malformed results
# give no candidates. Re-run this query before deleting any single device.
_dm_dead_devices() {
    local devices="$HOME/Library/Developer/CoreSimulator/Devices"
    [[ -d $devices && -x /usr/bin/perl ]] && _dm_under_home "$devices" || return 0
    local json
    json=$(run_timeout 15 xcrun simctl list devices --json 2>/dev/null) || return 1
    /usr/bin/perl -MJSON::PP -0777 -ne '
        my $devices = decode_json($_)->{devices};
        for my $runtime (values %$devices) {
            for my $d (@$runtime) {
                next unless JSON::PP::is_bool($d->{isAvailable}) && !$d->{isAvailable};
                print "$d->{udid}\n" if $d->{udid} =~ /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/i;
            }
        }' <<< "$json" 2>/dev/null
}

# Pin Go to the measured default cache and ignore project and user overrides.
_dm_go_clean() {
    local flag variable
    case $1 in
        gobuild) flag=-cache; variable=GOCACHE ;;
        gomod)   flag=-modcache; variable=GOMODCACHE ;;
        *) return 1 ;;
    esac
    ( cd "$HOME" || exit 1
      run_timeout "$CMD_TIMEOUT" env GOFLAGS= GOENV=off GOWORK=off GOTOOLCHAIN=local \
          "$variable=$2" go clean "$flag" )
}

# Describe the exact operation, including which actions bypass Trash.
_dm_action_text() {
    case $1 in
        trash)         REPLY="Permanently empty ~/.Trash (this Mac only)" ;;
        sims)          REPLY="xcrun simctl delete ${2##*/}" ;;
        gobuild)       REPLY="go clean -cache" ;;
        gomod)         REPLY="go clean -modcache" ;;
        dockerbuild)   REPLY="docker builder prune -a -f" ;;
        dockerimages)  REPLY="docker image prune -a -f" ;;
        dockerstopped) REPLY="docker container prune -f (all stopped containers)" ;;
        *)             REPLY="Move to Trash" ;;
    esac
}

_dm_apply() {
    local key=$1 p=$2 stamp=$3 socket remaining
    case $key in
        dockerbuild|dockerstopped|dockerimages)
            socket=$(_dm_docker_socket) || return 1
            [[ -n $socket && $socket == "$p" ]] || return 1
            case $key in
                dockerbuild)   set -- builder prune -a -f ;;
                dockerimages)  set -- image prune -a -f ;;
                dockerstopped) set -- container prune -f ;;
            esac
            run_timeout "$CMD_TIMEOUT" docker --host "unix://$socket" "$@" >/dev/null
            return $? ;;
    esac

    _dm_under_home "$p" && _dm_allowed "$key" "$p" || return 1
    [[ -n $stamp && $stamp == "$(_dm_stamp "$p")" ]] || return 1
    case $key in
        trash)
            is_tcc_blocked "$p" && return 1
            _clean_trash_dir "$p" "Home Trash"
            remaining=$(ls -A "$p" 2>/dev/null) && [[ -z $remaining ]] ;;
        sims) run_timeout "$CMD_TIMEOUT" xcrun simctl delete "${p##*/}" ;;
        gobuild|gomod) _dm_go_clean "$key" "$p" ;;
        *)
            if [[ ${p##*/} == uv ]] && pgrep -x 'uv|uvx' &>/dev/null; then
                warn "uv is running. Skipping its cache."
                return 1
            fi
            _dm_trash "$p" && [[ ! -e $p && ! -L $p ]] ;;
    esac
}
