#!/bin/bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

# Match command/argv calls against the compiled cache prepared by maia approve.
# This runtime helper reads no source approval or definition files. The cache
# contains concrete :exec rules; ordinary variable-length slots are terminal,
# while path slots stop at the next option-like argument unless -- was matched.
# Usage: exec_approval_decision <decision-variable> <approved-args-array> <command> [argument ...]
# The output variables receive the decision and normalized argv.

_EXEC_APPROVAL_RULES_LOADED=false
_EXEC_SECTION_SIGN=$'\u00a7'
declare -a _EXEC_RULE_COMMANDS=() _EXEC_RULE_COUNTS=() _EXEC_RULE_POLICIES=() _EXEC_RULE_COMMAND_RECURSIVE=() _EXEC_RULE_COMMAND_DEPTH=() _EXEC_RULE_HAS_RECURSIVE_MARKERS=()
declare -A _EXEC_RULE_TYPES=() _EXEC_RULE_VALUES=() _EXEC_RULE_FILE_MODES=() _EXEC_RULE_FILE_MINIMUMS=() _EXEC_RULE_FILE_EXPANDS=() _EXEC_RULE_ASSUME_DEPTH=() _EXEC_RULE_DIRECTIVE_E=() _EXEC_RULE_DIRECTIVE_A=() _EXEC_RULE_DIRECTIVE_R=() _EXEC_RULE_DIRECTIVE_DEPTH=()
declare -A _EXEC_RULE_GROUP_COUNTS=() _EXEC_RULE_GROUP_ITEMS=() _EXEC_RULE_GROUP_VALUE_PATTERNS=()
declare -A _EXEC_RULE_GROUP_RECURSIVE=() _EXEC_RULE_ENSURE_RECURSIVE=() _EXEC_RULE_GROUP_FILE_MODES=() _EXEC_RULE_GROUP_FILE_MINIMUMS=() _EXEC_RULE_GROUP_VALUE_FILE_MODES=() _EXEC_RULE_GROUP_VALUE_FILE_MINIMUMS=() _EXEC_RULE_GROUP_VALUE_IS_COUNT=()
declare -a _EXEC_MATCHED_ARGS=() _EXEC_MATCHED_PATH_FLAGS=() _EXEC_MATCHED_FILE_MODES=() _EXEC_MATCHED_FILE_MINIMUMS=() _EXEC_MATCHED_FILE_GROUPS=() _EXEC_MATCHED_OPTION_IDS=() _EXEC_MATCHED_OPTION_VALUES=() _EXEC_OUTPUT_OPTION_IDS=() _EXEC_OUTPUT_OPTION_VALUES=() _EXEC_EXPANDED_PATHS=()
_EXEC_EXPANDED_FILTERED_COUNT=0
_EXEC_OUTPUT_OPTION_ID=""
_EXEC_OUTPUT_IS_OPTION_VALUE=false
_EXEC_MATCHED_RECURSIVE=false
_EXEC_MATCHED_RECURSIVE_DEPTH=0
_EXEC_OPTION_RECURSIVE=false
_exec_match_pattern() {
    local pattern="$1" value="$2" regex
    if [[ "$pattern" == /*/ && ${#pattern} -ge 2 ]]; then
        regex="${pattern:1:${#pattern}-2}"
        if [[ "$value" =~ ^(${regex})$ ]]; then
            return 0
        fi
        # An invalid regular expression is a non-match. Approval checks should
        # not fail merely because a cached rule contains an unusable pattern.
        return 1
    fi
    if [[ "$value" == $pattern ]]; then
        return 0
    fi
    return 1
}

_exec_parse_file_mode() {
    local input="$1" pattern_name="$2" mode_name="$3" minimum_name="$4"
    local -n pattern_ref="$pattern_name" mode_ref="$mode_name" minimum_ref="$minimum_name"
    pattern_ref="$input"
    mode_ref=none
    minimum_ref=0
    if [[ "$input" =~ ^(.*):(s|f|[0-9]+)$ ]]; then
        pattern_ref="${BASH_REMATCH[1]}"
        case "${BASH_REMATCH[2]}" in
            s)
                mode_ref=strict
                ;;
            f)
                mode_ref=filter
                minimum_ref=1
                ;;
            *)
                mode_ref=filter
                minimum_ref="${BASH_REMATCH[2]}"
                ;;
        esac
    fi
}

_exec_parse_modifiers() {
    local input="$1" ensure_name="$2" assume_name="$3" recursive_name="$4" depth_name="$5"
    local -n ensure_ref="$ensure_name" assume_ref="$assume_name" recursive_ref="$recursive_name" depth_ref="$depth_name"
    local index=0 char digits
    ensure_ref=false
    assume_ref=false
    recursive_ref=false
    depth_ref=unlimited
    while (( index < ${#input} )); do
        char="${input:index:1}"
        case "$char" in
            E)
                [[ "$ensure_ref" == false ]] || return 1
                ensure_ref=true
                index=$((index + 1))
                ;;
            A)
                [[ "$assume_ref" == false ]] || return 1
                assume_ref=true
                index=$((index + 1))
                ;;
            R)
                [[ "$recursive_ref" == false ]] || return 1
                recursive_ref=true
                index=$((index + 1))
                digits=""
                while (( index < ${#input} )) && [[ "${input:index:1}" =~ [0-9] ]]; do
                    digits+="${input:index:1}"
                    index=$((index + 1))
                done
                if [[ -n "$digits" ]]; then
                    depth_ref="$digits"
                fi
                ;;
            *)
                return 1
                ;;
        esac
    done
    [[ "$ensure_ref" == true || "$assume_ref" == true || "$recursive_ref" == true ]]
}

_exec_note_recursive() {
    local depth="$1"
    _EXEC_MATCHED_RECURSIVE=true
    if [[ "${_EXEC_MATCHED_RECURSIVE_DEPTH:-0}" == unlimited || "$depth" == unlimited ]]; then
        _EXEC_MATCHED_RECURSIVE_DEPTH=unlimited
    elif (( depth > _EXEC_MATCHED_RECURSIVE_DEPTH )); then
        _EXEC_MATCHED_RECURSIVE_DEPTH="$depth"
    fi
}

_exec_valid_pattern() {
    local pattern="$1" regex status
    if [[ "$pattern" == /*/ && ${#pattern} -ge 2 ]]; then
        regex="${pattern:1:${#pattern}-2}"
        if [[ "" =~ ^(${regex})$ ]]; then
            return 0
        else
            status=$?
            if (( status == 2 )); then
                return 1
            fi
            return 0
        fi
    fi
    return 0
}

_exec_option_group_parse() {
    local input="$1" optional_name="$2" ensure_name="$3" value_name="$4" recursive_name="$5" ensure_recursive_name="$6" value_mode_name="$7" value_minimum_name="$8" value_is_count_name="$9"
    local -n optional_ref="$optional_name" ensure_ref="$ensure_name" value_ref="$value_name"
    local -n recursive_ref="$recursive_name" ensure_recursive_ref="$ensure_recursive_name"
    local -n value_mode_ref="$value_mode_name" value_minimum_ref="$value_minimum_name" value_is_count_ref="$value_is_count_name"
    local index=0 length=${#input} start char content item last_optional_index=-1 modifier parsed_item parsed_mode parsed_minimum directive_e directive_a directive_r directive_depth
    local -a directive_items=()
    optional_ref=()
    ensure_ref=()
    value_ref=()
    recursive_ref=()
    ensure_recursive_ref=()
    value_mode_ref=()
    value_minimum_ref=()
    value_is_count_ref=()

    while (( index < length )); do
        char="${input:index:1}"
        if [[ "$char" =~ [[:space:]] ]]; then
            index=$((index + 1))
            continue
        fi
        if [[ "$char" == '}' ]]; then
            return 1
        fi
        if [[ "$char" == '{' ]]; then
            start=$((index + 1))
            index=$((index + 1))
            while (( index < length )) && [[ "${input:index:1}" != '}' ]]; do
                [[ "${input:index:1}" == '{' ]] && return 1
                index=$((index + 1))
            done
            (( index < length )) || return 1
            content="${input:start:index-start}"
            index=$((index + 1))
            content="${content#${content%%[![:space:]]*}}"
            [[ -n "$content" ]] || return 1
            directive_items=()
            read -r -a directive_items <<< "$content"
            ((${#directive_items[@]} > 0)) || return 1
            _exec_parse_modifiers "${directive_items[0]}" directive_e directive_a directive_r directive_depth || return 1
            modifier="${directive_items[0]}"
            directive_items=("${directive_items[@]:1}")
            ((${#directive_items[@]} > 0)) || return 1
            for item in "${directive_items[@]}"; do
                [[ "$item" == -* && "$item" != '-' && "$item" != /*/ ]] || return 1
                if [[ "$directive_r" == true ]]; then
                    optional_ref+=("$item")
                    value_ref+=("")
                    recursive_ref+=("$directive_depth")
                    last_optional_index=$((${#optional_ref[@]} - 1))
                fi
                if [[ "$directive_e" == true ]]; then
                    ensure_ref+=("$item")
                    if [[ "$directive_r" == true ]]; then
                        ensure_recursive_ref+=("$directive_depth")
                    else
                        ensure_recursive_ref+=(false)
                    fi
                fi
            done
            continue
        fi
        start=$index
        while (( index < length )); do
            char="${input:index:1}"
            [[ "$char" =~ [[:space:]] || "$char" == '{' || "$char" == '}' ]] && break
            index=$((index + 1))
        done
        item="${input:start:index-start}"
        [[ -n "$item" ]] || return 1
        if [[ "$item" == -* || "$item" == '!'* ]]; then
            optional_ref+=("$item")
            value_ref+=("")
            recursive_ref+=(false)
            last_optional_index=$((${#optional_ref[@]} - 1))
        else
            # A non-option pattern immediately after an option binds as that
            # option's required value pattern; it is not a free-standing item.
            (( last_optional_index >= 0 )) || return 1
            [[ "${optional_ref[last_optional_index]}" == -* && "${optional_ref[last_optional_index]}" != '--' ]] || return 1
            [[ -z "${value_ref[last_optional_index]}" ]] || return 1
            _exec_parse_file_mode "$item" parsed_item parsed_mode parsed_minimum
            if [[ "$parsed_item" =~ ^${_EXEC_SECTION_SIGN}1$ ]]; then
                value_ref[last_optional_index]='*'
                value_mode_ref[last_optional_index]="$parsed_mode"
                value_minimum_ref[last_optional_index]="$parsed_minimum"
                value_is_count_ref[last_optional_index]=true
            else
                _exec_valid_pattern "$parsed_item" || return 1
                value_ref[last_optional_index]="$parsed_item"
                value_mode_ref[last_optional_index]="$parsed_mode"
                value_minimum_ref[last_optional_index]="$parsed_minimum"
                value_is_count_ref[last_optional_index]=false
            fi
            last_optional_index=-1
        fi
    done
    return 0
}

_exec_output_add() {
    local args_name="$1" paths_name="$2" modes_name="$3" minimums_name="$4" groups_name="$5"
    local value="$6" expands="$7" mode="$8" minimum="$9" group="${10}"
    local -n args_ref="$args_name" paths_ref="$paths_name" modes_ref="$modes_name" minimums_ref="$minimums_name" groups_ref="$groups_name"
    args_ref+=("$value")
    paths_ref+=("$expands")
    modes_ref+=("$mode")
    minimums_ref+=("$minimum")
    groups_ref+=("$group")
    _EXEC_OUTPUT_OPTION_IDS+=("$_EXEC_OUTPUT_OPTION_ID")
    _EXEC_OUTPUT_OPTION_VALUES+=("$_EXEC_OUTPUT_IS_OPTION_VALUE")
    _EXEC_OUTPUT_OPTION_ID=""
    _EXEC_OUTPUT_IS_OPTION_VALUE=false
}

_exec_option_supplies_literal() {
    local option="$1" value="$2" index
    [[ "$option" == "$value" ]] && return 0
    if [[ "$option" =~ ^-[[:alnum:]]$ && "$value" == -?* && "$value" != --* ]]; then
        for ((index=1; index<${#value}; index++)); do
            [[ "${value:index:1}" == "${option:1:1}" ]] && return 0
        done
    fi
    return 1
}

_exec_compile_rule() {
    local rule="$1" body raw suffix close="" collecting="" rule_policy=allow
    local index item item_index key rule_index ensure_index token command_pattern command_recursive command_depth modifier parsed_token parsed_mode parsed_minimum group_content recursive_markers directive_e directive_a directive_r directive_depth
    local -a raw_tokens=() tokens=() token_types=() token_values=() token_file_modes=() token_file_minimums=() token_file_expands=()
    local -a group_items=() ensure_items=() group_value_patterns=() group_recursive=() ensure_recursive=() group_value_modes=() group_value_minimums=() group_value_is_count=()

    approval_rule_split_suffix "$rule" body suffix || return 1
    case "$suffix" in
        exec) ;;
        deny) rule_policy=deny ;;
        propose) rule_policy=propose ;;
        *) return 1 ;;
    esac
    read -r -a raw_tokens <<< "$body"
    if ((${#raw_tokens[@]} == 0)); then
        return 1
    fi

    # Keep whitespace-separated contents of {...} and [...] as one rule token.
    for raw in "${raw_tokens[@]}"; do
        if [[ -n "$collecting" ]]; then
            collecting+=" $raw"
            if [[ "$close" == '}' ]]; then
                if [[ "$raw" == *\} || "$raw" == *\}:* ]]; then
                    tokens+=("$collecting")
                    collecting=""
                    close=""
                fi
            elif [[ "$raw" == *"$close" ]]; then
                tokens+=("$collecting")
                collecting=""
                close=""
            fi
        elif [[ "$raw" == \[* ]]; then
            if [[ "$raw" == *\] ]]; then
                tokens+=("$raw")
            else
                collecting="$raw"
                close=']'
            fi
        elif [[ "$raw" == \{* ]]; then
            if [[ "$raw" == *\} || "$raw" == *\}:* ]]; then
                tokens+=("$raw")
            else
                collecting="$raw"
                close='}'
            fi
        else
            tokens+=("$raw")
        fi
    done
    if [[ -n "$collecting" ]] || ((${#tokens[@]} == 0)); then
        return 1
    fi
    command_pattern="${tokens[0]}"
    command_recursive=false
    command_depth=0
    if [[ "$command_pattern" == \{*\} ]]; then
        group_items=()
        read -r -a group_items <<< "${command_pattern:1:${#command_pattern}-2}"
        if ((${#group_items[@]} != 2)); then
            return 1
        fi
        _exec_parse_modifiers "${group_items[0]}" directive_e directive_a directive_r directive_depth || return 1
        [[ "$directive_r" == true ]] || return 1
        command_pattern="${group_items[1]}"
        command_recursive=true
        command_depth="$directive_depth"
    fi
    if ! _exec_valid_pattern "$command_pattern"; then
        return 1
    fi

    # Compile tokens to typed elements in temporary arrays. Reject malformed
    # rules before publishing anything to the live matcher.
    for ((index=1; index<${#tokens[@]}; index++)); do
        token="${tokens[index]}"
        if [[ "$token" == \[*\] ]]; then
            token_types+=(group)
            token_values+=("")
            token_file_modes+=(none)
            token_file_minimums+=(0)
            token_file_expands+=(false)
            group_items=() ensure_items=() group_value_patterns=() group_recursive=() ensure_recursive=() group_value_modes=() group_value_minimums=()
            if ! _exec_option_group_parse "${token:1:${#token}-2}" group_items ensure_items group_value_patterns group_recursive ensure_recursive group_value_modes group_value_minimums group_value_is_count; then
                printf '[DEBUG] Invalid exec option group: %s\n' "$token" >&2
                return 1
            fi
            for item in "${group_items[@]}"; do
                if [[ "$item" == '!'* ]]; then
                    item="${item#!}"
                fi
                if [[ -z "$item" ]] || ! _exec_valid_pattern "$item"; then
                    return 1
                fi
            done
            continue
        elif [[ "$token" == \{*\}:* || "$token" == \{*\} ]]; then
            group_content="${token#\{}"
            group_content="${group_content%%\}*}"
            group_items=()
            read -r -a group_items <<< "$group_content"
            ((${#group_items[@]} > 1)) || return 1
            _exec_parse_modifiers "${group_items[0]}" directive_e directive_a directive_r directive_depth || return 1
            group_items=("${group_items[@]:1}")
            if [[ "$token" == *\}:* ]]; then
                _exec_parse_file_mode "x:${token##*:}" parsed_token parsed_mode parsed_minimum
            else
                parsed_mode=none
                parsed_minimum=0
            fi
            for item in "${group_items[@]}"; do
                _exec_valid_pattern "$item" || return 1
            done
            token_types+=(directive)
            token_values+=("${group_items[*]}")
            token_file_modes+=("$parsed_mode")
            token_file_minimums+=("$parsed_minimum")
            token_file_expands+=(false)
            continue
        else
            _exec_parse_file_mode "$token" parsed_token parsed_mode parsed_minimum
            token="$parsed_token"
        fi
        if [[ "$token" =~ ^${_EXEC_SECTION_SIGN}([0-9]+)$ ]]; then
            token_types+=(count)
            token_values+=("${BASH_REMATCH[1]}")
            token_file_modes+=("$parsed_mode")
            token_file_minimums+=("$parsed_minimum")
            token_file_expands+=(false)
            if ((${#BASH_REMATCH[1]} > 6)); then
                return 1
            fi
        elif [[ "$token" == "${_EXEC_SECTION_SIGN}*" || "$token" == "${_EXEC_SECTION_SIGN}+" ]]; then
            token_types+=(rest)
            token_values+=("$token")
            token_file_modes+=("$parsed_mode")
            token_file_minimums+=("$parsed_minimum")
            token_file_expands+=(false)
        elif [[ "$token" =~ ^%([0-9]+)$ ]]; then
            token_types+=(pathcount)
            token_values+=("${BASH_REMATCH[1]}")
            token_file_modes+=("$parsed_mode")
            token_file_minimums+=("$parsed_minimum")
            token_file_expands+=(true)
            if ((${#BASH_REMATCH[1]} > 6)); then
                return 1
            fi
        elif [[ "$token" == '%*' || "$token" == '%+' ]]; then
            token_types+=(pathrest)
            token_values+=("$token")
            token_file_modes+=("$parsed_mode")
            token_file_minimums+=("$parsed_minimum")
            token_file_expands+=(true)
        else
            if ! _exec_valid_pattern "$token"; then
                return 1
            fi
            token_types+=(string)
            token_values+=("$token")
            token_file_modes+=("$parsed_mode")
            token_file_minimums+=("$parsed_minimum")
            token_file_expands+=(false)
        fi
    done

    # Publish only a complete compiled rule.
    rule_index=${#_EXEC_RULE_COMMANDS[@]}
    _EXEC_RULE_COMMANDS+=("$command_pattern")
    _EXEC_RULE_COMMAND_RECURSIVE+=("$command_recursive")
    _EXEC_RULE_COMMAND_DEPTH+=("$command_depth")
    recursive_markers="$command_recursive"
    _EXEC_RULE_COUNTS+=("${#token_types[@]}")
    _EXEC_RULE_POLICIES+=("$rule_policy")
    for ((index=0; index<${#token_types[@]}; index++)); do
        key="$rule_index,$index"
        _EXEC_RULE_TYPES["$key"]="${token_types[index]}"
        _EXEC_RULE_VALUES["$key"]="${token_values[index]}"
        _EXEC_RULE_FILE_MODES["$key"]="${token_file_modes[index]}"
        _EXEC_RULE_FILE_MINIMUMS["$key"]="${token_file_minimums[index]}"
        _EXEC_RULE_FILE_EXPANDS["$key"]="${token_file_expands[index]}"
        if [[ "${token_types[index]}" == group ]]; then
            group_items=() ensure_items=() group_value_patterns=() group_recursive=() ensure_recursive=() group_value_modes=() group_value_minimums=()
            if ! _exec_option_group_parse "${tokens[index+1]:1:${#tokens[index+1]}-2}" group_items ensure_items group_value_patterns group_recursive ensure_recursive group_value_modes group_value_minimums group_value_is_count; then
                printf '[DEBUG] Invalid exec option group during rule publication: %s\n' "${tokens[index+1]}" >&2
                return 1
            fi
            _EXEC_RULE_GROUP_COUNTS["$key"]="${#group_items[@]}"
            for ((item_index=0; item_index<${#group_items[@]}; item_index++)); do
                _EXEC_RULE_GROUP_ITEMS["$key,$item_index"]="${group_items[item_index]}"
                _EXEC_RULE_GROUP_RECURSIVE["$key,$item_index"]="${group_recursive[item_index]:-false}"
                if [[ -n "${group_value_patterns[item_index]:-}" ]]; then
                    _EXEC_RULE_GROUP_VALUE_PATTERNS["$key,$item_index"]="${group_value_patterns[item_index]}"
                    _EXEC_RULE_GROUP_VALUE_FILE_MODES["$key,$item_index"]="${group_value_modes[item_index]:-none}"
                    _EXEC_RULE_GROUP_VALUE_IS_COUNT["$key,$item_index"]="${group_value_is_count[item_index]:-false}"
                    _EXEC_RULE_GROUP_VALUE_FILE_MINIMUMS["$key,$item_index"]="${group_value_minimums[item_index]:-0}"
                fi
            done
            _EXEC_RULE_ENSURE_COUNTS["$key"]="${#ensure_items[@]}"
            for ((item_index=0; item_index<${#ensure_items[@]}; item_index++)); do
                _EXEC_RULE_ENSURE_ITEMS["$key,$item_index"]="${ensure_items[item_index]}"
                _EXEC_RULE_ENSURE_RECURSIVE["$key,$item_index"]="${ensure_recursive[item_index]:-false}"
            done
        elif [[ "${token_types[index]}" == directive ]]; then
            group_items=()
            read -r -a group_items <<< "${tokens[index+1]:1:${#tokens[index+1]}-2}"
            _exec_parse_modifiers "${group_items[0]}" directive_e directive_a directive_r directive_depth || return 1
            _EXEC_RULE_DIRECTIVE_E["$key"]="$directive_e"
            _EXEC_RULE_DIRECTIVE_A["$key"]="$directive_a"
            _EXEC_RULE_DIRECTIVE_R["$key"]="$directive_r"
            _EXEC_RULE_DIRECTIVE_DEPTH["$key"]="$directive_depth"
        fi
    done
    for ((index=0; index<${#token_types[@]}; index++)); do
        key="$rule_index,$index"
        case "${token_types[index]}" in
            matchgroup) recursive_markers=true ;;
            directive)
                if [[ "${_EXEC_RULE_DIRECTIVE_R[$key]:-false}" == true ]]; then
                    recursive_markers=true
                fi
                ;;
            group)
                for ((item_index=0; item_index<${_EXEC_RULE_GROUP_COUNTS[$key]:-0}; item_index++)); do
                    if [[ "${_EXEC_RULE_GROUP_RECURSIVE[$key,$item_index]:-false}" != false ]]; then
                        recursive_markers=true
                    fi
                done
                for ((item_index=0; item_index<${_EXEC_RULE_ENSURE_COUNTS[$key]:-0}; item_index++)); do
                    if [[ "${_EXEC_RULE_ENSURE_RECURSIVE[$key,$item_index]:-false}" != false ]]; then
                        recursive_markers=true
                    fi
                done
                ;;
        esac
    done
    _EXEC_RULE_HAS_RECURSIVE_MARKERS+=("$recursive_markers")
    return 0
}

_exec_load_approval_rules() {
    if [[ "$_EXEC_APPROVAL_RULES_LOADED" == true ]]; then
        return 0
    fi

    # Execution only consumes the cache prepared by maia approve. It does not
    # inspect source approval/definition files or compile grants.
    local session_path cache_file rule
    session_path="$(resolve_session_path)"
    if [[ -z "$session_path" ]]; then
        return 1
    fi
    cache_file="$session_path/exec-approval.rules"
    if [[ -f "$cache_file" ]]; then
        while IFS= read -r rule || [[ -n "$rule" ]]; do
            approval_rule_parse_line "$rule" rule || continue
            _exec_compile_rule "$rule" || true
        done < "$cache_file" || return 1
    fi
    _EXEC_APPROVAL_RULES_LOADED=true
}

_exec_option_denied() {
    local rule_index="$1" token_index="$2" value="$3" key count item i j char status
    key="$rule_index,$token_index"
    count="${_EXEC_RULE_GROUP_COUNTS[$key]:-0}"
    for ((i=0; i<count; i++)); do
        item="${_EXEC_RULE_GROUP_ITEMS[$key,$i]}"
        if [[ "$item" != '!'* ]]; then
            continue
        fi
        item="${item#!}"
        if _exec_match_pattern "$item" "$value"; then
            return 0
        else
            status=$?
            if (( status == 2 )); then
                return 2
            fi
        fi
        # A denied single short flag also denies a cluster containing it.
        if [[ "$item" =~ ^-[[:alnum:]]$ && "$value" == -?* && "$value" != --* ]]; then
            for ((j=1; j<${#value}; j++)); do
                char="-${value:j:1}"
                if [[ "$item" == "$char" ]]; then
                    return 0
                fi
            done
        fi
    done
    return 1
}

_exec_option_allowed() {
    local rule_index="$1" token_index="$2" value="$3" next_value="${4:-}" next_present="${5:-false}"
    local key count item i j char found status ensure_count value_pattern
    key="$rule_index,$token_index"
    count="${_EXEC_RULE_GROUP_COUNTS[$key]:-0}"
    ensure_count="${_EXEC_RULE_ENSURE_COUNTS[$key]:-0}"
    _EXEC_OPTION_VALUE_PATTERN=""
    _EXEC_OPTION_VALUE_FILE_MODE=none
    _EXEC_OPTION_VALUE_FILE_MINIMUM=0
    _EXEC_OPTION_VALUE_FILE_GROUP=""
    _EXEC_OPTION_RECURSIVE=false

    for ((i=0; i<count; i++)); do
        item="${_EXEC_RULE_GROUP_ITEMS[$key,$i]}"
        if [[ "$item" == '!'* ]]; then
            continue
        fi
        if _exec_match_pattern "$item" "$value"; then
            value_pattern="${_EXEC_RULE_GROUP_VALUE_PATTERNS[$key,$i]:-}"
            if [[ -n "$value_pattern" ]]; then
                [[ "$next_present" == true ]] || return 1
                if [[ "${_EXEC_RULE_GROUP_VALUE_IS_COUNT[$key,$i]:-false}" == true ]] && _exec_is_option_like "$next_value"; then
                    return 1
                fi
                if ! _exec_match_pattern "$value_pattern" "$next_value"; then
                    status=$?
                    (( status == 2 )) && return 2
                    return 1
                fi
                _EXEC_OPTION_VALUE_PATTERN="$value_pattern"
                _EXEC_OPTION_VALUE_FILE_MODE="${_EXEC_RULE_GROUP_VALUE_FILE_MODES[$key,$i]:-none}"
                _EXEC_OPTION_VALUE_FILE_MINIMUM="${_EXEC_RULE_GROUP_VALUE_FILE_MINIMUMS[$key,$i]:-0}"
                _EXEC_OPTION_VALUE_FILE_GROUP="$token_index:$i"
            fi
            [[ "${_EXEC_RULE_GROUP_RECURSIVE[$key,$i]:-false}" != false ]] && _EXEC_OPTION_RECURSIVE="${_EXEC_RULE_GROUP_RECURSIVE[$key,$i]}"
            return 0
        else
            status=$?
            if (( status == 2 )); then
                return 2
            fi
        fi
    done

    # Ensured long options are matched as complete arguments.
    for ((i=0; i<ensure_count; i++)); do
        item="${_EXEC_RULE_ENSURE_ITEMS[$key,$i]}"
        if [[ "$item" == "$value" ]]; then
            [[ "${_EXEC_RULE_ENSURE_RECURSIVE[$key,$i]:-false}" != false ]] && _EXEC_OPTION_RECURSIVE="${_EXEC_RULE_ENSURE_RECURSIVE[$key,$i]}"
            return 0
        fi
    done

    # A short-option cluster is accepted only when every single-letter option
    # is explicitly allowed or ensured in this group. Long options are matched whole.
    if [[ "$value" != -?* || "$value" == --* ]]; then
        return 1
    fi
    for ((i=1; i<${#value}; i++)); do
        char="-${value:i:1}"
        found=false
        for ((j=0; j<count; j++)); do
            item="${_EXEC_RULE_GROUP_ITEMS[$key,$j]}"
            if [[ "$item" == "$char" ]]; then
                # Options with a separate required value must be supplied as
                # their own argv element, not embedded in a short-option cluster.
                [[ -z "${_EXEC_RULE_GROUP_VALUE_PATTERNS[$key,$j]:-}" ]] || return 1
                found=true
                [[ "${_EXEC_RULE_GROUP_RECURSIVE[$key,$j]:-false}" != false ]] && _EXEC_OPTION_RECURSIVE="${_EXEC_RULE_GROUP_RECURSIVE[$key,$j]}"
                break
            fi
        done
        if [[ "$found" != true ]]; then
            for ((j=0; j<ensure_count; j++)); do
                item="${_EXEC_RULE_ENSURE_ITEMS[$key,$j]}"
                if [[ "$item" == "$char" ]]; then
                    found=true
                    [[ "${_EXEC_RULE_ENSURE_RECURSIVE[$key,$j]:-false}" != false ]] && _EXEC_OPTION_RECURSIVE="${_EXEC_RULE_ENSURE_RECURSIVE[$key,$j]}"
                    break
                fi
            done
        fi
        if [[ "$found" != true ]]; then
            return 1
        fi
    done
    return 0
}

_exec_is_option_like() {
    if [[ "$1" == -?* && "$1" != '-' ]]; then
        return 0
    fi
    return 1
}

# Ordered deterministic matcher. An option group consumes consecutive allowed
# entries. A nonmatching argument is left for the next rule element. Path-rest
# slots stop at option-like arguments unless option termination has been matched.
_exec_rule_matches() {
    local rule_index="$1" command="$2" arg_index=0 token_index key type value count i status
    local dash_mode=false item option_count ensure_count ensure_index ensure_seen next_value next_present option_value_pattern
    local pattern_index matched_pattern option_id matched_file_mode matched_file_minimum
    shift 2
    local -a call_args=("$@") output_args=() output_paths=() output_file_modes=() output_file_minimums=() output_file_groups=() output_option_ids=() output_option_values=()
    local -A seen_ensures=()
    _EXEC_MATCHED_ARGS=()
    _EXEC_MATCHED_PATH_FLAGS=()
    _EXEC_MATCHED_FILE_MODES=()
    _EXEC_MATCHED_FILE_MINIMUMS=()
    _EXEC_MATCHED_FILE_GROUPS=()
    _EXEC_OUTPUT_OPTION_IDS=()
    _EXEC_OUTPUT_OPTION_VALUES=()
    _EXEC_OUTPUT_OPTION_ID=""
    _EXEC_OUTPUT_IS_OPTION_VALUE=false
    _EXEC_MATCHED_OPTION_IDS=()
    _EXEC_MATCHED_OPTION_VALUES=()
    _EXEC_MATCHED_RECURSIVE=false
    _EXEC_MATCHED_RECURSIVE_DEPTH=0

    if ! _exec_match_pattern "${_EXEC_RULE_COMMANDS[rule_index]}" "$command"; then
        return 1
    fi
    [[ "${_EXEC_RULE_COMMAND_RECURSIVE[rule_index]:-false}" == true ]] && _exec_note_recursive "${_EXEC_RULE_COMMAND_DEPTH[rule_index]:-unlimited}"

    for ((token_index=0; token_index<${_EXEC_RULE_COUNTS[rule_index]}; token_index++)); do
        key="$rule_index,$token_index"
        type="${_EXEC_RULE_TYPES[$key]}"
        value="${_EXEC_RULE_VALUES[$key]}"
        matched_file_mode="${_EXEC_RULE_FILE_MODES[$key]:-none}"
        matched_file_minimum="${_EXEC_RULE_FILE_MINIMUMS[$key]:-0}"
        case "$type" in
            inject)
                ensure_count="${_EXEC_RULE_ENSURE_COUNTS[$key]:-0}"
                for ((ensure_index=0; ensure_index<ensure_count; ensure_index++)); do
                    item="${_EXEC_RULE_ENSURE_ITEMS[$key,$ensure_index]}"
                    _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$item" false none 0 "$token_index"
                    [[ "${_EXEC_RULE_ENSURE_RECURSIVE[$key,$ensure_index]:-false}" != false ]] && _exec_note_recursive "${_EXEC_RULE_ENSURE_RECURSIVE[$key,$ensure_index]}"
                done
                ;;
            group)
                seen_ensures=()
                while (( arg_index < ${#call_args[@]} )); do
                    value="${call_args[arg_index]}"
                    if [[ "$dash_mode" == true ]]; then
                        break
                    fi
                    if _exec_option_denied "$rule_index" "$token_index" "$value"; then
                        return 1
                    else
                        status=$?
                        if (( status == 2 )); then
                            return 2
                        fi
                    fi
                    next_value=""
                    next_present=false
                    if (( arg_index + 1 < ${#call_args[@]} )); then
                        next_value="${call_args[arg_index+1]}"
                        next_present=true
                    fi
                    if _exec_option_allowed "$rule_index" "$token_index" "$value" "$next_value" "$next_present"; then
                        option_value_pattern="$_EXEC_OPTION_VALUE_PATTERN"
                        option_id="$token_index:$arg_index"
                        _EXEC_OUTPUT_OPTION_ID="$option_id"
                        _EXEC_OUTPUT_IS_OPTION_VALUE=false
                        _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$value" false none 0 "$token_index"
                        [[ "$_EXEC_OPTION_RECURSIVE" != false ]] && _exec_note_recursive "$_EXEC_OPTION_RECURSIVE"
                        ensure_count="${_EXEC_RULE_ENSURE_COUNTS[$key]:-0}"
                        for ((ensure_index=0; ensure_index<ensure_count; ensure_index++)); do
                            item="${_EXEC_RULE_ENSURE_ITEMS[$key,$ensure_index]}"
                            if _exec_option_supplies_literal "$item" "$value"; then
                                seen_ensures["$item"]=1
                            fi
                        done
                        arg_index=$((arg_index + 1))
                        if [[ -n "$option_value_pattern" ]]; then
                            _EXEC_OUTPUT_OPTION_ID="$option_id"
                            _EXEC_OUTPUT_IS_OPTION_VALUE=true
                            _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "${call_args[arg_index]}" false "$_EXEC_OPTION_VALUE_FILE_MODE" "$_EXEC_OPTION_VALUE_FILE_MINIMUM" "${_EXEC_OPTION_VALUE_FILE_GROUP:-$token_index}"
                            arg_index=$((arg_index + 1))
                        fi
                        if [[ "$value" == '--' ]]; then
                            dash_mode=true
                        fi
                    else
                        status=$?
                        if (( status == 2 )); then
                            return 2
                        fi
                        break
                    fi
                done
                ensure_count="${_EXEC_RULE_ENSURE_COUNTS[$key]:-0}"
                for ((ensure_index=0; ensure_index<ensure_count; ensure_index++)); do
                    item="${_EXEC_RULE_ENSURE_ITEMS[$key,$ensure_index]}"
                    if [[ ! -v seen_ensures["$item"] ]]; then
                        _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$item" false none 0 "$token_index"
                        [[ "${_EXEC_RULE_ENSURE_RECURSIVE[$key,$ensure_index]:-false}" != false ]] && _exec_note_recursive "${_EXEC_RULE_ENSURE_RECURSIVE[$key,$ensure_index]}"
                    fi
                done
                ;;
            count)
                count=$((10#${value}))
                if (( arg_index + count > ${#call_args[@]} )); then
                    return 1
                fi
                for ((i=0; i<count; i++)); do
                    value="${call_args[arg_index]}"
                    if [[ "$dash_mode" != true ]] && _exec_is_option_like "$value"; then
                        return 1
                    fi
                    _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$value" false "$matched_file_mode" "$matched_file_minimum" "$token_index"
                    arg_index=$((arg_index + 1))
                done
                ;;
            pathcount)
                count=$((10#${value}))
                if (( arg_index + count > ${#call_args[@]} )); then
                    return 1
                fi
                for ((i=0; i<count; i++)); do
                    value="${call_args[arg_index]}"
                    if [[ "$dash_mode" != true ]] && _exec_is_option_like "$value"; then
                        return 1
                    fi
                    _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$value" true "${_EXEC_RULE_FILE_MODES[$key]:-none}" "${_EXEC_RULE_FILE_MINIMUMS[$key]:-0}" "$token_index"
                    arg_index=$((arg_index + 1))
                done
                ;;
            rest|pathrest)
                count=0
                while (( arg_index < ${#call_args[@]} )); do
                    value="${call_args[arg_index]}"
                    if [[ "$dash_mode" != true ]] && _exec_is_option_like "$value"; then
                        break
                    fi
                    _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$value" "${_EXEC_RULE_FILE_EXPANDS[$key]:-false}" "${_EXEC_RULE_FILE_MODES[$key]:-none}" "${_EXEC_RULE_FILE_MINIMUMS[$key]:-0}" "$token_index"
                    arg_index=$((arg_index + 1))
                    count=$((count + 1))
                done
                if [[ "$value" == "${_EXEC_SECTION_SIGN}+" || "$value" == '%+' ]] && (( count < 1 )); then
                    return 1
                fi
                ;;
            assume)
                ;;
            directive)
                local directive_e="${_EXEC_RULE_DIRECTIVE_E[$key]:-false}"
                local directive_a="${_EXEC_RULE_DIRECTIVE_A[$key]:-false}"
                local directive_r="${_EXEC_RULE_DIRECTIVE_R[$key]:-false}"
                local directive_depth="${_EXEC_RULE_DIRECTIVE_DEPTH[$key]:-unlimited}"
                local -a directive_items=()
                read -r -a directive_items <<< "$value"
                if [[ "$directive_a" == true ]]; then
                    for item in "${directive_items[@]}"; do
                        [[ "$item" == -- ]] && dash_mode=true
                    done
                fi
                if [[ "$directive_e" == true ]]; then
                    for item in "${directive_items[@]}"; do
                        _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$item" false "$matched_file_mode" "$matched_file_minimum" "$token_index"
                        [[ "$directive_r" == true ]] && _exec_note_recursive "$directive_depth"
                    done
                elif [[ "$directive_a" != true && "$directive_r" == true ]]; then
                    if (( arg_index >= ${#call_args[@]} )); then
                        return 1
                    fi
                    value="${call_args[arg_index]}"
                    matched_pattern=false
                    for item in "${directive_items[@]}"; do
                        if _exec_match_pattern "$item" "$value"; then
                            matched_pattern=true
                            break
                        else
                            status=$?
                            (( status == 2 )) && return 2
                        fi
                    done
                    [[ "$matched_pattern" == true ]] || return 1
                    _exec_note_recursive "$directive_depth"
                    if [[ "$matched_file_mode" == none ]]; then
                        matched_file_mode=strict
                    fi
                    _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$value" false "$matched_file_mode" "$matched_file_minimum" "$token_index"
                    arg_index=$((arg_index + 1))
                fi
                ;;
            matchgroup)
                if (( arg_index >= ${#call_args[@]} )); then
                    return 1
                fi
                value="${call_args[arg_index]}"
                count="${_EXEC_RULE_GROUP_COUNTS[$key]:-0}"
                matched_pattern=false
                matched_file_mode=none
                matched_file_minimum=0
                for ((pattern_index=0; pattern_index<count; pattern_index++)); do
                    if _exec_match_pattern "${_EXEC_RULE_GROUP_ITEMS[$key,$pattern_index]}" "$value"; then
                        matched_pattern=true
                        matched_file_mode="${_EXEC_RULE_GROUP_FILE_MODES[$key,$pattern_index]:-none}"
                        matched_file_minimum="${_EXEC_RULE_GROUP_FILE_MINIMUMS[$key,$pattern_index]:-0}"
                        break
                    else
                        status=$?
                        (( status == 2 )) && return 2
                    fi
                done
                [[ "$matched_pattern" == true ]] || return 1
                _exec_note_recursive "${_EXEC_RULE_GROUP_RECURSIVE[$key,$pattern_index]:-unlimited}"
                _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$value" false "$matched_file_mode" "$matched_file_minimum" "$token_index"
                arg_index=$((arg_index + 1))
                if [[ "$value" == '--' ]]; then
                    dash_mode=true
                fi
                ;;
            string)
                if (( arg_index >= ${#call_args[@]} )); then
                    return 1
                fi
                value="${call_args[arg_index]}"
                if ! _exec_match_pattern "${_EXEC_RULE_VALUES[$key]}" "$value"; then
                    return 1
                fi
                _exec_output_add output_args output_paths output_file_modes output_file_minimums output_file_groups "$value" "${_EXEC_RULE_FILE_EXPANDS[$key]:-false}" "${_EXEC_RULE_FILE_MODES[$key]:-none}" "${_EXEC_RULE_FILE_MINIMUMS[$key]:-0}" "$token_index"
                arg_index=$((arg_index + 1))
                if [[ "$value" == '--' ]]; then
                    dash_mode=true
                fi
                ;;
            *)
                return 1
                ;;
        esac
    done

    if (( arg_index != ${#call_args[@]} )); then
        return 1
    fi
    _EXEC_MATCHED_ARGS=("${output_args[@]}")
    _EXEC_MATCHED_PATH_FLAGS=("${output_paths[@]}")
    _EXEC_MATCHED_FILE_MODES=("${output_file_modes[@]}")
    _EXEC_MATCHED_FILE_MINIMUMS=("${output_file_minimums[@]}")
    _EXEC_MATCHED_FILE_GROUPS=("${output_file_groups[@]}")
    _EXEC_MATCHED_OPTION_IDS=("${_EXEC_OUTPUT_OPTION_IDS[@]}")
    _EXEC_MATCHED_OPTION_VALUES=("${_EXEC_OUTPUT_OPTION_VALUES[@]}")
    return 0
}

# Expand or validate a rule-designated file argument with its declared mode.
_exec_expand_path_operand() {
    local value="$1" recursive="${2:-nonrecursive}" mode="${3:-none}" expand="${4:-true}"
    local literal=false match escaped next i workspace_root helper_output status
    local -a checked_paths=() check_options=(--minimum 0 --filtered-count _EXEC_EXPANDED_FILTERED_COUNT)
    _EXEC_EXPANDED_PATHS=()

    if ((${#value} >= 2)); then
        local first="${value:0:1}" last="${value: -1}"
        if [[ ( "$first" == '"' && "$last" == '"' ) || ( "$first" == "'" && "$last" == "'" ) ]]; then
            value="${value:1:${#value}-2}"
            literal=true
        fi
    fi
    if [[ "$literal" == false ]]; then
        escaped=""
        for ((i=0; i<${#value}; i++)); do
            next="${value:i:1}"
            if [[ "$next" == $'\\' ]] && (( i + 1 < ${#value} )); then
                match="${value:i+1:1}"
                case "$match" in
                    '*'|'?'|'['|']'|$'\\')
                        escaped+="$match"
                        literal=true
                        i=$((i + 1))
                        continue
                        ;;
                esac
            fi
            escaped+="$next"
        done
        value="$escaped"
    fi

    workspace_root="$(resolve_workspace_root)"
    [[ -n "$workspace_root" ]] || return 2
    if [[ "$recursive" != nonrecursive ]]; then
        check_options+=(--depth "$recursive")
    fi
    if [[ "$expand" != true || "$literal" == true ]]; then
        check_options+=(--no-expand)
    fi
    _EXEC_EXPANDED_FILTERED_COUNT=0
    if approval_file_expand_and_check_paths checked_paths "$workspace_root" "$mode" "${check_options[@]}" -- "$value"; then
        :
    else
        status=$?
        case "$status" in
            1|2|5)
                # A path that fails a rule's requirements makes that rule a
                # non-match; it does not make the approval check itself fail.
                return 1
                ;;
            4)
                # Preserve strict path denial separately from an ordinary
                # rule non-match so the caller can deny unless another rule allows.
                return 3
                ;;
            *)
                return 2
                ;;
        esac
    fi
    _EXEC_EXPANDED_PATHS=("${checked_paths[@]}")
    return 0
}

# Resolve allow, propose, or deny before running a command. Matching deny rules
# take precedence over propose rules, then executable grants, then the default.
# Return nonzero only when the approval check itself could not be completed.
exec_approval_decision() {
    local decision_name="$1" args_name="$2"
    local -n decision_ref="$decision_name" args_ref="$args_name"
    decision_ref=propose
    args_ref=()
    shift 2
    (($# > 0)) || return 0

    local command="$1" rule_index arg_index status policy candidate_unsafe candidate_recursive candidate_path_denied
    local token_index key type value mode minimum group expand recursive_mode workspace_root option_id checked_path path_accepted_count path_input_count filter_accepted_count filter_filtered_count assume_depth check_mode assumed_filtered assumed_accepted
    local candidate_default_root=false candidate_default_root_mode=strict candidate_default_root_minimum=1
    local assumption_active=false allowed_recursive=false allowed_recursive_depth=0
    shift
    local -a call_args=("$@") prepared=() prepared_option_ids=() filtered_prepared=() allowed_args=() checked_paths=() assumed_operands=()
    local -A group_minimums=() group_accepted=() group_filtered=() removed_option_ids=()
    local denied=false proposed=false matched_allow=false path_denied=false check_error=false allowed_default_root=false
    _exec_load_approval_rules || return 2

    for ((rule_index=0; rule_index<${#_EXEC_RULE_COMMANDS[@]}; rule_index++)); do
        if _exec_rule_matches "$rule_index" "$command" "${call_args[@]}"; then
            policy="${_EXEC_RULE_POLICIES[rule_index]:-allow}"
            prepared=()
            prepared_option_ids=()
            filtered_prepared=()
            group_minimums=() group_accepted=() group_filtered=() removed_option_ids=()
            candidate_unsafe=false
            candidate_path_denied=false
            candidate_default_root=false
            candidate_default_root_mode=strict
            candidate_default_root_minimum=1
            assumption_active=false
            candidate_recursive="$_EXEC_MATCHED_RECURSIVE"
            path_accepted_count=0
            path_input_count=0
            filter_accepted_count=0
            filter_filtered_count=0
            recursive_mode=nonrecursive
            [[ "$candidate_recursive" == true ]] && recursive_mode="$_EXEC_MATCHED_RECURSIVE_DEPTH"
            for ((arg_index=0; arg_index<${#_EXEC_MATCHED_ARGS[@]}; arg_index++)); do
                if [[ "${_EXEC_MATCHED_PATH_FLAGS[arg_index]:-false}" == true || "${_EXEC_MATCHED_FILE_MODES[arg_index]:-none}" != none ]]; then
                    path_input_count=$((path_input_count + 1))
                fi
            done

            for ((token_index=0; token_index<${_EXEC_RULE_COUNTS[rule_index]}; token_index++)); do
                key="$rule_index,$token_index"
                type="${_EXEC_RULE_TYPES[$key]}"
                value="${_EXEC_RULE_VALUES[$key]}"
                mode="${_EXEC_RULE_FILE_MODES[$key]:-none}"
                minimum="${_EXEC_RULE_FILE_MINIMUMS[$key]:-0}"
                if [[ "$mode" != none && "$type" != assume ]]; then
                    group_minimums["$token_index"]="$minimum"
                    group_accepted["$token_index"]=0
                    group_filtered["$token_index"]=0
                fi
                if [[ "$type" == pathcount && "$value" == 0 && "$mode" != none ]]; then
                    candidate_default_root=true
                    candidate_default_root_mode="$mode"
                    candidate_default_root_minimum="$minimum"
                    if [[ "$mode" == strict ]]; then
                        candidate_default_root_minimum=1
                    fi
                fi
            done

            for ((arg_index=0; arg_index<${#_EXEC_MATCHED_ARGS[@]}; arg_index++)); do
                mode="${_EXEC_MATCHED_FILE_MODES[arg_index]:-none}"
                minimum="${_EXEC_MATCHED_FILE_MINIMUMS[arg_index]:-0}"
                expand="${_EXEC_MATCHED_PATH_FLAGS[arg_index]:-false}"
                group="${_EXEC_MATCHED_FILE_GROUPS[arg_index]:-}"
                if [[ "$mode" != none ]]; then
                    group_minimums["$group"]="$minimum"
                    group_accepted["$group"]="${group_accepted[$group]:-0}"
                    group_filtered["$group"]="${group_filtered[$group]:-0}"
                fi

                if [[ "$expand" == true || "$mode" != none ]]; then
                    check_mode="$mode"
                    if [[ "$candidate_recursive" == true && "$expand" == true && "$check_mode" == none ]]; then
                        check_mode=strict
                    fi
                    if [[ "$expand" == false && "$candidate_recursive" == true && "$check_mode" == none && "${_EXEC_MATCHED_FILE_MODES[arg_index]:-none}" == strict ]]; then
                        check_mode=strict
                    fi
                    if _exec_expand_path_operand "${_EXEC_MATCHED_ARGS[arg_index]}" "$recursive_mode" "$check_mode" "$expand"; then
                        checked_paths=("${_EXEC_EXPANDED_PATHS[@]}")
                        if [[ "$mode" != none ]]; then
                            group_filtered["$group"]=$((${group_filtered[$group]:-0} + ${_EXEC_EXPANDED_FILTERED_COUNT:-0}))
                        fi
                        if [[ "$mode" == filter ]]; then
                            filter_filtered_count=$((filter_filtered_count + ${_EXEC_EXPANDED_FILTERED_COUNT:-0}))
                            filter_accepted_count=$((filter_accepted_count + ${#checked_paths[@]}))
                        fi
                        for checked_path in "${checked_paths[@]}"; do
                            prepared+=("$checked_path")
                            prepared_option_ids+=("${_EXEC_MATCHED_OPTION_IDS[arg_index]:-}")
                        done
                        if [[ "${_EXEC_MATCHED_PATH_FLAGS[arg_index]:-false}" == true || "$mode" != none ]]; then
                            path_accepted_count=$((path_accepted_count + ${#checked_paths[@]}))
                        fi
                        if ((${#checked_paths[@]} == 0)) && [[ "${_EXEC_MATCHED_OPTION_VALUES[arg_index]:-false}" == true ]]; then
                            option_id="${_EXEC_MATCHED_OPTION_IDS[arg_index]:-}"
                            removed_option_ids["$option_id"]=1
                        fi
                        if [[ "$mode" != none ]]; then
                            group_accepted["$group"]=$((${group_accepted["$group"]:-0} + ${#checked_paths[@]}))
                        fi
                    else
                        status=$?
                        candidate_unsafe=true
                        if (( status == 3 )); then
                            candidate_path_denied=true
                        elif (( status == 2 )); then
                            check_error=true
                        fi
                        break
                    fi
                else
                    prepared+=("${_EXEC_MATCHED_ARGS[arg_index]}")
                    prepared_option_ids+=("${_EXEC_MATCHED_OPTION_IDS[arg_index]:-}")
                    if [[ "${_EXEC_MATCHED_PATH_FLAGS[arg_index]:-false}" == true || "$mode" != none ]]; then
                        path_accepted_count=$((path_accepted_count + 1))
                    fi
                    if [[ "$mode" != none ]]; then
                        group_accepted["$group"]=$((${group_accepted["$group"]:-0} + 1))
                    fi
                fi
            done

            if (( filter_filtered_count > 0 && filter_accepted_count == 0 )); then
                candidate_unsafe=true
                candidate_path_denied=true
            fi

            if [[ "$candidate_unsafe" != true ]]; then
                for group in "${!group_minimums[@]}"; do
                    minimum="${group_minimums[$group]}"
                    if ((${group_accepted[$group]:-0} < minimum)); then
                        candidate_unsafe=true
                        break
                    fi
                done
            fi

            if [[ "$candidate_unsafe" != true ]]; then
                for ((token_index=0; token_index<${_EXEC_RULE_COUNTS[rule_index]}; token_index++)); do
                    key="$rule_index,$token_index"
                    if [[ "${_EXEC_RULE_TYPES[$key]}" != directive || "${_EXEC_RULE_DIRECTIVE_A[$key]:-false}" != true ]]; then
                        continue
                    fi
                    if (( path_input_count > 0 )) && [[ "${_EXEC_RULE_DIRECTIVE_E[$key]:-false}" != true ]]; then
                        continue
                    fi
                    assume_depth=false
                    if [[ "${_EXEC_RULE_DIRECTIVE_R[$key]:-false}" == true ]]; then
                        assume_depth="${_EXEC_RULE_DIRECTIVE_DEPTH[$key]:-unlimited}"
                        _exec_note_recursive "$assume_depth"
                        candidate_recursive=true
                        recursive_mode="$assume_depth"
                    fi
                    mode="${_EXEC_RULE_FILE_MODES[$key]:-none}"
                    if [[ "$mode" == none && ( "$assume_depth" != false || "$candidate_recursive" == true ) ]]; then
                        mode=strict
                    fi
                    [[ "$mode" != none ]] || continue
                    assumption_active=true
                    assumed_filtered=0
                    assumed_accepted=0
                    read -r -a assumed_operands <<< "${_EXEC_RULE_VALUES[$key]}"
                    for checked_path in "${assumed_operands[@]}"; do
                        if _exec_expand_path_operand "$checked_path" "$recursive_mode" "$mode" true; then
                            assumed_filtered=$((assumed_filtered + ${_EXEC_EXPANDED_FILTERED_COUNT:-0}))
                            assumed_accepted=$((assumed_accepted + ${#_EXEC_EXPANDED_PATHS[@]}))
                        else
                            status=$?
                            candidate_unsafe=true
                            if (( status == 3 )); then
                                candidate_path_denied=true
                            elif (( status == 2 )); then
                                check_error=true
                            fi
                            break 2
                        fi
                    done
                    if (( assumed_filtered > 0 && assumed_accepted == 0 )) && [[ "$mode" == filter ]]; then
                        candidate_unsafe=true
                        candidate_path_denied=true
                        break
                    fi
                    if (( assumed_accepted < ${_EXEC_RULE_FILE_MINIMUMS[$key]:-0} )); then
                        candidate_unsafe=true
                        break
                    fi
                done
            fi

            if [[ "$candidate_unsafe" != true && "$candidate_recursive" == true && "$path_accepted_count" -eq 0 && "$assumption_active" != true ]]; then
                candidate_default_root=true
                candidate_default_root_mode=strict
                candidate_default_root_minimum=1
            fi

            if [[ "$candidate_unsafe" != true && "$candidate_default_root" == true ]]; then
                local -a checked_roots=()
                local -a default_root_options=(--minimum 0 --filtered-count default_root_filtered_count --default-root .)
                local root_check_status default_root_filtered_count=0
                workspace_root="$(resolve_workspace_root)"
                if [[ -z "$workspace_root" ]]; then
                    check_error=true
                    candidate_unsafe=true
                else
                    if [[ "$candidate_recursive" == true ]]; then
                        default_root_options+=(--depth "$recursive_mode")
                    fi
                    if approval_file_expand_and_check_paths checked_roots "$workspace_root" "$candidate_default_root_mode" "${default_root_options[@]}"; then
                        if [[ "$candidate_default_root_mode" == filter ]] && (( default_root_filtered_count > 0 && ${#checked_roots[@]} == 0 )); then
                            candidate_unsafe=true
                            candidate_path_denied=true
                        elif ((${#checked_roots[@]} < candidate_default_root_minimum)); then
                            candidate_unsafe=true
                        fi
                    else
                        root_check_status=$?
                        case "$root_check_status" in
                            4)
                                candidate_unsafe=true
                                candidate_path_denied=true
                                ;;
                            1|2|5)
                                candidate_unsafe=true
                                ;;
                            *)
                                check_error=true
                                candidate_unsafe=true
                                ;;
                        esac
                    fi
                fi
            fi

            if [[ "$candidate_path_denied" == true ]]; then
                path_denied=true
            fi

            if [[ "$candidate_unsafe" != true ]]; then
                for ((arg_index=0; arg_index<${#prepared[@]}; arg_index++)); do
                    option_id="${prepared_option_ids[arg_index]:-}"
                    if [[ -n "$option_id" && -v removed_option_ids["$option_id"] ]]; then
                        continue
                    fi
                    filtered_prepared+=("${prepared[arg_index]}")
                done
                prepared=("${filtered_prepared[@]}")
            fi

            if [[ "$candidate_unsafe" != true ]]; then
                case "$policy" in
                    deny) denied=true ;;
                    propose) proposed=true ;;
                    allow)
                        if [[ "$matched_allow" == false ]]; then
                            allowed_args=("${prepared[@]}")
                            # A default recursive root was checked before this
                            # candidate was recorded as an allow match.
                            allowed_default_root=false
                            allowed_recursive="$candidate_recursive"
                            allowed_recursive_depth="$_EXEC_MATCHED_RECURSIVE_DEPTH"
                            matched_allow=true
                        fi
                        ;;
                esac
            fi
        else
            status=$?
            if (( status == 2 )); then
                check_error=true
            fi
        fi
    done

    if [[ "$check_error" == true ]]; then
        return 2
    elif [[ "$denied" == true ]]; then
        decision_ref=deny
    elif [[ "$path_denied" == true && "$matched_allow" != true ]]; then
        decision_ref=deny
    elif [[ "$proposed" == true && "$path_denied" != true ]]; then
        decision_ref=propose
    elif [[ "$matched_allow" == true ]]; then
        local root_check_failed=false
        if [[ "$allowed_default_root" == true ]]; then
            local -a checked_roots=()
            local root_check_status
            workspace_root="$(resolve_workspace_root)"
            [[ -n "$workspace_root" ]] || return 2
            local -a default_root_options=(--minimum 1 --default-root .)
            if [[ "$allowed_recursive" == true ]]; then
                default_root_options+=(--depth "$allowed_recursive_depth")
            fi
            if approval_file_expand_and_check_paths checked_roots "$workspace_root" strict "${default_root_options[@]}"; then
                :
            else
                root_check_status=$?
                case "$root_check_status" in
                    1|2|4|5) root_check_failed=true ;;
                    *) return 2 ;;
                esac
            fi
        fi
        if [[ "$root_check_failed" == true ]]; then
            policy="$(get_setting default_exec_policy)"
            case "$policy" in
                allow|propose|deny) decision_ref="$policy" ;;
                *) decision_ref=propose ;;
            esac
            if [[ "$decision_ref" == allow ]]; then
                args_ref=("${call_args[@]}")
            fi
        else
            args_ref=("${allowed_args[@]}")
            decision_ref=allow
        fi
    else
        policy="$(get_setting default_exec_policy)"
        case "$policy" in
            allow|propose|deny) decision_ref="$policy" ;;
            *) decision_ref=propose ;;
        esac
        if [[ "$decision_ref" == allow ]]; then
            args_ref=("${call_args[@]}")
        fi
    fi
    return 0
}


# Parse a limited-shell command line and expand its pathname patterns in one
# operation. Callers should use this instead of invoking the two stages
# separately.
# Usage: exec_parse_and_expand_command_line <output-array-name> <command-line> <basepath>
# Returns 2 if parsing or expansion fails. The output array is left unchanged
# on failure.
exec_parse_and_expand_command_line() {
    local output_name="$1"
    local command_line="$2"
    local basepath="$3"
    if [[ -z "$output_name" || ! -d "$basepath" ]]; then
        return 2
    fi

    local -a raw_words=() final_words=()
    if ! parse_command_line raw_words "$command_line"; then
        return 2
    fi
    if ! expand_command_line final_words raw_words "$basepath"; then
        return 2
    fi

    local -n output_ref="$output_name"
    output_ref=("${final_words[@]}")
}
