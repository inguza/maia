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
    # For file matching
    local i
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
    local override_fs_csv=""
    local raw=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --all)
                all_flag=true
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
    [[ ${#FILESET_FILES[@]} -gt 0 ]] || die "No filesets found to operate on."

    local cmd="$1"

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
            # Gather all unique files from filesets
            declare -A seen=()
            for fs in "${FILESET_FILES[@]}"; do
                while IFS= read -r line || [[ -n "$line" ]]; do
		    line="$(strip_cr "$line")"
                    [[ -z "$line" ]] && continue
                    seen["$line"]=1
                done < "$fs"
            done
	    if [[ "$raw" == false ]] ; then
		echo "$workspace_root:"
		if ((${#seen[@]})); then
                    printf '   %s\n' "${!seen[@]}"
		fi
	    else
		if ((${#seen[@]})); then
                    printf '%s\n' "${!seen[@]}"
		fi
	    fi
            ;;
        explore)
            shift
            local auto=false max_new=20 max_depth=1 max_budget=1000
            local -a explore_paths=()
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    --auto)
                        auto=true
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
                if [[ "$auto" == true ]]; then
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
		    trigger_event "post-file-context-update"
		fi
            done
	    ;;

	content)
	    shift
	    fileset_content_extract "content" "$session_ws" "${active_fs[@]}" | jq -r -f "$MAIA_CORE_LIB_DIR/files-json-to-markdown-all.jq"
	    ;;

        clear)
            shift
            [[ $# -eq 0 ]] || die "The file clear command does not accept paths."
            clear_selected_filesets
            trigger_event "post-file-context-update"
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
		    add_file_to_fileset_file "$rel_path" "$fs"
                done
            done
	    trigger_event "post-file-context-update"
            ;;

        delete|forget|remove|rm)
            shift
            local workspace_root=$(resolve_workspace_root "$session_ws")
            forget_entries "$workspace_root" "$@"
	    trigger_event "post-file-context-update"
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
