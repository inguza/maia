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
    local instructionset_context_file="$3"
    local instructionsdata="$(get_all_ordered_instruction_names "file")"
    local allowed_glob="$(make_glob_from_file "$instructionset_file")"
    local memory_glob="$(make_glob_from_file "$instructionset_context_file")"

    while IFS=' ' read -r instruction instructionfile; do
        [[ -n "$instruction" ]] || continue
        local marker=' '
        if [[ -n "$allowed_glob" && "$instruction" == $allowed_glob ]]; then
            # Keep '*' as the stable allow-list marker used by CLI consumers.
            # Loaded state is inspected separately via --type memory/show.
            marker='*'
        elif [[ -n "$memory_glob" && "$instruction" == $memory_glob ]]; then
            marker='E'
        fi
        printf '%s %s %s\n' "$marker" "$instruction" "$instructionfile"
    done <<< "$instructionsdata"
}

expand_instruction_wildcards() {
    local instructionsdata="$(get_all_ordered_instruction_names "name")"
    local glob="$(make_glob_from_var "$@")"
    while IFS=' ' read -r instruction; do
        if [[ -n "$glob" && "$instruction" == $glob ]]; then
            printf '%s\n' "$instruction"
        fi
    done <<< "$instructionsdata"
}

validate_instruction_memory_patterns() {
    local allow_file="$1"
    shift
    local allowed_glob="$(make_glob_from_file "$allow_file")"
    local -a matches=() patterns=()
    local instruction pattern
    for pattern in "$@"; do
        # Disabled entries are stored as '! pattern', but the prefix is a
        # status marker rather than part of the instruction name to validate.
        if line_is_disabled "$pattern"; then
            pattern="${pattern#!}"
            pattern="${pattern#${pattern%%[![:space:]]*}}"
        fi
        patterns+=("$pattern")
    done
    mapfile -t matches < <(expand_instruction_wildcards "${patterns[@]}")
    [[ ${#matches[@]} -gt 0 ]] || die "No instructions match the requested memory pattern(s)."
    for instruction in "${matches[@]}"; do
        [[ -n "$allowed_glob" && "$instruction" == $allowed_glob ]] || die "Instruction '$instruction' is not allowed. Add it with 'maia instruction allow $instruction' before remembering it."
    done
}

normalize_instruction_memory() {
    local instructionset_file="$1" instructionset_context_file="$2"
    local allowed_glob="$(make_glob_from_file "$instructionset_file")"
    local memory_glob="$(make_glob_from_file "$instructionset_context_file")"
    local instructions="$(get_all_ordered_instruction_names "name")"
    local -a preserved_lines=()
    local line instruction

    if [[ -f "$instructionset_context_file" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            if line_is_comment "$line" || line_is_disabled "$line"; then
                preserved_lines+=("$line")
            fi
        done < "$instructionset_context_file"
    fi

    rm -f "$instructionset_context_file"
    if [[ -e "$instructionset_file" || ${#preserved_lines[@]} -gt 0 || -n "$memory_glob" ]]; then
        : > "$instructionset_context_file"
        while IFS=' ' read -r instruction; do
            if [[ -n "$allowed_glob" && "$instruction" == $allowed_glob && -n "$memory_glob" && "$instruction" == $memory_glob ]]; then
                printf '%s\n' "$instruction" >> "$instructionset_context_file"
            fi
        done <<< "$instructions"
        for line in "${preserved_lines[@]}"; do
            printf '%s\n' "$line" >> "$instructionset_context_file"
        done
    fi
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

remove_instruction_patterns() {
    local filepath="$1"
    shift
    [[ -f "$filepath" ]] || return 0

    local -a current_globs=() current_instructions=() active_patterns=() preserved_lines=() special_requests=() matched=() remaining=()
    local line pattern instruction match special_line remove
    for pattern in "$@"; do
        if line_is_comment "$pattern" || line_is_disabled "$pattern"; then
            special_requests+=("$pattern")
        else
            active_patterns+=("$pattern")
        fi
    done

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(strip_cr "$line")"
        if [[ -z "$line" ]]; then
            continue
        elif line_is_comment "$line" || line_is_disabled "$line"; then
            remove=false
            for special_line in "${special_requests[@]}"; do
                [[ "$line" == "$special_line" ]] && remove=true
            done
            [[ "$remove" == true ]] || preserved_lines+=("$line")
        else
            current_globs+=("$line")
        fi
    done < "$filepath"

    mapfile_from_command current_instructions expand_instruction_wildcards "${current_globs[@]}"
    for pattern in "${active_patterns[@]}"; do
        for instruction in "${current_instructions[@]}"; do
            # Use Bash glob semantics, matching the instruction patterns used
            # elsewhere. Treat regex metacharacters in instruction names as
            # literals; the GUI sends exact names when removing one item.
            [[ "$instruction" == $pattern ]] && matched+=("$instruction")
        done
    done
    for instruction in "${current_instructions[@]}"; do
        local skip=false
        for match in "${matched[@]}"; do
            [[ "$instruction" == "$match" ]] && skip=true
        done
        [[ "$skip" == true ]] || remaining+=("$instruction")
    done
    {
        printf '%s\n' "${remaining[@]}"
        printf '%s\n' "${preserved_lines[@]}"
    } > "$filepath"
}

instruction_usage() {
    cat <<EOF
USAGE

  maia instruction [OPTIONS] <command> [<args>...]
     Manage instruction access and loaded context
  maia instruction [--type <type>] --scope
     Show the effective scope for the selected instruction definitions

COMMANDS

  list
      List discovered instructions. '*': allowed; 'E': loaded but not allowed
      (therefore not sent to the model). Use show or --type memory to inspect in memory list.

  view [--expand]
      View patterns in the selected definition (allow by default).

  append|allow <instructionname>...
      Add instruction(s) to the allow list. Wildcards supported.
      Use --remember to also remember the added instructions.

  remember|add <instructionname>...
      Remember instruction(s). They must also be allowed.

  forget <instructionname>...
      Remove instruction(s) from memory.

  disable <instructionname>...
      Remove exact entries from the allow list.

  replace <instructionname>...
      Replace the selected definition with specified patterns.

  change <existing-line> <new-line>
      Replace one exact pattern in the selected definition.

  clear
      Clear the instructions list.

  delete
      Remove the instruction list.

OPTIONS

  --scope <scope>
      Specify the scope to operate on. Valid: session, workspace, home, user, system, extra.

  --type allow|memory
      Select which definition to view or edit. The default is allow.
      'memory' is also accepted as 'context'.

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

  Allow controls which instruction names and descriptions may be exposed to the model.
  Memory controls which allowed instruction contents are included. An instruction
  must be allowed before it can be remembered, explicitly or automatically.

EOF
    exit 0
}

handle_instruction_command() {
    [[ "${1:-}" =~ ^-h|--help$ ]] && instruction_usage
    [[ "${2:-}" =~ ^-h|--help$ ]] && instruction_usage

    local scope="" scopearg="" type="allow" prompt_type="instructionset"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                instruction_usage
                ;;
            --scope)
                shift
                scope="${1:-}"
                shift || true
                scopearg=yes
                ;;
            --type)
                shift
                type="${1:-}"
                shift || true
                ;;
            *)
                break
                ;;
        esac
    done

    case "$type" in
        allow)
            prompt_type="instructionset"
            ;;
        memory|context)
            type="memory"
            prompt_type="instructionsetcontext"
            ;;
        *)
            die "Unknown instruction type '$type'. Use allow or memory."
            ;;
    esac

    local subcmd="${1:-}"
    shift || true
    if [[ "$subcmd" == "remember" || "$subcmd" == "add" || "$subcmd" == "forget" ]]; then
        if [[ "$type" == allow ]]; then
            type="memory"
            prompt_type="instructionsetcontext"
        fi
    fi

    determine_implicit_scope "$prompt_type"
    # When memory is the selected operation but has no definition at any
    # scope yet, colocate the new memory with the effective allow definition.
    if [[ "$type" == memory && "$implicit_scope" == default ]]; then
        determine_implicit_scope "instructionset"
    fi
    if [[ "$scopearg" == yes && -z "$scope" ]]; then
        echo "$implicit_scope"
        return
    fi
    case "$subcmd" in
        list)
            # An explicit scope asks for that scope's effective inherited view.
            # Otherwise default to the active instruction-definition scope.
            if [[ "$scopearg" != yes ]]; then
                scope="$implicit_scope"
            fi
            ;;
        edit)
            if [[ -z "$scope" && "$implicit_scope" != default && "$implicit_scope" != system ]]; then
                scope="$implicit_scope"
            fi
            ;;
    esac
    [[ -n "$scope" ]] || scope=session

    validate_scope "$scope"
    load_settings "$scope"
    local instructionset_file="${SCOPE_DIR[$scope]}/instructionset.txt"
    local instructionset_context_file="${SCOPE_DIR[$scope]}/instructionsetcontext.txt"
    local filepath="$instructionset_file"
    [[ "$type" == memory ]] && filepath="$instructionset_context_file"

    init_instruction_search_dirs

    case "$subcmd" in
        append|allow|replace|remember|add|forget|disable|change|edit)
            mkdir -p "${SCOPE_DIR[$scope]}"
            copy_over "$scope" "$prompt_type" "$filepath"
            if [[ "$type" == allow ]]; then
                copy_over "$scope" "instructionsetcontext" "$instructionset_context_file"
            fi
            ;;
        clear)
            mkdir -p "${SCOPE_DIR[$scope]}"
            ;;
    esac

    local -a remember=()
    if [[ "$subcmd" == allow || "$subcmd" == append ]]; then
        if [[ "${1:-}" == --remember || "${1:-}" == --load ]]; then
            [[ "$type" == allow ]] || die "--remember can only be used with --type allow."
            shift
            remember=("$@")
        fi
        [[ "$subcmd" == allow ]] && subcmd=append
    fi

    case "$subcmd" in
        list)
            local effective_allow="$(file_for_scope "$scope" "instructionset.txt")"
            local effective_memory="$(file_for_scope "$scope" "instructionsetcontext.txt")"
            list_instructions "$scope" "$effective_allow" "$effective_memory"
            ;;
        view|"")
            if [[ "${1:-}" == --expand ]]; then
                mapfile_from_command patterns prompt_for_scope "$scope" "$prompt_type"
                expand_instruction_wildcards "${patterns[@]}" | sort -u
            else
                prompt_for_scope "$scope" "$prompt_type"
            fi
            ;;
        show)
            echo "Allowed instruction patterns:"
            echo "-----------------------------"
            prompt_for_scope "$scope" "instructionset"
            echo
            echo "Loaded instruction patterns:"
            echo "-----------------------------"
            prompt_for_scope "$scope" "instructionsetcontext"
            ;;
        change)
            [[ $# -eq 2 ]] || die "Usage: maia instruction change <instructionpattern> <replacement>"
            if [[ "$type" == memory ]]; then
                validate_instruction_memory_patterns "$(file_for_scope "$scope" "instructionset.txt")" "$2"
            fi
            change_instruction_pattern "$filepath" "$1" "$2"
            normalize_instruction_memory "$(file_for_scope "$scope" "instructionset.txt")" "$instructionset_context_file"
            ;;
        append|replace|edit|clear|clearnonotice)
            [[ "$subcmd" == clear ]] && mkdir -p "${SCOPE_DIR[$scope]}"
            if [[ "$type" == memory && ( "$subcmd" == append || "$subcmd" == replace ) ]]; then
                validate_instruction_memory_patterns "$(file_for_scope "$scope" "instructionset.txt")" "$@"
            fi
            handle_text_file_command "$filepath" "$subcmd" "$@"
            deduplicate_files "$filepath"
            if [[ "$type" == allow ]]; then
                normalize_instruction_memory "$instructionset_file" "$instructionset_context_file"
            else
                normalize_instruction_memory "$(file_for_scope "$scope" "instructionset.txt")" "$instructionset_context_file"
            fi
            ;;
        delete)
            handle_text_file_command "$filepath" delete "$@"
            return
            ;;
        disable)
            [[ "$type" == allow ]] || die "disable requires --type allow."
            remove_instruction_patterns "$filepath" "$@"
            normalize_instruction_memory "$instructionset_file" "$instructionset_context_file"
            ;;
        remember|add)
            [[ "$#" -gt 0 ]] || die "Usage: maia instruction remember|add <instructionname>..."
            validate_instruction_memory_patterns "$(file_for_scope "$scope" "instructionset.txt")" "$@"
            handle_text_file_command "$instructionset_context_file" append "$@"
            deduplicate_files "$instructionset_context_file"
            normalize_instruction_memory "$(file_for_scope "$scope" "instructionset.txt")" "$instructionset_context_file"
            ;;
        forget)
            remove_instruction_patterns "$instructionset_context_file" "$@"
            normalize_instruction_memory "$(file_for_scope "$scope" "instructionset.txt")" "$instructionset_context_file"
            ;;
        *)
            die "Unknown instruction subcommand: $subcmd"
            ;;
    esac

    if [[ ${#remember[@]} -gt 0 ]]; then
        validate_instruction_memory_patterns "$instructionset_file" "${remember[@]}"
        copy_over "$scope" "instructionsetcontext" "$instructionset_context_file"
        handle_text_file_command "$instructionset_context_file" append "${remember[@]}"
        deduplicate_files "$instructionset_context_file"
        normalize_instruction_memory "$instructionset_file" "$instructionset_context_file"
    fi
}
