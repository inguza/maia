#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

file_usage() {
    cat <<'EOF'
USAGE

  maia file [options] <command>

Manage files in your workspace's filesets.

COMMANDS

  list|ls [--raw]
    List all files in each fileset for the active session's workspace.
    --raw  Print file paths without the workspace directory or indentation.

  content
    Show the content of the files.

  remember|add <path>[:filter] [...]
    Remember to include one or more files (relative to CWD) into the selected filesets.

  replace <path>[:filter] [...]
    Clear the selected filesets, then remember the specified files.

  clear
    Clear all entries from the selected filesets.

  forget|delete <pattern> [...]
    Forget entries matching the given filename or glob from the selected
    filesets.

  explore
    Print the session's explored list as an LLM tree.

  explore --auto
    Refresh the bounded exploration index after file-context updates.

  explore --missing-only
    Remove missing filesystem entries from the exploration index without scanning.

  event <effect> [...]
    Trigger file-context update hooks for effects: add, extend, enable, disable, remove.

  explore [--max-new N] [--max-depth N] [--max-budget N] <paths...>
    Explore the specified workspace-relative paths.
    Defaults: --max-new 20, --max-depth 1, --max-budget 1000.

  discover
    Discover resources from MCP providers.

  verify
    Check the file entries for duplicates and whether the files still exist or not.

  clean
    Remove entries that do not match a local file (resources are kept) and also
    remove duplicated entries.

  cache-clear|clear-cache
    Clear resource cache, to re-read from the resource provider.

OPTIONS

  --all
    Operate on every .fileset under the session's workspace directory.

  --no-hooks
    Do not run update hooks. Print each actual update effect to stdout instead.

  --filesets fs1[,fs2]
    Comma-separated override of which workspace filesets to use.

  -h, --help
    Show this help message and exit.

EXAMPLES

    maia file list
      List files in the active session's workspace filesets.

    maia file remember src/*.js README.md
      Add specified files to the session's workspace filesets.

    maia file remember src/send.sh:send_usage src/count.sh:count_usage
      Add specified files with function filter to workspace active filesets.

    maia file forget *.tmp
      Forget entries matching local files *.tmp from workspace active filesets.

    maia file forget "*.tmp"
      Forget entries matching *.tmp from session's workspace filesets.

    maia file forget "*:*_usage"
      Forget all function filters ending with _usage in all files.

NOTES

  Paths are relative to the workspace root. Files outside the workspace is allowed
  if relative paths are used.

  Use globs carefully to avoid unintended matches.
  If you use globs (*) to match in the list and not local files, ensure you
  quote it.

EOF
    exit 0
}

realpath_or_readlink() {
    realpath -q "$1" || readlink -f "$1"
}

# Helper function to remove entries from filesets that exactly match given patterns
forget_entries() {
    local ws_root="$1"
    shift
    local patterns=("$@")
    # Treat recursive-glob spelling as an ordinary wildcard for forget. Add
    # intentionally does not do this: paths passed to add are shell-expanded.
    local i
    for i in "${!patterns[@]}"; do
        while [[ "${patterns[i]}" == *'**'* ]]; do
            patterns[i]="${patterns[i]//\*\*/*}"
        done
    done
    # For file matching
    for i in "${!patterns[@]}"; do
	if line_is_comment "${patterns[i]}"; then
	    continue
	fi
        if line_is_disabled "${patterns[i]}"; then
            # The GUI sends the exact disabled source line. Preserve it as-is
            # when it exists so path normalization cannot redirect the request
            # to an active entry with the same underlying path.
            local source_file source_line exact_disabled_line=false
            for source_file in "${FILESET_FILES[@]}"; do
                while IFS= read -r source_line || [[ -n "$source_line" ]]; do
                    source_line="$(strip_cr "$source_line")"
                    if [[ "$source_line" == "${patterns[i]}" ]]; then
                        exact_disabled_line=true
                        break
                    fi
                done < "$source_file"
                [[ "$exact_disabled_line" == true ]] && break
            done
            [[ "$exact_disabled_line" == true ]] && continue
        fi
	if [[ -n "${patterns[i]}" && "${patterns[i]}" != *[\*\?\[]* ]]; then
            local relative_path
            local pattern_file="${patterns[i]}"
            local pattern_suffix=""
            local disabled_prefix=""
            if line_is_disabled "$pattern_file"; then
                disabled_prefix="! "
                pattern_file="$(line_entry_value "$pattern_file")"
            fi
            if [[ "$pattern_file" == *'|'* ]]; then
                pattern_suffix="|${pattern_file#*|}"
                pattern_file="${pattern_file%%|*}"
            fi
            if [[ "$pattern_file" == *:* ]]; then
                pattern_suffix=":${pattern_file#*:}${pattern_suffix}"
                pattern_file="${pattern_file%%:*}"
            fi
            if relative_path=$(realpath --relative-to="$ws_root" "$pattern_file" 2>/dev/null); then
                patterns[i]="${disabled_prefix}${relative_path}${pattern_suffix}"
            fi
	fi
    done
    # For warning handling
    declare -A matched_patterns=()
    for fs in "${FILESET_FILES[@]}"; do
	if [[ ! -w "$fs" ]]; then
	    continue
	fi
        local tmp=$(mktemp)
        while IFS= read -r line || [[ -n "$line" ]]; do
	    line="$(strip_cr "$line")"
            if line_is_comment "$line"; then
                local keep_comment=true
                for pat in "${patterns[@]}"; do
                    if [[ "$line" == "$pat" ]]; then
                        keep_comment=false
                        matched_patterns["$pat"]=true
                        break
                    fi
                done
                [[ "$keep_comment" == true ]] && printf '%s\n' "$line" >> "$tmp"
                continue
            fi
            local match_line="$(line_entry_value "$line")"
            local keep=true
            for pat in "${patterns[@]}"; do
                # A disabled source line targets disabled entries only; do not
                # strip its marker and accidentally remove the active entry.
                if line_is_disabled "$pat"; then
                    [[ "$line" == "$pat" ]] || continue
                    keep=false
                    matched_patterns["$pat"]=true
                    break
                fi
		# A pattern must have # in it to remove a resource
		[[ "$pat" != *'#'* && "$line" == *'#'* ]] && continue
		if [[ "$pat" == *'|'* || "$pat" == *:* ]]; then
		    [[ "$line" == $pat ]] || continue
		else
		    line_file="${match_line%%[|:]*}"
		    [[ "$line_file" == $pat ]] || continue
		fi
                keep=false
		matched_patterns["$pat"]=true
                break
            done
            $keep && echo "$line" >> "$tmp"
        done < "$fs"
        mv "$tmp" "$fs"
        info "  Updated $(basename "$fs")"
    done

    # For warning handling
    local -a unmatched=()
    local pat
    for pat in "${patterns[@]}"; do
        if [[ ! -v matched_patterns["$pat"] ]]; then
            unmatched+=("$pat")
        fi
    done

    if [[ ${#unmatched[@]} -gt 0 ]]; then
        # Join unmatched patterns with ' and '
        local msg="${unmatched[0]}"
        local i
        for ((i=1; i<${#unmatched[@]}; i++)); do
            msg+=" and ${unmatched[i]}"
        done
        warn "$msg were not removed because they were not in the list in the first place."
    fi
}

# A whole-file add supersedes disabled numeric line ranges for the same path
# and filter. This is fileset-file behavior, so keep it in the file command
# rather than the shared fileset text helper.
fileset_remove_disabled_numeric_ranges_for_whole_file() {
    local rel_path="$1" fs="$2"
    local filepart="${rel_path%%|*}" filter=""
    if [[ "$rel_path" == *'|'* ]]; then
        filter="${rel_path#*|}"
    fi
    # A colon means this is a selector, not a whole-file entry.
    if [[ "$filepart" == *:* ]]; then
        return 0
    fi

    local incoming_file="$filepart"
    local line value existing_filepart existing_filter existing_range
    local tmp removed=false
    tmp="$(mktemp)" || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(strip_cr "$line")"
        if line_is_disabled "$line"; then
            value="$(line_entry_value "$line")"
            existing_filepart="${value%%|*}"
            existing_filter=""
            if [[ "$value" == *'|'* ]]; then
                existing_filter="${value#*|}"
            fi
            if [[ "$existing_filepart" == "$incoming_file"* ]]; then
                existing_range="${existing_filepart#*:}"
                if [[ "$existing_filepart" == "$incoming_file":* && "$existing_filter" == "$filter" ]] && parse_file_line_range "$existing_range"; then
                    removed=true
                    continue
                fi
            fi
        fi
        printf '%s\n' "$line" >> "$tmp" || { rm -f -- "$tmp"; return 1; }
    done < "$fs"

    if [[ "$removed" == true ]]; then
        chmod --reference="$fs" "$tmp" || { rm -f -- "$tmp"; return 1; }
        mv -f -- "$tmp" "$fs" || { rm -f -- "$tmp"; return 1; }
    else
        rm -f -- "$tmp"
    fi
}

find_filesets() {
    local ws_dir="$1"
    find "$ws_dir" -maxdepth 1 -name '*.fileset' -exec basename {} \; | sed 's/\.fileset$//'
}

clear_selected_filesets() {
    local fs
    for fs in "${FILESET_FILES[@]}"; do
        if [[ ! -w "$fs" ]]; then
            info "Read only fileset $fs, skipping update."
            continue
        fi
        : > "$fs"
        info "Cleared $(basename "$fs")"
    done
}

# Capture entry counts so effects reflect actual fileset changes, not requested
# operations. The fileset path is part of the key because several filesets may
# contain the same entry.
fileset_capture_state() {
    local state_name="$1"
    local -n state="$state_name"
    local fs line key
    state=()
    for fs in "${FILESET_FILES[@]}"; do
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            key="${fs}"$'\n'"${line}"
            state["$key"]=$(( ${state["$key"]:-0} + 1 ))
        done < "$fs"
    done
}

fileset_effect_identity() {
    local value="$1"
    local filepart="${value%%|*}"
    if [[ "$filepart" == *:* ]]; then
        local selector="${filepart#*:}"
        if parse_file_line_range "$selector"; then
            filepart="${filepart%%:*}"
        fi
    fi
    printf '%s' "$filepart"
}

# Add an exact entry in the requested enabled/disabled state, converting an
# opposite-state counterpart in place and removing duplicate counterparts.
# Return 0 when the entry was already present (possibly changed); return 1
# when normal file-entry addition should proceed.
fileset_set_entry_state() {
    local entry="$1" fs="$2" disabled=false value line tmp
    if line_is_disabled "$entry"; then
        disabled=true
        value="$(line_entry_value "$entry")"
    else
        value="$entry"
    fi
    value="$(normalize_file_line_spec "$value")"
    local desired="$value"
    if [[ "$disabled" == true ]]; then
        desired="! $value"
    fi

    tmp="$(mktemp)" || return 2
    local matched=false kept=false changed=false
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(strip_cr "$line")"
        if [[ "$(line_entry_value "$line")" == "$value" ]]; then
            matched=true
            if [[ "$kept" == false ]]; then
                printf '%s\n' "$desired" >> "$tmp" || { rm -f -- "$tmp"; return 2; }
                kept=true
                if [[ "$line" != "$desired" ]]; then
                    changed=true
                fi
            else
                changed=true
            fi
        else
            printf '%s\n' "$line" >> "$tmp" || { rm -f -- "$tmp"; return 2; }
        fi
    done < "$fs"

    if [[ "$matched" == false ]]; then
        rm -f -- "$tmp"
        return 1
    fi
    if [[ "$changed" == true ]]; then
        chmod --reference="$fs" "$tmp" || { rm -f -- "$tmp"; return 2; }
        mv -f -- "$tmp" "$fs" || { rm -f -- "$tmp"; return 2; }
    else
        rm -f -- "$tmp"
    fi
    return 0
}

fileset_collect_effects() {
    local before_name="$1"
    local replace_mode="${2:-false}"
    local -n before="$before_name"
    local -A after=() added=() removed=() old_identities=()
    local key fs line old_count new_count delta add_key add_fs add_line value identity
    fileset_capture_state after

    for key in "${!before[@]}"; do
        fs="${key%%$'\n'*}"
        line="${key#*$'\n'}"
        line="$(strip_cr "$line")"
        if [[ -z "$line" ]] || line_is_comment "$line"; then
            continue
        fi
        old_count="${before[$key]}"
        new_count="${after[$key]:-0}"
        if (( old_count > new_count )); then
            removed["$key"]=$((old_count - new_count))
        fi
        if ! line_is_disabled "$line"; then
            value="$(line_entry_value "$line")"
            identity="$(fileset_effect_identity "$value")"
            old_identities["${fs}"$'\n'"${identity}"]=1
        fi
    done
    for key in "${!after[@]}"; do
        fs="${key%%$'\n'*}"
        line="${key#*$'\n'}"
        line="$(strip_cr "$line")"
        if [[ -z "$line" ]] || line_is_comment "$line"; then
            continue
        fi
        old_count="${before[$key]:-0}"
        new_count="${after[$key]}"
        if (( new_count > old_count )); then
            added["$key"]=$((new_count - old_count))
        fi
    done

    local effect_add=false effect_extend=false effect_enable=false effect_disable=false effect_remove=false
    # A disabled/enabled counterpart changed in the same update is an
    # enable/disable, rather than a remove followed by an add.
    for key in "${!removed[@]}"; do
        fs="${key%%$'\n'*}"
        line="${key#*$'\n'}"
        value="$(line_entry_value "$line")"
        for add_key in "${!added[@]}"; do
            add_fs="${add_key%%$'\n'*}"
            [[ "$add_fs" == "$fs" ]] || continue
            add_line="${add_key#*$'\n'}"
            [[ "$(line_entry_value "$add_line")" == "$value" ]] || continue
            if line_is_disabled "$line" && ! line_is_disabled "$add_line"; then
                effect_enable=true
            elif ! line_is_disabled "$line" && line_is_disabled "$add_line"; then
                effect_disable=true
            else
                continue
            fi
            if (( ${removed[$key]} > 1 )); then
                removed["$key"]=$(( ${removed[$key]} - 1 ))
            else
                unset 'removed[$key]'
            fi
            if (( ${added[$add_key]} > 1 )); then
                added["$add_key"]=$(( ${added[$add_key]} - 1 ))
            else
                unset 'added[$add_key]'
            fi
            break
        done
    done

    # New enabled entries for an already represented file extend its context.
    # Whole-file additions that replace ranges are extensions too. A replace
    # command deliberately reports its underlying remove/add effects instead.
    for key in "${!added[@]}"; do
        fs="${key%%$'\n'*}"
        line="${key#*$'\n'}"
        if line_is_disabled "$line"; then
            effect_disable=true
            continue
        fi
        if [[ "$replace_mode" == true ]]; then
            effect_add=true
            continue
        fi
        value="$(line_entry_value "$line")"
        identity="$(fileset_effect_identity "$value")"
        if [[ -v old_identities["${fs}"$'\n'"${identity}"] ]]; then
            effect_extend=true
        else
            effect_add=true
        fi
    done
    for key in "${!removed[@]}"; do
        fs="${key%%$'\n'*}"
        line="${key#*$'\n'}"
        if [[ "$replace_mode" == true ]]; then
            effect_remove=true
            continue
        fi
        value="$(line_entry_value "$line")"
        local counterpart_found=false after_key after_fs after_line
        for after_key in "${!after[@]}"; do
            after_fs="${after_key%%$'\n'*}"
            [[ "$after_fs" == "$fs" ]] || continue
            after_line="${after_key#*$'\n'}"
            [[ "$(line_entry_value "$after_line")" == "$value" ]] || continue
            if line_is_disabled "$line" && ! line_is_disabled "$after_line"; then
                effect_enable=true
                counterpart_found=true
                break
            elif ! line_is_disabled "$line" && line_is_disabled "$after_line"; then
                effect_disable=true
                counterpart_found=true
                break
            fi
        done
        if [[ "$counterpart_found" == true ]]; then
            continue
        fi
        # An old range/filter absorbed by a newly added selection is an
        # extension, not a separate removal.
        value="$(line_entry_value "$line")"
        identity="$(fileset_effect_identity "$value")"
        local absorbed=false
        for add_key in "${!added[@]}"; do
            add_fs="${add_key%%$'\n'*}"
            [[ "$add_fs" == "$fs" ]] || continue
            add_line="${add_key#*$'\n'}"
            line_is_disabled "$add_line" && continue
            if [[ "$(fileset_effect_identity "$(line_entry_value "$add_line")")" == "$identity" ]]; then
                absorbed=true
                break
            fi
        done
        if [[ "$absorbed" == false ]]; then
            effect_remove=true
        fi
    done

    FILE_EFFECTS=()
    [[ "$effect_add" == true ]] && FILE_EFFECTS+=(add)
    [[ "$effect_extend" == true ]] && FILE_EFFECTS+=(extend)
    [[ "$effect_enable" == true ]] && FILE_EFFECTS+=(enable)
    [[ "$effect_disable" == true ]] && FILE_EFFECTS+=(disable)
    [[ "$effect_remove" == true ]] && FILE_EFFECTS+=(remove)
}

fileset_finish_update() {
    local before_name="$1"
    local replace_mode="${2:-false}"
    fileset_collect_effects "$before_name" "$replace_mode"
    if [[ "${no_hooks:-false}" == true ]]; then
        if ((${#FILE_EFFECTS[@]} > 0)); then
            printf '%s\n' "${FILE_EFFECTS[@]}"
        fi
    elif ((${#FILE_EFFECTS[@]} > 0)); then
        trigger_event "post-file-context-update" "${FILE_EFFECTS[@]}"
    fi
}

handle_file_command() {
    # help flags
    [[ "$1" =~ ^-h|--help$ ]] && file_usage
    [[ "$2" =~ ^-h|--help$ ]] && file_usage

    # Load merged config
    local scope="session"
    load_settings "$scope"
    . "$MAIA_CORE_LIB_DIR/file-approval.sh"

    # Determine active session and ensure it exists
    local session_name=$(resolve_session_name)
    ensure_session_exists "$session_name"

    # Resolve session workspace and validate it exists
    local session_ws=$(resolve_session_workspace "$session_name")
    validate_workspace_exists "$session_ws"

    # Resolve session expanded filesets and parse into array
    # Note: We can't use mapfile_from_command here because it split by newline
    local -a session_fs
    local expanded_filesets="$(get_session_expanded_filesets "$session_name")"
    read -ra session_fs <<< "$expanded_filesets"
    local -a session_extra_send_fs
    local expanded_extra_send_filesets="$(get_session_expanded_extra_send_filesets "$session_name")"
    read -ra session_extra_send_fs <<< "$expanded_extra_send_filesets"

    # Parse global flags: --all and --filesets
    local all_flag=false
    local no_hooks=false
    local override_fs_csv=""
    local raw=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --all)
                all_flag=true
                shift
                ;;
            --no-hooks)
                no_hooks=true
                shift
                ;;
            --filesets)
                shift
                [[ -n "$1" ]] || die "Error: --filesets requires a comma-separated list"
                override_fs_csv="$1"
                shift
                ;;
            -h|--help)
                file_usage
                ;;
            *)
                break
                ;;
        esac
    done

    local cmd="$1"
    if [[ "$cmd" == "event" ]]; then
        shift
        [[ $# -gt 0 ]] || die "The file event command requires one or more effects."
        local effect
        for effect in "$@"; do
            case "$effect" in
                add|extend|enable|disable|remove) ;;
                *) die "Unknown file update effect '$effect'." ;;
            esac
        done
        trigger_event "post-file-context-update" "$@"
        return 0
    fi

    # Determine which filesets to operate on
    local -a active_fs=()
    if [[ -n "$override_fs_csv" ]]; then
        IFS=',' read -r -a active_fs <<< "$override_fs_csv"
    elif [[ "$all_flag" == true ]]; then
        # Use all filesets physically present in workspace dir
        local ws_dir=$(resolve_workspace_path "$session_ws")
        mapfile_from_command active_fs find_filesets "$ws_dir"
    else
        active_fs=("${session_fs[@]}")
    fi

    # Validate chosen filesets exist on disk
    local ws_dir=$(resolve_workspace_path "$session_ws")
    for fs in "${active_fs[@]}"; do
	ensure_file_exists "$ws_dir/${fs}.fileset"
    done

    # Build array of fileset files for operations
    local -a FILESET_FILES=()
    for fs in "${active_fs[@]}"; do
        FILESET_FILES+=( "$ws_dir/${fs}.fileset" )
    done
    [[ ${#FILESET_FILES[@]} -gt 0 || "$cmd" == "explore" ]] || die "No filesets found to operate on."

    case "$cmd" in
        list|ls)
            shift
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    --raw)
                        raw=true
                        shift
                        ;;
                    *)
                        break
                        ;;
                esac
            done
            local workspace_root=$(resolve_workspace_root "$session_ws")
            if [[ ! -d "$workspace_root" ]]; then
                die "Workspace root '$workspace_root' does not exist."
            fi
            # Gather unique files in fileset order. Associative-array iteration
            # does not preserve the order in which entries were read.
            local -a files=()
            declare -A seen=()
            for fs in "${FILESET_FILES[@]}"; do
                while IFS= read -r line || [[ -n "$line" ]]; do
		    line="$(strip_cr "$line")"
                    [[ -z "$line" ]] && continue
                    if [[ ! -v seen["$line"] ]]; then
                        seen["$line"]=1
                        files+=("$line")
                    fi
                done < "$fs"
            done
	    if [[ "$raw" == false ]] ; then
		echo "$workspace_root:"
		if ((${#files[@]})); then
                    printf '   %s\n' "${files[@]}"
		fi
	    else
		if ((${#files[@]})); then
                    printf '%s\n' "${files[@]}"
		fi
	    fi
            ;;
        explore)
            shift
            local auto=false missing_only=false max_new=20 max_depth=1 max_budget=1000
            local -a explore_paths=()
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    --auto)
                        auto=true
                        shift
                        ;;
                    --missing-only)
                        missing_only=true
                        shift
                        ;;
                    --max-new)
                        [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || die "--max-new requires a non-negative integer."
                        max_new="$2"
                        shift 2
                        ;;
                    --max-depth)
                        [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || die "--max-depth requires a non-negative integer."
                        max_depth="$2"
                        shift 2
                        ;;
                    --max-budget)
                        [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || die "--max-budget requires a non-negative integer."
                        max_budget="$2"
                        shift 2
                        ;;
                    -h|--help)
                        file_usage
                        ;;
                    --*)
                        die "Unknown explore option '$1'."
                        ;;
                    *)
                        explore_paths+=("$1")
                        shift
                        ;;
                esac
            done

            local session_dir="$(resolve_session_path "$session_name")"
            local index_file="$session_dir/exploreset.txt"
            local view_file="$session_dir/exploreset.gen"
            local explore_lock="$index_file.lock"
            . "$MAIA_CORE_LIB_DIR/explore-common.sh"
            if [[ -z "$session_ws" ]]; then
                if [[ "$auto" == true || "$missing_only" == true ]]; then
                    return 0
                elif ((${#explore_paths[@]} == 0)); then
		    if [[ -f "$view_file" ]] ; then
			read_file "$view_file"
		    fi
                    return 0
                else
                    die "A workspace is required to explore paths."
                fi
            fi
            validate_workspace_exists "$session_ws"
            local workspace_root="$(resolve_workspace_root "$session_ws")"
            local fs line path file_part
            local -a seeds=()
            local -A seen_seeds=()
            explore_clear_visit_cache

            if [[ "$missing_only" == true ]]; then
                [[ "$auto" == false && ${#explore_paths[@]} -eq 0 ]] || die "--missing-only does not accept --auto or explicit paths."
                acquire_lock "$explore_lock" "Waiting for exploration index lock..."
                if ! explore_path "$index_file" "$workspace_root" 0 0 0; then
                    release_lock "$explore_lock"
                    die "Unable to prune missing exploration index entries."
                fi
                if ! explore_generate_view "$index_file" "$view_file"; then
                    release_lock "$explore_lock"
                    die "Unable to generate the exploration view."
                fi
                release_lock "$explore_lock"
                return 0
            fi

            if [[ "$auto" == true ]]; then
                [[ ${#explore_paths[@]} -eq 0 ]] || die "--auto does not accept explicit paths."
                # Explore fileset paths first, then the workspace root. Both
                # scans share the session index and its cumulative budget.
                for fs in "${active_fs[@]}"; do
                    ensure_file_exists "$ws_dir/$fs.fileset"
                    while IFS= read -r line || [[ -n "$line" ]]; do
                        line="$(strip_cr "$line")"
                        [[ -n "$line" && "$line" != *'#'* ]] || continue
                        line_is_comment "$line" && continue
                        line_is_disabled "$line" && continue
                        file_part="${line%%|*}"
                        path="${file_part%%:*}"
                        [[ -n "$path" && ! -v seen_seeds["$path"] ]] || continue
                        seen_seeds["$path"]=1
                        seeds+=("$path")
                    done < "$ws_dir/$fs.fileset"
                done
                acquire_lock "$explore_lock" "Waiting for exploration index lock..."
                if ! explore_path "$index_file" "$workspace_root" 20 1 50 "${seeds[@]}"; then
                    release_lock "$explore_lock"
                    die "Unable to update the exploration index."
                fi
                if ! explore_path "$index_file" "$workspace_root" 200 1 50 "/"; then
                    release_lock "$explore_lock"
                    die "Unable to update the exploration index."
                fi
                if ! explore_generate_view "$index_file" "$view_file"; then
                    release_lock "$explore_lock"
                    die "Unable to generate the exploration view."
                fi
                release_lock "$explore_lock"
                return 0
            fi

            # Explicit paths update the shared session index. With no paths,
            # only print the existing LLM-facing exploration tree.
            if ((${#explore_paths[@]})); then
                acquire_lock "$explore_lock" "Waiting for exploration index lock..."
                if ! explore_path "$index_file" "$workspace_root" "$max_new" "$max_depth" "$max_budget" "${explore_paths[@]}"; then
                    release_lock "$explore_lock"
                    die "Unable to update the exploration index."
                fi
                if ! explore_generate_view "$index_file" "$view_file"; then
                    release_lock "$explore_lock"
                    die "Unable to generate the exploration view."
                fi
                release_lock "$explore_lock"
	    else
                # Regenerate from the policy-filtered index instead of trusting
                # a cached view that may predate current deny rules.
                acquire_lock "$explore_lock" "Waiting for exploration index lock..."
                if ! explore_generate_view "$index_file" "$view_file"; then
                    release_lock "$explore_lock"
                    die "Unable to generate the exploration view."
                fi
                release_lock "$explore_lock"
                if [[ -f "$view_file" ]]; then
                    read_file "$view_file"
                fi
            fi
            ;;

        verify|clean)
            shift
            local workspace_root=$(resolve_workspace_root "$session_ws")
            if [[ ! -d "$workspace_root" ]]; then
                die "Workspace root '$workspace_root' does not exist."
            fi
            # Gather all unique files from filesets
            declare -A fileset_before=()
            if [[ "$cmd" == "clean" ]]; then
                fileset_capture_state fileset_before
            fi
	    local extra=""
	    if [[ "$cmd" == "clean" ]] ; then
		extra=", removing"
	    fi
            for fs in "${FILESET_FILES[@]}"; do
		declare -A seen=()
		declare tokeep=()
                while IFS= read -r line || [[ -n "$line" ]]; do
		    line="$(strip_cr "$line")"
                    [[ -z "$line" ]] && continue
                    if line_is_comment "$line" || line_is_disabled "$line"; then
                        tokeep+=("$line")
                        continue
                    fi
		    # Resources are currently always kept.
		    if [[ "$line" == *"#"* ]]; then
			tokeep+=("$line")
			continue
		    fi
		    # Duplicate
		    if [[ -v seen["$line"] ]]; then
			notice "Duplicate file entry$extra: $line"
			continue
		    fi
		    local file_part filter_part actual_file
                    if [[ "$line" == *'|'* ]]; then
                        file_part="${line%%|*}"
                    else
                        file_part="$line"
                    fi
                    # Further split file_part on first colon ':' to get actual filename
                    actual_file="${file_part%%:*}"
		    # File no longer exists
		    if [[ ! -f "$workspace_root/$actual_file" ]]; then
			notice "File does not exist$extra: $line"
			continue
		    fi
		    tokeep+=("$line")
                done < "$fs"
		if [[ "$cmd" == "clean" ]] ; then
		    : > "$fs"
		    for line in "${tokeep[@]}" ; do
			printf '%s\n' "$line" >> "$fs"
		    done
		fi
            done
            if [[ "$cmd" == "clean" ]]; then
                fileset_finish_update fileset_before
            fi
	    ;;

	content)
	    shift
	    fileset_content_extract "content" "$session_ws" "${active_fs[@]}" | jq -r -f "$MAIA_CORE_LIB_DIR/files-json-to-markdown-all.jq"
	    ;;

        clear)
            shift
            [[ $# -eq 0 ]] || die "The file clear command does not accept paths."
            declare -A fileset_before=()
            fileset_capture_state fileset_before
            clear_selected_filesets
            fileset_finish_update fileset_before
            ;;

        add|remember|replace)
            local replace_files=false
            [[ "$cmd" == "replace" ]] && replace_files=true
            shift
            local workspace_root=$(resolve_workspace_root "$session_ws")
	    local -a servers
	    local serverscfg="$(get_setting mcp_servers)"
	    IFS="," read -ra servers <<< "$serverscfg"
	    declare -A services
	    for server in "${servers[@]}" ; do
		local name="${server%%=*}"
		local endpoint="${server#*=}"
		services["$name"]="$endpoint"
	    done
            local -a expanded_entries=() checked_paths=()
            declare -A fileset_before=()
            fileset_capture_state fileset_before
            local input_path input_file_part input_actual_file input_remainder input_filter_part input_abs input_name input_endpoint expanded_path
            for input_path in "$@"; do
                if line_is_disabled "$input_path"; then
                    expanded_entries+=("$input_path")
                    continue
                fi
                if [[ "$input_path" == *'|'* ]]; then
                    input_file_part="${input_path%%|*}"
                    input_filter_part="${input_path#*|}"
                else
                    input_file_part="$input_path"
                    input_filter_part=""
                fi
                input_actual_file="${input_file_part%%:*}"
                input_name="${input_file_part%%#*}"
                input_endpoint="${services[$input_name]}"
                if [[ "$input_file_part" == *'#'* && -n "$input_endpoint" ]]; then
                    expanded_entries+=("$input_path")
                    continue
                fi
                if [[ "$input_actual_file" == /* ]]; then
                    input_abs="$input_actual_file"
                else
                    input_abs="$PWD/$input_actual_file"
                fi
                checked_paths=()
                if ! approval_file_expand_and_check_paths checked_paths "$workspace_root" strict "$input_abs"; then
                    die "One or more requested file paths are not permitted."
                fi
                input_remainder="${input_file_part#"$input_actual_file"}"
                if [[ -n "$input_filter_part" ]]; then
                    input_remainder+="|$input_filter_part"
                fi
                for expanded_path in "${checked_paths[@]}"; do
                    expanded_entries+=("$expanded_path$input_remainder")
                done
            done
            if [[ "$replace_files" == true ]]; then
                clear_selected_filesets
            fi
            for path in "${expanded_entries[@]}"; do
                local disabled_entry=false
                if line_is_disabled "$path"; then
                    disabled_entry=true
                    path="$(line_entry_value "$path")"
                fi
                local file_part filter_part
                if [[ "$path" == *'|'* ]]; then
                    file_part="${path%%|*}"
                    filter_part="${path#*|}"
                else
                    file_part="$path"
                    filter_part=""
                fi

		# Further split file_part on first colon ':' to get actual filename for existence check
                local actual_file="${file_part%%:*}"
                # Resolve absolute path of actual_file for existence check.
                # MCP resources are not local files and must be kept in their
                # original service#resource form.
                local abs
                local is_mcp=false
                if [[ "$actual_file" == /* ]]; then
                    abs=$(realpath_or_readlink "$actual_file")
                else
                    abs=$(realpath_or_readlink "$PWD/$actual_file")
                fi

                if [[ ! -f "$abs" ]]; then
		    local name="${file_part%%#*}"
		    local endpoint="${services[$name]}"
		    if [[ "$file_part" == *'#'* && -n "$endpoint" ]] ; then
                        is_mcp=true
		    else
                        local display_file
                        display_file="$(realpath -m --relative-to "$workspace_root" "$abs")"
                        display_file+="${file_part#"$actual_file"}"
		        warn "File '$display_file' not found, skipping"
			continue
		    fi
                fi

		# Local files are stored relative to the workspace root. MCP resources
		# are already valid fileset entries and must not be resolved locally.
                local rel_path
                if [[ "$is_mcp" == true ]]; then
                    rel_path="$file_part"
                else
                    rel_path=$(realpath --relative-to "$workspace_root" "$abs")

		    # Rebuild relative path with colon selectors and pipe filters
		    # (everything after actual_file).
                    local remainder="${file_part#$actual_file}"
                    if [[ -n "$remainder" ]]; then
                        rel_path+="$remainder"
                    fi
                fi
                if [[ -n "$filter_part" ]]; then
                    rel_path+="|$filter_part"
                fi

                if [[ "$rel_path" == /* ]]; then
                    warn "Outside workspace root, skipping"
                    continue
                fi
                if [[ "$disabled_entry" == true ]]; then
                    rel_path="! $rel_path"
                fi

                for fs in "${FILESET_FILES[@]}"; do
		    if [[ ! -w "$fs" ]]; then
			info "Read only fileset $fs, skipping update."
			continue
		    fi
                    if [[ "$disabled_entry" == false ]]; then
                        fileset_remove_disabled_numeric_ranges_for_whole_file "$rel_path" "$fs" || die "Unable to update fileset '$fs'."
                    fi
                    if fileset_set_entry_state "$rel_path" "$fs"; then
                        continue
                    else
                        local toggle_status=$?
                        [[ "$toggle_status" -eq 1 ]] || die "Unable to update fileset '$fs'."
                    fi
		    add_file_to_fileset_file "$rel_path" "$fs"
                done
            done
            fileset_finish_update fileset_before "$replace_files"
            ;;

        delete|forget|remove|rm)
            shift
            local workspace_root=$(resolve_workspace_root "$session_ws")
            declare -A fileset_before=()
            fileset_capture_state fileset_before
            forget_entries "$workspace_root" "$@"
            fileset_finish_update fileset_before
            ;;

	cache-clear|clear-cache)
	    local sessionpath="$(resolve_session_path)"
	    if [[ -d "$sessionpath" ]] ; then
		rm -Rf "$sessionpath/cache"
	    fi
	    ;;

	discover)
	    init_tool_search_dirs
	    local -a servers
	    local serverscfg="$(get_setting mcp_servers)"
	    IFS="," read -ra servers <<< "$serverscfg"
	    for server in "${servers[@]}" ; do
		local name="${server%%=*}"
		local endpoint="${server#*=}"
		echo "[$name]"
		printf '%s\n' \
		       '{"jsonrpc":"2.0","id":2,"method":"resources/list","params":{}}' \
		    | mcp_request "discover" "$name" "$endpoint" |
		    jq -r --arg prefix "$name#" '
  .result.resources as $r |
  ($r | map(.name | length) | max) as $width |
  "  Name" + (" " * ($width - 4)) + "  Resource\n" +
  "  " + ("-" * $width) + "  " + ("-" * 40) + "\n" +
  ($r | map(
    "  \(.name | . + (" " * ($width - length)))  \($prefix)\(.uri)\n" +
    "  \((" " * $width))  \(.description // "")\(if .mimeType then " [\(.mimeType)]" else "" end)\n\n"
  ) | join(""))
'
	    done
	    ;;

        "")
            # Default to list
            handle_file_command list
            ;;
        *)
            die "Unknown file command: $cmd"
            ;;
    esac
}
# Parse a numeric file line-range selector (N, N-M, N-, or -M).
# A start of 0 means the first line; an end of 0 means end of file.
# Sets FILE_RANGE_START and FILE_RANGE_END; an empty end means unbounded.
parse_file_line_range() {
    local raw="$1"
    local start end
    if [[ "$raw" =~ ^-([0-9]+)$ ]]; then
        start=1
        end=$((10#${BASH_REMATCH[1]}))
        FILE_RANGE_START=$start
        if (( end == 0 )); then
            FILE_RANGE_END=""
        else
            FILE_RANGE_END=$end
        fi
        return 0
    elif [[ "$raw" =~ ^([0-9]+)$ ]]; then
        start=$((10#${BASH_REMATCH[1]}))
        (( start == 0 )) && start=1
        FILE_RANGE_START=$start
        FILE_RANGE_END=$start
        return 0
    elif [[ "$raw" =~ ^([0-9]+)-([0-9]*)$ ]]; then
        start=$((10#${BASH_REMATCH[1]}))
        (( start == 0 )) && start=1
        FILE_RANGE_START=$start
        if [[ -n "${BASH_REMATCH[2]}" ]]; then
            end=$((10#${BASH_REMATCH[2]}))
            if (( end == 0 )); then
                FILE_RANGE_END=""
            else
                FILE_RANGE_END=$end
            fi
        else
            FILE_RANGE_END=""
        fi
        [[ -z "$FILE_RANGE_END" || $FILE_RANGE_END -ge $FILE_RANGE_START ]] || return 1
        return 0
    fi
    return 1
}

# Canonicalize line selectors when remembering files: ranges covering the
# whole file have no selector; a start of 0 becomes 1 and an end of 0 is open.
normalize_file_line_spec() {
    local spec="$1"
    local filepart="${spec%%|*}"
    local filter=""
    [[ "$spec" == *'|'* ]] && filter="|${spec#*|}"
    [[ "$filepart" == *:* ]] || { printf '%s' "$spec"; return; }

    local filepath="${filepart%%:*}"
    local selector="${filepart#*:}"
    if parse_file_line_range "$selector"; then
        local normalized
        if [[ "$selector" == *-* ]]; then
            normalized="$FILE_RANGE_START-"
            [[ -n "$FILE_RANGE_END" ]] && normalized+="$FILE_RANGE_END"
            if [[ "$normalized" == "1-" ]]; then
                printf '%s%s' "$filepath" "$filter"
            else
                printf '%s:%s%s' "$filepath" "$normalized" "$filter"
            fi
        else
            printf '%s:%s%s' "$filepath" "$FILE_RANGE_START" "$filter"
        fi
    else
        printf '%s' "$spec"
    fi
}

add_file_to_fileset_file() {
    local rel_path="$1"
    local fs="$2"
    local fs_basename=$(basename "$fs" .fileset)
    rel_path="$(normalize_file_line_spec "$rel_path")"
    if [[ -z "$rel_path" ]]; then
	warn "Will not add an empty filename to fileset '$fs_basename'."
	return
    fi
    ensure_file_exists "$fs"

    # Compare only local file paths and line selectors for the same file and
    # filter. Other selectors (such as function names) retain exact-match
    # behavior, and entries with different |filters are deliberately separate.
    local incoming_filepart="${rel_path%%|*}"
    local incoming_filter=""
    [[ "$rel_path" == *'|'* ]] && incoming_filter="${rel_path#*|}"
    local incoming_file="${incoming_filepart%%:*}"
    local incoming_range=""
    local incoming_full=false
    [[ "$incoming_filepart" == *:* ]] && incoming_range="${incoming_filepart#*:}"
    local incoming_start="" incoming_end=""
    local comparable=false
    if [[ -z "$incoming_range" && "$incoming_filepart" != *:* ]]; then
        incoming_full=true
    elif [[ -n "$incoming_range" ]] && parse_file_line_range "$incoming_range"; then
        incoming_start=$FILE_RANGE_START
        incoming_end=$FILE_RANGE_END
        comparable=true
    fi

    # A bounded range starting at line 1 that reaches the physical end of the
    # file is the same selection as an unqualified path. Paths in filesets are
    # relative to the workspace root, not necessarily the caller's CWD.
    local workspace_root="$(resolve_workspace_root)" file_line_count=""
    if [[ "$comparable" == true && "$incoming_start" == 1 && -n "$incoming_end" && -n "$workspace_root" && -f "$workspace_root/$incoming_file" ]]; then
        file_line_count="$(awk 'END { print NR + 0 }' "$workspace_root/$incoming_file")"
        if (( incoming_end >= file_line_count )); then
            incoming_full=true
            comparable=false
            rel_path="${incoming_file}${incoming_filter:+|$incoming_filter}"
        fi
    fi

    local line existing_filepart existing_filter existing_file existing_range
    local existing_start existing_end

    # A bare path denotes the whole file. Keep one such entry and remove
    # redundant numeric line ranges for the same path and filter. Do not touch
    # non-numeric selectors or entries with a different filter.
    if [[ "$incoming_full" == true ]]; then
        local has_full=false removed_ranges=0 kept_full=false tmp
        tmp="$(mktemp)"
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            if line_is_comment "$line"; then
                printf '%s\n' "$line" >> "$tmp"
                continue
            fi
            # Keep disabled entries for the file-specific add logic to handle.
            # This shared helper only compacts enabled file selections.
            local existing_value="$line"
            existing_filepart="${existing_value%%|*}"
            existing_filter=""
            [[ "$existing_value" == *'|'* ]] && existing_filter="${existing_value#*|}"
            existing_file="${existing_filepart%%:*}"
            if [[ "$existing_file" == "$incoming_file" && "$existing_filter" == "$incoming_filter" ]]; then
                if [[ "$existing_filepart" == "$incoming_file" ]]; then
                    has_full=true
                    if [[ "$kept_full" == false ]]; then
                        printf '%s\n' "$rel_path" >> "$tmp"
                        kept_full=true
                    fi
                    continue
                elif [[ "$existing_filepart" == *:* ]]; then
                    existing_range="${existing_filepart#*:}"
                    if parse_file_line_range "$existing_range"; then
                        ((removed_ranges += 1))
                        continue
                    fi
                fi
            fi
            printf '%s\n' "$line" >> "$tmp"
        done < "$fs"
        if [[ "$kept_full" == false ]]; then
            printf '%s\n' "$rel_path" >> "$tmp"
        fi
        if [[ "$has_full" == true || $removed_ranges -gt 0 ]]; then
            mv "$tmp" "$fs"
            if [[ "$has_full" == true ]]; then
                notice "'$rel_path' already covers the selection in fileset '$fs_basename'"
            else
                info "Added whole-file entry '$rel_path' and removed redundant ranges from fileset '$fs_basename'"
            fi
        else
            mv "$tmp" "$fs"
            info "'$rel_path' appended to fileset '$fs_basename'"
        fi
        return
    fi

    # For a numeric range, an existing whole-file entry subsumes it. Also
    # compact any stale numeric ranges beside that whole-file entry.
    if [[ "$comparable" == true ]]; then
        local has_full=false
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            existing_filepart="${line%%|*}"
            existing_filter=""
            [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
            if [[ "${existing_filepart%%:*}" == "$incoming_file" && "$existing_filter" == "$incoming_filter" && "$existing_filepart" == "$incoming_file" ]]; then
                has_full=true
                break
            fi
        done < "$fs"
        if [[ "$has_full" == true ]]; then
            local removed_ranges=0 kept_full=false tmp
            tmp="$(mktemp)"
            while IFS= read -r line || [[ -n "$line" ]]; do
                line="$(strip_cr "$line")"
                existing_filepart="${line%%|*}"
                existing_filter=""
                [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
                existing_file="${existing_filepart%%:*}"
                if [[ "$existing_file" == "$incoming_file" && "$existing_filter" == "$incoming_filter" ]]; then
                    if [[ "$existing_filepart" == "$incoming_file" ]]; then
                        if [[ "$kept_full" == false ]]; then
                            printf '%s\n' "${incoming_file}${incoming_filter:+|$incoming_filter}" >> "$tmp"
                            kept_full=true
                        fi
                        continue
                    elif [[ "$existing_filepart" == *:* ]]; then
                        existing_range="${existing_filepart#*:}"
                        if parse_file_line_range "$existing_range"; then
                            ((removed_ranges += 1))
                            continue
                        fi
                    fi
                fi
                printf '%s\n' "$line" >> "$tmp"
            done < "$fs"
            if (( removed_ranges > 0 )); then
                mv "$tmp" "$fs"
            else
                rm -f "$tmp"
            fi
            notice "Whole-file entry for '$incoming_file' already covers '$rel_path' in fileset '$fs_basename'"
            return
        fi
    fi

    # Non-numeric selectors retain exact-match behavior.
    if [[ "$comparable" != true ]]; then
        if grep -Fxq "$rel_path" "$fs"; then
            notice "'$rel_path' already in fileset '$fs_basename'"
            return
        fi
        echo "$rel_path" >> "$fs"
        info "'$rel_path' appended to fileset '$fs_basename'"
        return
    fi

    local overlaps=0 absorbed=0 first_overlap="" merged_start="$incoming_start" merged_end="$incoming_end"
    local -A merged_lines=()
    # Merge overlapping or directly adjacent inclusive ranges. Re-scan after
    # every expansion so a newly joined range can connect to another entry.
    local changed=true
    while [[ "$changed" == true ]]; do
        changed=false
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            [[ -z "$line" || -v merged_lines["$line"] ]] && continue
            existing_filepart="${line%%|*}"
            existing_filter=""
            [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
            existing_file="${existing_filepart%%:*}"
            [[ "$existing_file" == "$incoming_file" && "$existing_filter" == "$incoming_filter" ]] || continue
            [[ "$existing_filepart" == *:* ]] || continue
            existing_range="${existing_filepart#*:}"
            parse_file_line_range "$existing_range" || continue
            existing_start=$FILE_RANGE_START
            existing_end=$FILE_RANGE_END

            # Adjacent inclusive ranges have no gap: 1-4 joins 5-8.
            if [[ -n "$existing_end" ]] && (( existing_end + 1 < merged_start )); then
                continue
            fi
            if [[ -n "$merged_end" ]] && (( merged_end + 1 < existing_start )); then
                continue
            fi

            merged_lines["$line"]=1
            ((overlaps += 1))
            ((absorbed += 1))
            [[ -n "$first_overlap" ]] || first_overlap="$line"
            if (( existing_start < merged_start )); then
                merged_start=$existing_start
            fi
            if [[ -z "$existing_end" || -z "$merged_end" ]]; then
                merged_end=""
            elif (( existing_end > merged_end )); then
                merged_end=$existing_end
            fi
            changed=true
        done < "$fs"
    done

    if (( overlaps > 0 )); then
        local merged_spec
        if [[ "$merged_start" == 1 && -z "$merged_end" ]]; then
            merged_spec="${incoming_file}${incoming_filter:+|$incoming_filter}"
        else
            merged_spec="${incoming_file}:${merged_start}-${merged_end}"
            [[ -n "$incoming_filter" ]] && merged_spec+="|$incoming_filter"
            if [[ "$merged_start" == 1 && -n "$merged_end" && -n "$file_line_count" ]] && (( merged_end >= file_line_count )); then
                merged_spec="${incoming_file}${incoming_filter:+|$incoming_filter}"
            fi
        fi

        # If the existing canonical entry already covers this range, avoid a
        # needless rewrite; otherwise replace all absorbed entries by the union.
        if (( absorbed == 1 )) && [[ "$merged_spec" == "$first_overlap" ]]; then
            notice "Range '$rel_path' is already covered in fileset '$fs_basename'"
            return
        fi

        local tmp="$(mktemp)" inserted=false
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            if [[ -v merged_lines["$line"] ]]; then
                if [[ "$inserted" == false ]]; then
                    printf '%s\n' "$merged_spec" >> "$tmp"
                    inserted=true
                fi
            elif [[ "$merged_spec" != *:* && "$line" != "${incoming_file}${incoming_filter:+|$incoming_filter}" ]]; then
                # A union that reaches the end of the file is a whole-file
                # entry; discard all same-filter numeric ranges, even ranges
                # beyond EOF that could not contribute to the union.
                existing_filepart="${line%%|*}"
                existing_filter=""
                [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
                if [[ "${existing_filepart%%:*}" == "$incoming_file" && "$existing_filter" == "$incoming_filter" && "$existing_filepart" == *:* ]]; then
                    existing_range="${existing_filepart#*:}"
                    if parse_file_line_range "$existing_range"; then
                        continue
                    fi
                fi
                printf '%s\n' "$line" >> "$tmp"
            else
                printf '%s\n' "$line" >> "$tmp"
            fi
        done < "$fs"
        mv "$tmp" "$fs"
        info "Merged range to '$merged_spec' in fileset '$fs_basename'"
        return
    fi

    echo "$rel_path" >> "$fs"
    info "'$rel_path' appended to fileset '$fs_basename'"
}

