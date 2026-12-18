#!/usr/bin/env bash
# =============================================================================
# § classification  (path → colour category · cleanup status)
#
#   Both set REPLY instead of printing, so the per-node loop needs no subshells.
# =============================================================================
_dm_path_cat() {
    case $1 in
        */.ollama|*/.ollama/*|*/.lmstudio|*/.lmstudio/*|*/.cache/huggingface|*/.cache/huggingface/*|\
        */.cache/lm-studio*|*/.llama|*/.llama/*|*"/Application Support/LM Studio"*|*/.cache/whisper*)
            REPLY=ai ;;
        */Library/Android|*/Library/Android/*|*/.android|*/.android/*|\
        */Library/Developer|*/Library/Developer/*|*/Xcode*.app)
            REPLY=sdk ;;
        */.npm|*/.npm/*|*/.gradle|*/.gradle/*|*/.cache|*/.cache/*|*/.cargo|*/.cargo/*|*/.rustup|*/.rustup/*|\
        */.m2|*/.m2/*|*/.pnpm-store|*/.pnpm-store/*|*/Library/pnpm|*/Library/pnpm/*|*/.bun|*/.bun/*|\
        */.yarn|*/.yarn/*|*/go/pkg|*/go/pkg/*|*/.nvm|*/.nvm/*|*/.pyenv|*/.pyenv/*|*/.conda|*/.conda/*|\
        */miniconda3|*/anaconda3|*/miniforge3|*/Library/Caches|*/Library/Caches/*|*/.pub-cache|\
        */.gem|*/.gem/*|*/.composer|*/.composer/*|*/.ivy2|*/.sbt|*/.volta|*/.volta/*|*/.deno|\
        */.nuget|*/.konan|*/.cocoapods|*/node_modules|*/node_modules/*)
            REPLY=pkg ;;
        */Documents|*/Documents/*|*/Downloads|*/Downloads/*|*/Pictures|*/Pictures/*|*/Movies|*/Movies/*|\
        */Music|*/Music/*|*"/Mobile Documents"|*"/Mobile Documents/"*|*.photoslibrary)
            REPLY=docs ;;
        "$HOME"/[Pp]rojects|"$HOME"/[Pp]rojects/*|"$HOME"/Developer|"$HOME"/Developer/*|\
        "$HOME"/[Cc]ode|"$HOME"/[Cc]ode/*|"$HOME"/[Dd]ev|"$HOME"/[Dd]ev/*|"$HOME"/[Rr]epos|"$HOME"/[Rr]epos/*|\
        "$HOME"/src|"$HOME"/src/*|"$HOME"/[Ww]orkspace|"$HOME"/[Ww]orkspace/*|"$HOME"/Sites|"$HOME"/Sites/*)
            REPLY=code ;;
        *)  REPLY='' ;;
    esac
}

# Build the static colour lookup once from the same rules as discovery.
# Dynamic project colours indicate a possible match only. The recommendation
# worker checks Git and the final action repeats those checks.
_dm_tile_rules() {
    local key risk label
    while IFS='|' read -r key risk label; do
        [[ $risk == "$1" ]] || continue
        case $key in appcache|projects|sims|docker) continue ;; esac
        _dm_rec_paths "$key"
    done <<< "$(_dm_recs_table)"
}
_DM_SAFE=$'\n'"$(_dm_tile_rules safe)"$'\n'
_DM_REVIEW=$'\n'"$(_dm_tile_rules review)"$'\n'

_dm_status() {
    local p=$1 nl=$'\n'
    REPLY='-'
    if [[ $_DM_SAFE == *"$nl$p$nl"* ]]; then
        REPLY=safe
    elif [[ $_DM_REVIEW == *"$nl$p$nl"* ]]; then
        REPLY=review
    elif _dm_app_cache "$p"; then
        _dm_cache_risk "$p"
    else
        case $p in
            */.next|*/.turbo|*/node_modules)
                if [[ -f ${p%/*}/package.json ]]; then REPLY=review; fi ;;
            */target) if [[ -f ${p%/*}/Cargo.toml ]]; then REPLY=review; fi ;;
            */venv|*/.venv) if [[ -f $p/pyvenv.cfg ]]; then REPLY=review; fi ;;
        esac
    fi
}

# A folder is a code project if it is a git repo or has a build manifest.
_dm_is_code() {
    local p=$1 f
    [[ -e $p/.git ]] && return 0
    for f in package.json Cargo.toml go.mod pyproject.toml composer.json Package.swift \
             pom.xml build.gradle build.gradle.kts Gemfile; do
        [[ -f $p/$f ]] && return 0
    done
    return 1
}

# _dm_cat_idx CATEGORY → sets REPLY to the category's column in DM_CATS.
_dm_cat_idx() {
    case $1 in code) REPLY=0 ;; docs) REPLY=1 ;; ai) REPLY=2 ;; sdk) REPLY=3 ;; pkg) REPLY=4 ;; *) REPLY=5 ;; esac
}
DM_CATS=(code docs ai sdk pkg other)

# Picks the tiles to draw from a du listing: up to 14 top-level folders (the
# rest merged into "N more"), up to 8 children each, plus loose files.
# A third column marks live folders. A fourth marks large files, which
# get a label and no folder number. Smaller files share the remaining area.
# Output TSV: kind id parent kb path label live   (path "-" for merged tiles)
_dm_prepare() {
    sort -t $'\t' -k1,1nr "$2" | DM_ROOT="$1" awk -F'\t' -v maxtop=14 -v maxkid=8 '
        BEGIN { root = ENVIRON["DM_ROOT"] }
        function clean(s) { gsub(/[[:cntrl:]]/, "?", s); return s }
        function add(lst, kb, path, label, live) {
            n = ++CNT[lst]; AK[lst, n] = kb; AP[lst, n] = path; AL[lst, n] = label; AV[lst, n] = live + 0
        }
        function sortlst(lst,   i, j, t1, t2, t3, t4) {      # insertion sort, largest first
            for (i = 2; i <= CNT[lst]; i++)
                for (j = i; j > 1 && AK[lst, j] > AK[lst, j - 1]; j--) {
                    t1 = AK[lst, j]; AK[lst, j] = AK[lst, j - 1]; AK[lst, j - 1] = t1
                    t2 = AP[lst, j]; AP[lst, j] = AP[lst, j - 1]; AP[lst, j - 1] = t2
                    t3 = AL[lst, j]; AL[lst, j] = AL[lst, j - 1]; AL[lst, j - 1] = t3
                    t4 = AV[lst, j]; AV[lst, j] = AV[lst, j - 1]; AV[lst, j - 1] = t4
                }
        }
        {
            kb = $1 + 0; p = $2
            if (p == root) { rootkb = kb; next }
            if (index(p, root "/") != 1) next
            rel = substr(p, length(root) + 2)
            n = split(rel, seg, "/")
            if (n == 1)      { FILES[rel] = ($4 == "file"); T[++nt] = rel; TK[rel] = kb; TL[rel] = ($3 == "1"); sum += kb }
            else if (n == 2) { c = ++NC[seg[1]]; C[seg[1], c] = seg[2]; CK[seg[1], c] = kb }
        }
        END {
            hidden = 0; hiddenkb = 0
            for (i = 1; i <= nt; i++) {
                r = T[i]
                if (CNT["top"] < maxtop && TK[r] > 0 && TK[r] >= rootkb * 0.004) {
                    if (FILES[r]) add("top", TK[r], "-", "File: " clean(r))
                    else add("top", TK[r], root "/" r, clean(r), TL[r])
                } else { hidden++; hiddenkb += TK[r] }
            }
            files = rootkb - sum
            if (hiddenkb > 0 && hiddenkb >= rootkb * 0.004) add("top", hiddenkb, "-", hidden " more")
            if (files > 0 && files >= rootkb * 0.004)       add("top", files, "-", "files")
            sortlst("top")
            id = 0
            for (i = 1; i <= CNT["top"]; i++) {
                pid = ++id
                printf "1\t%d\t0\t%d\t%s\t%s\t%d\n", pid, AK["top", i], AP["top", i], AL["top", i], AV["top", i]
                if (AP["top", i] == "-") continue
                r = substr(AP["top", i], length(root) + 2); K = AK["top", i]
                lst = "k" pid; csum = 0; ch = 0
                for (j = 1; j <= NC[r]; j++) {
                    if (CNT[lst] < maxkid && CK[r, j] > 0 && CK[r, j] >= K * 0.02) {
                        add(lst, CK[r, j], root "/" r "/" C[r, j], clean(C[r, j])); csum += CK[r, j]
                    } else ch++
                }
                rest = K - csum
                if (CNT[lst] > 0 && rest > 0 && rest >= K * 0.03) add(lst, rest, "-", ch > 0 ? ch " more" : "files")
                sortlst(lst)
                for (j = 1; j <= CNT[lst]; j++)
                    printf "2\t%d\t%d\t%d\t%s\t%s\t0\n", ++id, pid, AK[lst, j], AP[lst, j], AL[lst, j]
            }
            printf "0\t0\t0\t%d\t-\t-\t0\n", rootkb
        }'
}

# _dm_build ROOT DU_LISTING → classifies every tile of a du listing of ROOT and
# writes the tile list a frame is drawn from (DM_RENDER, default
# $DM_DIR/render.tsv). Also sets DM_ROOT_KB and DM_TILE_PATHS.
# shellcheck disable=SC2034  # results read by actions/disk_map.sh
_dm_build() {   # ROOT DU_LISTING
    local root=$1 listing=$2
    local -a kind=() id=() par=() kb=() path=() label=() live=() cat=() st=()
    local k i p l pa b lv
    local -i n=0
    DM_ROOT_KB=0
    # (A here-string, not a process substitution: the renderer calls this for
    # every frame of a live scan - see lib/core.sh.)
    while IFS=$'\t' read -r k i pa b p l lv; do
        [[ -n $k ]] || continue
        if [[ $k == 0 ]]; then DM_ROOT_KB=$b; continue; fi
        kind[n]=$k; id[n]=$i; par[n]=$pa; kb[n]=$b; path[n]=$p; label[n]=$l; live[n]=${lv:-0}
        (( n++ ))
    done <<< "$(_dm_prepare "$root" "$listing")"

    # Pass 1 - children and top tiles: category from the path, or "code" for
    # repos; per-parent category totals feed the majority vote in pass 2.
    local -a tally=()
    local -i j ci
    for (( j=0; j<n; j++ )); do
        cat[j]=''; st[j]='-'
        [[ ${path[j]} == - ]] && continue
        _dm_path_cat "${path[j]}"; cat[j]=$REPLY
        if [[ -z ${cat[j]} || ${cat[j]} == docs ]] && _dm_is_code "${path[j]}"; then cat[j]=code; fi
        _dm_status "${path[j]}"; st[j]=$REPLY
        if [[ ${kind[j]} == 2 && -n ${cat[j]} ]]; then
            _dm_cat_idx "${cat[j]}"; ci=$(( par[j] * 8 + REPLY ))
            tally[ci]=$(( ${tally[ci]:-0} + kb[j] ))
        fi
    done

    # Pass 2 - top tiles without a category take their children's majority
    # (≥ 50% of the size), e.g. ~/Desktop full of repos becomes "code".
    local -a top_cat=()
    local -i best bestv c v
    for (( j=0; j<n; j++ )); do
        [[ ${kind[j]} == 1 ]] || continue
        if [[ -z ${cat[j]} ]]; then
            best=-1; bestv=0
            for (( c=0; c<6; c++ )); do
                v=${tally[id[j] * 8 + c]:-0}
                (( v > bestv )) && { bestv=$v; best=$c; }
            done
            if (( best >= 0 && bestv * 2 >= kb[j] )); then cat[j]=${DM_CATS[best]}
            elif [[ ${path[j]##*/} == Desktop ]];      then cat[j]=docs
            else                                            cat[j]=other
            fi
        fi
        top_cat[id[j]]=${cat[j]}
    done

    # Pass 3 - children inherit an unknown category from their parent; number
    # the first nine real folders so they can be opened with keys 1-9.
    DM_TILE_PATHS=()
    local -i num=0
    local shown
    local render=${DM_RENDER:-$DM_DIR/render.tsv}
    : > "$render"
    for (( j=0; j<n; j++ )); do
        [[ -z ${cat[j]} ]] && cat[j]=${top_cat[par[j]]:-other}
        shown='-'
        if [[ ${kind[j]} == 1 && ${path[j]} != - && -d ${path[j]} ]]; then
            if (( num < 9 )); then (( num++ )); shown=$num; DM_TILE_PATHS[num]=${path[j]}; fi
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${kind[j]}" "${id[j]}" "${par[j]}" "${kb[j]}" \
            "${cat[j]}" "${st[j]}" "${label[j]}" "$shown" "${live[j]}" >> "$render"
    done
}
