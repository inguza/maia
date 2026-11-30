# Instruction management
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

### Event handling

list_instructions() {
    local scope="$1"
    local instructionset_file="$2"
    local instructionsdata="$(get_all_ordered_instruction_names "file")"

    local memorized_glob=$(make_glob_from_file "$instructionset_file")
    
    while IFS=' ' read -r instruction instructionfile; do
	if [[ -n $memorized_glob && $instruction == $memorized_glob ]]; then
	    printf '* %s %s\n' "$instruction" "$instructionfile"
	else
	    # TODO: Implement autoload information
            printf '  %s %s\n' "$instruction" "$instructionfile"
	fi
    done <<< "$instructionsdata"
}

expand_instructionset_file() {
    local scope="$1" instructionset_file="$2"
    local memory_glob="$(make_glob_from_file "$instructionset_file")"
    local instructions="$(get_all_ordered_instruction_names "name")"
    rm -f "${instructionset_file}"
    touch "${instructionset_file}"
    while IFS=' ' read -r instruction ; do
	if [[ -n $memory_glob && $instruction == $memory_glob ]]; then
	    echo $instruction >> "${instructionset_file}"
	fi
    done <<< "$instructions"
}

# Expand wildcards
expand_instruction_wildcards() {
    local instructionsdata="$(get_all_ordered_instruction_names "name")"
    local glob="$(make_glob_from_var "$@")"

    while IFS=' ' read -r instruction ; do
	if [[ -n $glob && $instruction == $glob ]]; then
	    echo $instruction
	fi
    done <<< "$instructionsdata"
}

change_instruction_pattern() {
    local filepath="$1" old="$2" replacement="$3"
    if [[ -z "$old" || -z "$replacement" || "$old" == *$'\n'* || "$old" == *$'\r'* || "$replacement" == *$'\n'* || "$replacement" == *$'\r'* ]]; then
	die "Both the existing and replacement instruction patterns are required."
    fi
    if [[ ! -f "$filepath" ]]; then
	die "Instruction pattern '$old' was not found."
    fi

    local temp="$(mktemp "${filepath}.XXXXXX")"
    chmod --reference="$filepath" "$temp" 2>/dev/null || true
    local found=false line
    while IFS= read -r line || [[ -n "$line" ]]; do
	if [[ "$line" == "$old" ]]; then
	    printf '%s\n' "$replacement" >> "$temp"
	    found=true
	else
	    printf '%s\n' "$line" >> "$temp"
	fi
    done < "$filepath"
    if [[ "$found" != true ]]; then
	rm -f "$temp"
	die "Instruction pattern '$old' was not found."
    fi
    mv -- "$temp" "$filepath"
    deduplicate_files "$filepath"
}

instruction_usage() {
    cat <<EOF
USAGE

  maia instruction [--scope <scope>] <command> [<args>...]
     Manage instructions
  maia instruction --scope
     Show the scope for the current instruction definitions

Manage LLM instructions.

COMMANDS

  list
      List all discovered instructions, marking loaded instructions.

  show
      Show loaded instructions and their descriptions.

  append|remember|add <instructionname>...
      Append instruction(s) to the loaded list. Wildcards supported.

  replace <instructionname>...
      Replace loaded instructions with specified ones. Wildcards supported.

  forget <instructionname>...
      Remove instruction(s) from the loaded context.

  change <instructionpattern> <replacement>
      Replace one exact instruction pattern.

  clear
      Clear loaded instructions list.

  delete
      Remove the loaded instruction list.

OPTIONS

  --scope <scope>
      Specify the scope to operate on. Valid: session, workspace, home, user, system, extra.

  -h, --help
      Show this help message and exit.

NOTE

  <instructionname> is handled as <text-or-file>:
    - a word
    - a "quoted text"
    - +command (compose, read, edit)
    - =filename (content of a file)
    - ++word (litteral +word)
    - ==word (litteral =word)
    - @snippet
  If multiple are provided they are appended as new lines (except for edit
  which opens the editor inline).

EOF
    exit 0
}

handle_instruction_command() {
    [[ "$1" =~ ^-h|--help$ ]] && instruction_usage
    [[ "$2" =~ ^-h|--help$ ]] && instruction_usage

    local scope=""
    local scopearg=""
    local prompt_type="instructionset"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                instruction_usage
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

    local subcmd="${1:-}"
    shift || true

    # default scope if none given
    determine_implicit_scope "$prompt_type"
    if [[ "$scopearg" = "yes" && -z "$scope" ]] ; then
        echo "$implicit_scope"
        return
    fi

    # Special default scope handling
    case "$subcmd" in
	list)
	    scope="$implicit_scope"
	    ;;
        edit)
	    if [[ -z "$scope" && "$implicit_scope" != "default" && "$implicit_scope" != "system" ]]; then
		scope="$implicit_scope"
	    fi
	    ;;
	*)
	    :
	    ;;
    esac

    if [[ -z "$scope" ]]; then
        scope="session"
    fi

    validate_scope "$scope"
    load_settings "$scope"
	
    local filepath="${SCOPE_DIR[$scope]}/instructionset.txt"

    init_instruction_search_dirs

    local remember=""
    case "$subcmd" in
	append|remember|add|change|edit)
	    mkdir -p "${SCOPE_DIR[$scope]}"
	    copy_over "$scope" "$prompt_type" "$filepath"
	    ;;
	*)
	    :
	    ;;
    esac
    
    case "$subcmd" in
        list)
	    list_instructions "$scope" "$filepath"
            ;;
	view|"")
	    # Expand allowed wildcards to explicit allowed instructions
	    if [[ "$1" == "--expand" ]]; then
                mapfile_from_command patterns prompt_for_scope "$scope" "$prompt_type"
                expand_instruction_wildcards "${patterns[@]}" | sort -u
	    else
		prompt_for_scope "$scope" "$prompt_type"
	    fi
	    ;;
        show)
	    echo "Memorized instructions:"
	    echo "-----------------"
	    prompt_for_scope "$scope" "instructionset"
            ;;
        change)
            [[ $# -eq 2 ]] || die "Usage: maia instruction change <instructionpattern> <replacement>"
            change_instruction_pattern "$filepath" "$1" "$2"
            ;;
        append|remember|add|edit|replace|clear|clearnonotice|delete)
	    # seed on first append
	    if [[ "$subcmd" == "remember" || "$subcmd" == "add" ]] ; then
		subcmd="append"
	    fi
	    if [[ "$subcmd" == "clear" ]]; then
		mkdir -p "${SCOPE_DIR[$scope]}"
	    fi
	    handle_text_file_command "$filepath" "$subcmd" "$@"
	    deduplicate_files "$filepath"
	    ;;
        forget)
            # Materialize inherited selections before removing from this scope.
            mkdir -p "${SCOPE_DIR[$scope]}"
            copy_over "$scope" "$prompt_type" "$filepath"
            if [[ ! -s "$filepath" ]]; then
                return 0
            fi

            local -a current_instructions_globs=() current_instructions=() active_patterns=()
            local -a preserved_lines=() disabled_requests=() matched_instructions=() new_instructions=()
            local line pattern instruction ms disabled_line remove
            for pattern in "$@"; do
                if line_is_disabled "$pattern"; then
                    disabled_requests+=("$pattern")
                else
                    active_patterns+=("$pattern")
                fi
            done

            # Keep comments and disabled entries out of matching. Preserve them
            # when rewriting the active instruction selections.
            while IFS= read -r line || [[ -n "$line" ]]; do
                line="$(strip_cr "$line")"
                if [[ -z "$line" ]]; then
                    continue
                elif line_is_comment "$line"; then
                    preserved_lines+=("$line")
                    continue
                elif line_is_disabled "$line"; then
                    remove=false
                    for disabled_line in "${disabled_requests[@]}"; do
                        if [[ "$line" == "$disabled_line" ]]; then
                            remove=true
                            break
                        fi
                    done
                    [[ "$remove" == true ]] || preserved_lines+=("$line")
                    continue
                fi
                current_instructions_globs+=("$line")
            done < "$filepath"

            mapfile_from_command current_instructions expand_instruction_wildcards "${current_instructions_globs[@]}"

            # Expand wildcards for the requested active patterns.
            for pattern in "${active_patterns[@]}"; do
                local regex_pattern="^${pattern//\*/.*}$"
                for instruction in "${current_instructions[@]}"; do
                    if [[ $instruction =~ $regex_pattern ]]; then
                        matched_instructions+=("$instruction")
                    fi
                done
            done
            for instruction in "${current_instructions[@]}"; do
                local skip=false
                for ms in "${matched_instructions[@]}"; do
                    if [[ "$instruction" == "$ms" ]]; then
                        skip=true
                        break
                    fi
                done
                [[ "$skip" == true ]] || new_instructions+=("$instruction")
            done

            {
                printf '%s\n' "${new_instructions[@]}"
                printf '%s\n' "${preserved_lines[@]}"
            } > "$filepath"
            ;;
        *)
            die "Unknown instruction subcommand: $subcmd"
            ;;
    esac
}
