#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

# Load all discovered tool definitions into an associative array keyed by name,
# respecting scope priority (first found wins).
# Output JSON array of tool definitions (merged)
# Important! init_tool_search_dirs must be called prior to this
load_all_tool_defs() {
    local files=()
    local scope
    for scope in "${TOOL_SEARCH_ORDER[@]}"; do
        local dir_list="${TOOL_DIRS[$scope]}"
        IFS=":" read -ra dirs <<< "$dir_list"
        for dir in "${dirs[@]}"; do
            if [[ -d "$dir" ]]; then
                local file
                for file in "$dir"/*"$TOOLSET_DEF_EXT"; do
                    [[ -f "$file" ]] && files+=("$file")
                done
            fi
        done
    done
    # Output JSON array of all tools (flatten into a single array)
    jq -n '
        [inputs | .[] | . + {source: input_filename}]
    ' "${files[@]}"
}

# Helper: build jq filter from array of regex patterns
build_list_filter_from_patterns() {
    local allowed_tools_list_file="$1"
    local patterns=()

    if [ -e "$allowed_tools_list_file" ] ; then
	while IFS= read -r line || [[ -n "$line" ]]; do
	    line="$(strip_cr "$line")"
            [[ -z "$line" ]] && continue
            line_is_comment "$line" && continue
            line_is_disabled "$line" && continue
            patterns+=("$line")
	done < "$allowed_tools_list_file"
    fi

    printf '%s\n' "${patterns[@]}" | jq -R -s -c 'split("\n") | map(select(length > 0))'
}

list_tools() {
    # Load all tools
    local all_tools_json=$(load_all_tool_defs)
    local allowed_tools_list_file="$1"
    if [[ "${2:-}" == "--json" ]]; then
        if [[ -s "$allowed_tools_list_file" ]]; then
            jq --slurpfile allowed "$allowed_tools_list_file" '
                ($allowed[0]) as $allowed_defs |
                ($allowed_defs | map(.name)) as $allowed_names |
                map(
                    . as $tool |
                    ($allowed_defs | map(select(.name == $tool.name)) | .[0] // {}) as $cached |
                    $tool + {allowed: (.name | IN($allowed_names[]))} +
                    (if ($cached | has("exec-dependencies-missing")) then
                        {"exec-dependencies-missing": $cached["exec-dependencies-missing"]}
                     else {} end) +
                    (if ($cached | has("tool-dependencies-missing")) then
                        {"tool-dependencies-missing": $cached["tool-dependencies-missing"]}
                     else {} end)
                )
            ' <<<"$all_tools_json"
        else
            jq 'map(. + {allowed: false})' <<<"$all_tools_json"
        fi
        return
    fi
    printf '   %-32s %-16s (%s)\n' 'Name' 'Effects' 'File'
    printf '%s\n' '------------------------------------------------------------------------------------'
    if [[ -s "$allowed_tools_list_file" ]]; then
        jq -r --slurpfile allowed "$allowed_tools_list_file" '
            ($allowed[0]) as $allowed_defs |
            ($allowed_defs | map(.name)) as $allowed_names |
            .[] as $tool |
            (($tool.effects // []) | if length == 0 then "-" else join("+") end) as $effects |
            ($allowed_defs | map(select(.name == $tool.name)) | .[0] // {}) as $cached |
            (if ($tool.name | IN($allowed_names[])) then
                if ((($cached["exec-dependencies-missing"] // []) | length) > 0 or (($cached["tool-dependencies-missing"] // []) | length) > 0) then "*!" else "* " end
             else "  " end) as $marker |
            [$marker, $tool.name, $effects, ("(" + $tool.source + ")")] | @tsv
        ' <<<"$all_tools_json" | while IFS=$'\t' read -r marker name effects file; do
            printf '%s %-32s %-16s %s\n' "$marker" "$name" "$effects" "$file"
        done
    else
        jq -r '
            .[] |
            ((.effects // []) | if length == 0 then "-" else join("+") end) as $effects |
            ["  ", .name, $effects, ("(" + .source + ")")] | @tsv
        ' <<<"$all_tools_json" | while IFS=$'\t' read -r marker name effects file; do
            printf '%s %-32s %-16s %s\n' "$marker" "$name" "$effects" "$file"
        done
    fi
}
   
# IMPOPRTANT! init_tool_search_dirs
generate_allowed_toolset_def_file() {
    local allowed_tools_list_file="$1"
    local allowed_tools_def_file="$2"
    
    local all_tool_defs_json=$(load_all_tool_defs)
    local patterns_json="$(build_list_filter_from_patterns "$allowed_tools_list_file")"

    if ! jq -e '
        all(.[];
            (has("exec-dependencies") | not) or
            ((.["exec-dependencies"] | type) == "array" and
             all(.["exec-dependencies"][];
                 type == "string" and length > 0 and
                 (contains("\n") | not) and (contains("\r") | not)))
        )
    ' >/dev/null <<< "$all_tool_defs_json"; then
        die "Invalid exec-dependencies in tool definition: expected an array of non-empty executable names without line breaks."
    fi

    local tool_search_path="$(build_tool_search_path)"
    local effective_path="$tool_search_path:$PATH"
    local -a exec_dependencies=()
    mapfile_from_command exec_dependencies jq -r '[.[] | .["exec-dependencies"][]?] | unique[]' <<< "$all_tool_defs_json"
    local -a missing_exec_dependencies=()
    local dependency
    for dependency in "${exec_dependencies[@]}"; do
        if ! PATH="$effective_path" type -P "$dependency" >/dev/null 2>&1; then
            missing_exec_dependencies+=("$dependency")
        fi
    done
    local missing_exec_dependencies_json="$(printf '%s\n' "${missing_exec_dependencies[@]}" | jq -R -s 'split("\n") | map(select(length > 0))')"

    local -a _arr
    mapfile_from_command _arr get_setting default_allowed_tool_effects
    local default_allowed_effects="$(printf '%s\n' "${_arr[@]}" | jq -R -s 'split("\n") | map(select(length > 0))')"
    # We match the names against the regexp and then for the matched ones we keep only the last if there are
    # several with the same name.
    # This uses the object index method that overwrites earlier entries
    jq --argjson default_allowed_effects "$default_allowed_effects" \
       --argjson patterns "$patterns_json" \
       --argjson missing_exec_dependencies "$missing_exec_dependencies_json" \
       -f "$MAIA_CORE_LIB_DIR/generate-allowed-toolset.jq" \
       <<< "$all_tool_defs_json" > "$allowed_tools_def_file"
}

tool_instr_dir() {
    local tool_instr="$1"
    local tool_search_path="$2"
    # Find full path to executable without relying on PATH for security reasons
    local tool_instr="${tool_instr%% *}"
    local tool_instr_dir=""
    IFS=: read -ra dirs <<< "$tool_search_path"
    for d in "${dirs[@]}"; do
	d="$(strip_cr "$d")"
	if [[ -e "$d/$tool_instr" ]]; then
	    tool_instr_dir="$d"
	    break
	fi
    done
    printf "%s" "$tool_instr_dir"
}

generate_allowed_tools_instr_file() {
    local allowed_tools_list_file="$1"
    local allowed_tools_instr_file="$2"
    local all_tool_defs_json=$(load_all_tool_defs)
    local patterns_json="$(build_list_filter_from_patterns "$allowed_tools_list_file")"
    local instruction_files=$(jq -r --argjson patterns "$patterns_json" '
      def glob_to_regex:
        "^" +
	(gsub("\\."; "\\.")
	| gsub("\\*"; ".*")
	| gsub("\\?"; ".")) +
	"$";

      [
        .[] |
	select(
	  .name as $name |
	  any($patterns[];
	    . as $pattern |
	    $name | test($pattern | glob_to_regex)
	  )
	) | .instructions[]?
      ] | unique[]
      ' <<< "$all_tool_defs_json")
    : > "$allowed_tools_instr_file"
    local tool_search_path=$(build_tool_search_path)

    while IFS= read -r tool_instr_file || [[ -n "$tool_instr_file" ]]; do
	tool_instr_file="$(strip_cr "$tool_instr_file")"
        [[ -z "$tool_instr_file" ]] && continue

	local tool_instr_dir="$(tool_instr_dir "${tool_instr_file}" "$tool_search_path")"
	if [[ -z "$tool_instr_dir" ]]; then
	    warn "Tool instruction file $tool_instr_file not found."
	    continue
	else
	    read_file_by_line "$tool_instr_dir/$tool_instr_file" >> "$allowed_tools_instr_file"
	fi
    done <<< "$instruction_files"
}

# Generate a simple list of enabled tool definition files.
generate_allowed_toolset_list() {
    local allowed_tools_def_file="$1"
    local list_file="$2"
    local tmpfile="${list_file}.tmp.$$"

    if [[ -s "$allowed_tools_def_file" ]]; then
        jq -r '
            .[] |
            select((."exec-dependencies-missing" // []) | length == 0) |
            select((."tool-dependencies-missing" // []) | length == 0) |
            .source // empty
        ' "$allowed_tools_def_file" | sort -u > "$tmpfile" || {
            rm -f "$tmpfile"
            return 1
        }
    else
        : > "$tmpfile"
    fi
    mv "$tmpfile" "$list_file"
}

# Refresh: regenerate tools.json based on the tools.txt file
# This merges all discovered .td files and allowed tools state per scope
refresh_allowed_toolset_files() {
    local scope="$1"
    local allowed_tools_list_file="$2"
    local allowed_tools_def_file="${allowed_tools_list_file%.txt}.json"
    local allowed_tools_instr_file="${allowed_tools_list_file%set.txt}_instr.txt"
    local allowed_tools_cache_file="${allowed_tools_list_file%.txt}.list"
    if [ ! -e "$allowed_tools_list_file" ] ; then
	rm -f "$allowed_tools_def_file"
	rm -f "$allowed_tools_instr_file"
        rm -f "$allowed_tools_cache_file"
    else
	generate_allowed_toolset_def_file "$allowed_tools_list_file" "${allowed_tools_def_file}"
	generate_allowed_tools_instr_file "$allowed_tools_list_file" "${allowed_tools_instr_file}"
        generate_allowed_toolset_list "$allowed_tools_def_file" "$allowed_tools_cache_file"
	info "Refreshed allowed toolset for scope '$scope'"
    fi
}

# Verify: check that allowed tool definitions are current with discovered .td files for scope
# Optionally for a specific function pattern
verify_tools_def_file() {
    local scope="$1"
    local allowed_tools_list_file="$2"
    local allowed_tools_def_file="${allowed_tools_list_file%.txt}.json"
    local allowed_tools_instr_file="${allowed_tools_list_file%set.txt}_instr.txt"
    local allowed_tools_cache_file="${allowed_tools_list_file%.txt}.list"
    local err=0
    if [ ! -e "$allowed_tools_list_file" ] ; then
	if [ -e "$allowed_tools_def_file" ] ; then
	    warn "No tool definitions but toolset JSON file exist for $scope"
	    err=1
	fi
	if [ -e "$allowed_tools_instr_file" ] ; then
	    warn "No tool instructions but toolset JSON file exist for $scope"
	    err=1
	fi
        if [ -e "$allowed_tools_cache_file" ] ; then
            warn "No tool definitions but tool list cache exists for $scope"
            err=1
        fi
    else
	if [ ! -e "$allowed_tools_def_file" ] ; then
	    warn "Tool definitions but no toolset JSON file exist for $scope"
	    err=1
	else
	    generate_allowed_toolset_def_file "$allowed_tools_list_file" "${allowed_tools_def_file}.tmp"
	    if ! diff "$allowed_tools_def_file" "${allowed_tools_def_file}.tmp" > /dev/null ; then
		warn "Allowed toolset for scope '$scope' is out of sync with the available tools."
		diff -u "$allowed_tools_def_file" "${allowed_tools_def_file}.tmp"
		err=1
	    else
		notice "Allowed toolset JSON cache for scope '$scope' is up to date"
	    fi
	fi
	if [ ! -e "$allowed_tools_instr_file" ] ; then
	    warn "Tool definitions but no tool instructions file exist for $scope"
	    err=1
	else
	    generate_allowed_tools_instr_file "$allowed_tools_list_file" "${allowed_tools_instr_file}.tmp"
	    if ! diff "$allowed_tools_instr_file" "${allowed_tools_instr_file}.tmp" > /dev/null ; then
		warn "Allowed toolset instruction for scope '$scope' is out of sync with the available tools."
		diff -u "$allowed_tools_instr_file" "${allowed_tools_instr_file}.tmp"
		err=1
	    else
		notice "Allowed tools instruction cache for scope '$scope' is up to date"
	    fi
	fi
        if [ ! -e "$allowed_tools_cache_file" ] ; then
            warn "Tool definitions but no tool list cache exists for $scope"
            err=1
        else
            generate_allowed_toolset_list "${allowed_tools_def_file}.tmp" "${allowed_tools_cache_file}.tmp"
            if ! diff "$allowed_tools_cache_file" "${allowed_tools_cache_file}.tmp" > /dev/null ; then
                warn "Allowed tool list cache for scope '$scope' is out of sync with the available tools."
                diff -u "$allowed_tools_cache_file" "${allowed_tools_cache_file}.tmp"
                err=1
            else
                notice "Allowed tool list cache for scope '$scope' is up to date"
            fi
            rm -f "${allowed_tools_cache_file}.tmp"
        fi
        rm -f "${allowed_tools_def_file}.tmp" "${allowed_tools_instr_file}.tmp"
    fi
    return $err
}

expand_tool_wildcards() {
    local patterns=("$@")
    local all_tools=()
    # Load all tools
    local tmpfile="$(mktemp)"
    load_all_tool_defs > "$tmpfile"
    mapfile_from_command all_tools jq -r '.[].name' < "$tmpfile"
    rm -f "$tmpfile"

    for pattern in "${patterns[@]}"; do
        local tool_pattern="${pattern%%:*}"
        local effect_suffix=""

        if [[ "$pattern" == *:* ]]; then
            effect_suffix=":${pattern#*:}"
        fi

        local glob_pattern=$(make_glob_from_var "$tool_pattern")

        for tool in "${all_tools[@]}"; do
            if [[ -n $glob_pattern && $tool == $glob_pattern ]]; then
                echo "${tool}${effect_suffix}"
            fi
        done
    done
}

# Handle the maia tool command line
handle_tool_command() {
    # help
    [[ "$1" =~ ^-h|--help$ ]] && tool_usage
    [[ "$2" =~ ^-h|--help$ ]] && tool_usage

    # 1) consume global flags: -h/--help, --scope
    local scope=""
    local scopearg=""
    while [[ $# -gt 0 ]]; do
	case "$1" in
	    -h|--help)
		tool_usage
		return 0
		;;
	    --scope)
		shift
		scope="$1"
		shift || true
		scopearg=yes
		;;
	    *)
		break
		;;
	esac
    done
    local prompt_type="toolset"

    local subcmd="${1:-}"
    shift

    if [[ "$scopearg" = "yes" && "$subcmd" = "run" ]] ; then
	die "Scope argument not allowed for run."
    fi

    # default scope if none given
    determine_implicit_scope "$prompt_type"
    if [[ "$scopearg" = "yes" && -z "$scope" ]] ; then
	echo "$implicit_scope"
	return
    fi

    # Special default scope handling
    if [[ -z "$scope" ]]; then
	case "$subcmd" in
	    list)
		scope="$implicit_scope"
		;;
            refresh|verify|edit)
		if [[ -z "$scope" && "$implicit_scope" != "default" && "$implicit_scope" != "system" ]]; then
		    scope="$implicit_scope"
		fi
		;;
	    *)
		:
		;;
	esac
    fi

    if [[ -z "$scope" ]]; then
	scope="session"
    fi

    validate_scope "$scope"
    load_settings "$scope"
    init_tool_search_dirs "$scope"

    # compute filename & path
    local filename="${prompt_type}.txt"
    local filepath="${SCOPE_DIR[$scope]}/${prompt_type}.txt"
    local filegenpath="${SCOPE_DIR[$scope]}/${prompt_type}.json"

    case "$subcmd" in
	append|enable|allow)
	    mkdir -p "${SCOPE_DIR[$scope]}"
	    # Start an explicit definition by inheriting the effective raw
	    # definition from the parent scope, then append the new entry.
	    copy_over "$scope" "$prompt_type" "$filepath"
	    subcmd="append"
	    ;;
	restrict|change|disable|edit)
	    # Materialize the target scope's inherited definition before editing.
	    mkdir -p "${SCOPE_DIR[$scope]}"
	    copy_over "$scope" "$prompt_type" "$filepath"
	    ;;
        clear|clearnonotice)
            mkdir -p "${SCOPE_DIR[$scope]}"
            : > "$filepath"
            ;;
	*)
	    :
	    ;;
    esac

    case "$subcmd" in
        list)
            # The requested scope may inherit its effective definition from a
            # parent scope. Use the generated cache belonging to that source
            # rather than looking only at the requested scope's cache.
            local effective_file="$(file_for_scope "$scope" "$filename")"
            local effective_genpath="$filegenpath"
            if [[ -n "$effective_file" ]]; then
                effective_genpath="${effective_file%.txt}.json"
            fi
            if [[ "${1:-}" == "--json" ]]; then
                list_tools "$effective_genpath" --json
            else
                list_tools "$effective_genpath"
            fi
            ;;
        restrict)
            # Materialize the allow space against the tools currently available,
            # applying the same effect-subset semantics as the allowed-tool
            # generator. Restrictions may include an effect suffix (for example
            # tool-name:write); an unsuffixed restriction removes every allowance
            # for matching tool names.
            local all_tool_defs_json="$(load_all_tool_defs)"
            local patterns_json="$(build_list_filter_from_patterns "$filepath")"
            local restrictions_json="$(printf '%s\n' "$@" | jq -R -s -c 'split("\n") | map(select(length > 0))')"
            local -a _arr
            mapfile_from_command _arr get_setting default_allowed_tool_effects
            local default_allowed_effects="$(printf '%s\n' "${_arr[@]}" | jq -R -s 'split("\n") | map(select(length > 0))')"
            local tmpfile="$(mktemp)"
            if ! jq -r --argjson default_allowed_effects "$default_allowed_effects" \
               --argjson patterns "$patterns_json" \
               --argjson restrictions "$restrictions_json" \
               -f "$MAIA_CORE_LIB_DIR/restrict-allowed-toolset.jq" \
               <<< "$all_tool_defs_json" > "$tmpfile"; then
                rm -f "$tmpfile"
                die "Failed to compute restricted tool allowlist."
            fi

            # Replace wildcard rules with the normalized explicit rules for
            # the remaining allow space, then refresh the generated toolset.
            mv "$tmpfile" "$filepath"
            refresh_allowed_toolset_files "$scope" "$filepath"
            ;;
	discover)
	    local serverscfg="$(get_setting mcp_servers empty)"
	    IFS="," read -ra servers <<< "$serverscfg"
	    for server in "${servers[@]}" ; do
		local name="${server%%=*}"
		local endpoint="${server#*=}"
		local tooldirs="${TOOL_DIRS[$scope]}"
		local tooldir="${tooldirs%%:*}"
		mkdir -p "${tooldir}"
		local toolfile="${tooldir}/mcp-$name.td"
		printf '%s\n' \
		       '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
		    | mcp_request "discover" "$name" "$endpoint" > "${toolfile}.tmp"
		# Time to parse the output
		# Make sure .mcp_name = .name is before .name is changed
		jq --arg prefix "$name" --arg endpoint "$endpoint" '
		  .result.tools |
		  map(
		    .command = ("mcp.sh " + .name + " " + $prefix + " " + $endpoint) |
		    .name = ($prefix + "-" + .name)
		  )
		  ' < "${toolfile}.tmp" > "$toolfile"
		#rm -f "${toolfile}.tmp"
		notice "Written $toolfile"
	    done
	    ;;
	view|"")
	    if [[ "$1" == "--expand" ]] ; then
		mapfile_from_command allowed_patterns prompt_for_scope "$scope" "$prompt_type"
		expand_tool_wildcards "${allowed_patterns[@]}" | uniq
	    else
		prompt_for_scope "$scope" "$prompt_type"
	    fi
	    ;;
	run)
	    local raw_output=false
	    if [[ "${1:-}" == "--raw" ]]; then
		raw_output=true
		shift
	    fi
	    if [[ $# -lt 1 ]]; then
		die "Usage: maia tool run [--raw] <toolname> [jsonargs]"
	    fi
	    local func_name="$1"
	    local func_args="${2:-}"
	    if [[ $# -ge 2 ]]; then shift 2; else shift; fi
	    local tool_tmp_dir="$(mktemp -d)"
	    trap 'cleanup_tools "$tool_tmp_dir"' INT TERM

	    local id=manual
	    local enabled_tools_json=$(prompt_for_scope "session" "toolset" "json")
	    local shaid="$(printf '%s' "$func_name($func_args)" | sha256sum | cut -c1-8)"
	    local timestamp=$(date +"%Y%m%dT%H%M%S")
	    export ASSISTANT_BASEID="$timestamp-$shaid"
	    export TOOL_NAME="$func_name"
	    tool_fork \
		"$tool_tmp_dir" \
		"$id" \
		"$func_name" \
		"$func_args" \
		"$enabled_tools_json" \
		" run" > "$tool_tmp_dir/$id.start" 2>&1
	    local status=$?
	    local errormsg="$(read_file_by_line "$tool_tmp_dir/$id.start")"
	    if [[ -n "$errormsg" ]] ; then
		echo "$errormsg" >&2
	    else
		wait -n
		local finished="$tool_tmp_dir/manual.finished"
		if [[ -z "$finished" ]]; then
		    die "Tool call malfunction."
		fi
		status="$(read_file "$tool_tmp_dir/$id.finished")"
		local exitinfo=""
		if (( status != 0 )); then
		    exitinfo="Tool exited with code $status.

"
		fi
		if [[ "$raw_output" == false ]] ; then
		    echo "----------------- Tool output $id start ------------------------------------"
		fi
		if [[ -n "$exitinfo" ]] ; then
		    echo "$exitinfo"
		fi
		read_file_by_line "$tool_tmp_dir/$id.output"
		if [[ "$raw_output" == false ]] ; then
		    echo "----------------- Tool output $id end --------------------------------------"
		fi
	    fi
	    trap - INT TERM
	    rm -Rf "$tool_tmp_dir"
	    ;;
	show)
	    echo "Allowed tools:"
	    echo "--------------"
	    prompt_for_scope "$scope" "$prompt_type"
	    echo "Tool definitions:"
	    echo "-----------------"
	    prompt_for_scope "$scope" "$prompt_type" "json"
	    ;;
        disable)
            local tmpfile="$(mktemp)"
            while IFS= read -r current || [[ -n "$current" ]]; do
                local remove=false
                for pattern in "$@"; do
                    [[ "$current" == "$pattern" ]] && remove=true
                done
                [[ "$remove" == true ]] || printf '%s\n' "$current" >> "$tmpfile"
            done < "$filepath"
            mv "$tmpfile" "$filepath"
            refresh_allowed_toolset_files "$scope" "$filepath"
            ;;
        append|edit|change|replace|delete|clear|clearnonotice)
	    mkdir -p "${SCOPE_DIR[$scope]}"
	    handle_text_file_command "$filepath" "$subcmd" "$@"
	    refresh_allowed_toolset_files "$scope" "$filepath"
            ;;
        refresh)
	    notice "Refreshing scope '$scope'"
	    refresh_allowed_toolset_files "$scope" "$filepath"
            ;;
        verify)
            verify_tools_def_file "$scope" "$filepath"
            ;;
        *)
            die "Unknown tool command: $subcmd"
            ;;
    esac
}

tool_usage() {
    cat <<EOF
USAGE

  maia tool [--scope <scope>] <command> [<args>...]
     Manage tools
  maia tool --scope
     Show the scope for the current tool definitions

Manage LLM tools/functions.

COMMANDS

  list [--json]
      List allowed tools and scope.

      * means that the tool is allowed
      ! means that the tool has a dependency problem

  view [--expand]
      View the allowed tools, optionally expand.

  show
      Show allowed tool definitions matching regex.

  edit
      Edit the tool definition in specified scope.

  append|enable|allow <toolname> [<toolname> ...]
      Allowed tool(s) matching regex in specified scope.
      Wildcards are allowed in toolname.

  replace [<toolname> ...]
      Replace tool definition (same as clear and append)
      Wildcards are allowed in toolname.

  disable <string> [<string> [...]]
      Remove exact allowed-tool entries from the specified scope.

  change <existing-line> <new-line>
      Replace one exact allowed-tool entry. Both lines must be quoted if they contain spaces.

  run [--raw] <toolname> [argumentsjsonstring]
      Run a tool directly. --raw prints only the tool output without CLI framing.
      The result is not recorded in the conversation history.
      Note that the tool is run detached from stdin and stdout just as when run normally.

  clear
      Clear all tool definitions in the specified scope.

  refresh
      Refresh allowed tools file to sync with discovered .td files.

  verify
      Verify allowed tools are current with discovered .td files.

  discover
      Discover additional tools and generate tool definition file(s).

  delete
      Delete the tool definitions from the specified scope.

OPTIONS

  --scope <scope>
      Specify scope: session, workspace, home, user, system, extra.

EOF
    exit 0
}
