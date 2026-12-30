#!/bin/bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

# Runtime matching for the command-spec language. Source definitions and
# file-local types are compiled by maia approve; the runtime cache contains
# only concrete :exec/:deny/:propose rules.

_EXEC_APPROVAL_RULES_LOADED=false
_EXEC_APPROVAL_RULES_COMMAND=""
declare -a _EXEC_RULE_BODIES=() _EXEC_RULE_POLICIES=() _EXEC_RULE_ROOTS=()
declare -a _EXEC_EXPANDED_PATHS=() _EXEC_TYPE_DENIAL_MESSAGES=() _EXEC_MATCH_VIRTUAL=() _EXEC_MATCHED_PATHS=()
declare -gA _EXEC_FILE_DECISION_CACHE=() _EXEC_FILE_DECISION_MESSAGES_CACHE=()
_EXEC_EXPANDED_FILTERED_COUNT=0
_EXEC_PATH_PROPOSED=false
_EXEC_PARSE_DETAIL=""
_EXEC_PARSE_TEMP_SERIAL=0
declare -gA _EXEC_IMPLICATION_ADDITIONS=() _EXEC_IMPLICATION_WITHDRAWALS=()
declare -ga _EXEC_IMPLICATION_CHANGE_RECORDS=()
_EXEC_TRACK_IMPLICATION_CHANGES=false
_EXEC_LAST_NODE_MATCHED=false
_EXEC_LAST_NODE_MATCH_COUNT=0
_EXEC_PREVIOUS_NODE_MATCH_COUNT=0
_EXEC_ACTIVE_CARDINALITY_GROUP=""
_EXEC_PARSE_ITEM_CARDINALITY_ALLOWED=false
declare -gA _EXEC_GROUP_CARDINALITY_COUNTS=()

_exec_unescape_spec_literal() {
    local input="$1" output_name="$2" index=0 char next output=""
    local -n output_ref="$output_name"
    while (( index < ${#input} )); do
        char="${input:index:1}"
        if [[ "$char" == $'\\' ]] && (( index + 1 < ${#input} )); then
            next="${input:index+1:1}"
            case "$next" in
                '<'|'>'|'['|']'|'{'|'}'|'#'|'.'|'/'|'|'|'&'|'!'|'~'|'-'|':'|$'\\')
                    output+="$next"
                    index=$((index + 2))
                    continue
                    ;;
            esac
        fi
        output+="$char"
        index=$((index + 1))
    done
    output_ref="$output"
}

_exec_literal_token() {
    local value="$1"
    if [[ "$value" == /*/ || "$value" == *'*'* || "$value" == *'?'* ]]; then
        return 1
    fi
    return 0
}

_exec_match_pattern() {
    local pattern="$1" value="$2" regex status literal_pattern
    if [[ "$pattern" == /*/ && ${#pattern} -ge 2 ]]; then
        regex="${pattern:1:${#pattern}-2}"
        if [[ "$value" =~ ^(${regex})$ ]]; then
            return 0
        else
            status=$?
            if (( status == 2 )); then
                return 2
            fi
            return 1
        fi
    fi
    _exec_unescape_spec_literal "$pattern" literal_pattern
    if [[ "$value" == "$literal_pattern" ]]; then
        return 0
    fi
    return 1
}

# Consume a repetition suffix immediately following a token. The caller passes
# the character index by name; the suffix is left in the token text.
_exec_consume_repetition_suffix() {
    local input="$1" index_name="$2"
    local -n index_ref="$index_name"
    if [[ "${input:index_ref:3}" == '...' ]]; then
        index_ref=$((index_ref + 3))
        return 0
    fi
    if [[ "${input:index_ref:1}" == '#' ]]; then
        index_ref=$((index_ref + 1))
        while (( index_ref < ${#input} )) && [[ "${input:index_ref:1}" =~ [0-9] ]]; do
            index_ref=$((index_ref + 1))
        done
        if [[ "${input:index_ref:2}" != '..' ]]; then
            return 2
        fi
        index_ref=$((index_ref + 2))
        while (( index_ref < ${#input} )) && [[ "${input:index_ref:1}" =~ [0-9] ]]; do
            index_ref=$((index_ref + 1))
        done
    fi
    return 0
}

_exec_is_negation_operator() {
    local input="$1" index="$2"
    if [[ "${input:index:1}" != '!' ]]; then
        return 1
    fi
    if (( index + 1 == ${#input} )); then
        return 0
    fi
    if [[ "${input:index+1:1}" =~ [[:space:]] ]]; then
        return 0
    fi
    return 1
}

_exec_require_lex_boundary() {
    local input="$1" index="$2" char
    (( index == ${#input} )) && return 0
    char="${input:index:1}"
    if [[ "$char" =~ [[:space:]] || "$char" == '|' || "$char" == '&' || "${input:index:2}" == '=>' ]]; then
        return 0
    fi
    if _exec_is_negation_operator "$input" "$index"; then
        return 0
    fi
    return 1
}

# Lex a specification fragment. Balanced groups, regexes, and type names remain
# single tokens; all other tokens are separated by specification whitespace.
_exec_lex() {
    local input="$1" output_name="$2" index=0 length=${#1} start char close escaped next previous_char
    local regex_closed paren_depth token_start class_first negation_operator
    local -a delimiters=()
    local -n output="$output_name"
    output=()
    while (( index < length )); do
        char="${input:index:1}"
        if [[ "$char" =~ [[:space:]] ]]; then
            index=$((index + 1))
            continue
        fi
        if [[ "$char" == ']' || "$char" == '}' ]]; then
            return 2
        fi
        if [[ "$char" == '[' || "$char" == '{' ]]; then
            start=$index
            if [[ "$char" == '[' ]]; then delimiters=(']'); else delimiters=('}'); fi
            index=$((index + 1))
            paren_depth=0
            token_start=true
            local in_regex=false pattern_class=false
            escaped=false
            while (( index < length && ${#delimiters[@]} > 0 )); do
                char="${input:index:1}"
                previous_char="${input:index-1:1}"
                next="${input:index+1:1}"
                negation_operator=false
                if _exec_is_negation_operator "$input" "$index"; then
                    negation_operator=true
                fi
                if [[ "$in_regex" == true ]]; then
                    if [[ "$escaped" == true ]]; then
                        escaped=false
                    elif [[ "$char" == $'\\' ]]; then
                        escaped=true
                    elif [[ "$char" == '/' ]]; then
                        in_regex=false
                    fi
                    index=$((index + 1))
                    continue
                fi
                if [[ "$escaped" == true ]]; then
                    escaped=false
                    token_start=false
                    index=$((index + 1))
                    continue
                fi
                if [[ "$char" == $'\\' ]]; then
                    escaped=true
                    token_start=false
                    index=$((index + 1))
                    continue
                fi
                if [[ "$pattern_class" == true ]]; then
                    if [[ "$char" == ']' ]]; then
                        pattern_class=false
                    fi
                    token_start=false
                    index=$((index + 1))
                    continue
                fi
                if [[ "$char" == '[' && ( "$token_start" != true || $paren_depth -gt 0 ) ]]; then
                    pattern_class=true
                    token_start=false
                    index=$((index + 1))
                    continue
                fi
                if [[ "$char" == '/' && ( "$token_start" == true || "$previous_char" =~ [[:space:]] || "$previous_char" == '!' ) ]]; then
                    in_regex=true
                    index=$((index + 1))
                    continue
                fi
                if [[ "$char" == '(' ]]; then
                    paren_depth=$((paren_depth + 1))
                elif [[ "$char" == ')' ]] && (( paren_depth > 0 )); then
                    paren_depth=$((paren_depth - 1))
                fi
                if (( paren_depth == 0 )); then
                    if [[ "$char" =~ [[:space:]] || "$char" == '|' || "$char" == '&' || "$negation_operator" == true || "${input:index:2}" == '=>' ]]; then
                        token_start=true
                    elif [[ "$char" == '[' || "$char" == '{' ]] && [[ "$token_start" == true ]]; then
                        if [[ "$char" == '[' ]]; then delimiters+=(']'); else delimiters+=('}'); fi
                        token_start=true
                    elif [[ "$char" == ']' || "$char" == '}' ]]; then
                        close="${delimiters[${#delimiters[@]}-1]}"
                        [[ "$char" == "$close" ]] || return 2
                        unset 'delimiters[${#delimiters[@]}-1]'
                        delimiters=("${delimiters[@]}")
                        token_start=false
                    else
                        token_start=false
                    fi
                else
                    token_start=false
                fi
                index=$((index + 1))
            done
            (( ${#delimiters[@]} == 0 )) || return 2
            [[ "$in_regex" != true && "$escaped" != true ]] || return 2
            _exec_consume_repetition_suffix "$input" index || return 2
            _exec_require_lex_boundary "$input" "$index" || return 2
            output+=("${input:start:index-start}")
            continue
        fi
        if [[ "$char" == '/' ]]; then
            start=$index
            index=$((index + 1))
            escaped=false
            local regex_closed=false
            while (( index < length )); do
                char="${input:index:1}"
                if [[ "$escaped" == true ]]; then
                    escaped=false
                elif [[ "$char" == $'\\' ]]; then
                    escaped=true
                elif [[ "$char" == '/' ]]; then
                    index=$((index + 1))
                    regex_closed=true
                    break
                fi
                index=$((index + 1))
            done
            [[ "$regex_closed" == true ]] || return 2
            _exec_consume_repetition_suffix "$input" index || return 2
            _exec_require_lex_boundary "$input" "$index" || return 2
            output+=("${input:start:index-start}")
            continue
        fi
        if [[ "$char" == '<' ]]; then
            start=$index
            index=$((index + 1))
            while (( index < length )) && [[ "${input:index:1}" != '>' ]]; do
                index=$((index + 1))
            done
            (( index < length )) || return 2
            index=$((index + 1))
            _exec_consume_repetition_suffix "$input" index || return 2
            _exec_require_lex_boundary "$input" "$index" || return 2
            output+=("${input:start:index-start}")
            continue
        fi
        if [[ "$char" == '|' || "$char" == '&' ]]; then
            output+=("$char")
            index=$((index + 1))
            continue
        fi
        if _exec_is_negation_operator "$input" "$index"; then
            output+=("!")
            index=$((index + 1))
            continue
        fi
        if [[ "${input:index:2}" == '=>' ]]; then
            output+=('=>')
            index=$((index + 2))
            continue
        fi
        start=$index
        local paren_depth=0 previous_char pattern_class=false
        escaped=false
        while (( index < length )); do
            char="${input:index:1}"
            previous_char="${input:index-1:1}"
            negation_operator=false
            if _exec_is_negation_operator "$input" "$index"; then
                negation_operator=true
            fi
            if [[ "$escaped" == true ]]; then
                escaped=false
                index=$((index + 1))
                continue
            fi
            if [[ "$char" == $'\\' ]]; then
                escaped=true
                index=$((index + 1))
                continue
            fi
            if [[ "$pattern_class" == true ]]; then
                if [[ "$char" == ']' ]]; then
                    pattern_class=false
                fi
                index=$((index + 1))
                continue
            fi
            if [[ "$char" == '[' ]]; then
                pattern_class=true
                index=$((index + 1))
                continue
            fi
            if (( paren_depth == 0 )) && [[ "$char" =~ [[:space:]] || "$char" == '|' || "$char" == '&' || "$negation_operator" == true ]]; then
                break
            fi
            if (( paren_depth == 0 )) && [[ "${input:index:2}" == '=>' ]]; then break; fi
            if [[ "$char" == '(' ]]; then
                paren_depth=$((paren_depth + 1))
            elif [[ "$char" == ')' ]] && (( paren_depth > 0 )); then
                paren_depth=$((paren_depth - 1))
            fi
            index=$((index + 1))
        done
        if (( index == start )) || [[ "$escaped" == true ]]; then
            return 2
        fi
        output+=("${input:start:index-start}")
    done
    return 0
}

_exec_copy_implications() {
    local source_name="$1" destination_name="$2" key
    local -n source_ref="$source_name" destination_ref="$destination_name"
    destination_ref=()
    for key in "${!source_ref[@]}"; do
        destination_ref["$key"]="${source_ref[$key]}"
    done
}

_exec_apply_implication_changes() {
    local implications_name="$1" changes_name="$2" record family value
    local -n implications_ref="$implications_name" changes_ref="$changes_name"
    local -A removed=()
    local -a normalized=()

    for record in "${changes_ref[@]}"; do
        if [[ "$record" == -* ]]; then
            family="${record#-}"
            if [[ ! -v removed[$family] ]]; then
                unset 'implications_ref[$family]'
                removed["$family"]=1
                normalized+=("-$family")
            fi
        fi
    done

    for record in "${changes_ref[@]}"; do
        if [[ "$record" == +* ]]; then
            record="${record#+}"
            family="${record%%=*}"
            value="${record#*=}"
            _exec_merge_implication_value "$implications_name" "$family" "$value" || return 2
            normalized+=("+$family=${implications_ref[$family]}")
        fi
    done

    changes_ref=("${normalized[@]}")
}

# Rebuild the legacy addition/withdrawal summaries from the operation log.
# The conjunction evaluator uses the log as its source of truth so it need not
# snapshot both summary maps at every nesting level.
_exec_rebuild_implication_change_maps() {
    local records_name="$1" record family value
    local -n records_ref="$records_name"
    _EXEC_IMPLICATION_ADDITIONS=()
    _EXEC_IMPLICATION_WITHDRAWALS=()
    for record in "${records_ref[@]}"; do
        if [[ "$record" == -* ]]; then
            family="${record#-}"
            unset '_EXEC_IMPLICATION_ADDITIONS[$family]'
            _EXEC_IMPLICATION_WITHDRAWALS["$family"]=1
        elif [[ "$record" == +* ]]; then
            record="${record#+}"
            family="${record%%=*}"
            value="${record#*=}"
            unset '_EXEC_IMPLICATION_WITHDRAWALS[$family]'
            _exec_merge_implication_value _EXEC_IMPLICATION_ADDITIONS "$family" "$value" || return 2
        fi
    done
}

# Merge one value into an implication family using that family's cumulative
# ordering. This is shared by sequential effects and matching alternatives.
_exec_merge_implication_value() {
    local implications_name="$1" family="$2" value="$3" current
    local -n implications="$implications_name"
    if [[ ! -v implications[$family] ]]; then
        implications["$family"]="$value"
        return 0
    fi
    current="${implications[$family]}"
    case "$family" in
        T|F)
            if (( value > current )); then
                implications["$family"]="$value"
            fi
            ;;
        R)
            if [[ "$value" == r ]]; then
                implications[R]=r
            fi
            ;;
        W)
            if [[ "$value" == w ]]; then
                implications[W]=w
            fi
            ;;
        H|O|S)
            implications["$family"]=1
            ;;
        *)
            return 2
            ;;
    esac
}

# Apply a family value and append the effective operation to the change log.
_exec_apply_implication_value() {
    local implications_name="$1" family="$2" value="$3"
    local -n implications="$implications_name"
    if ! _exec_merge_implication_value "$implications_name" "$family" "$value"; then
        return 2
    fi
    if [[ "$_EXEC_TRACK_IMPLICATION_CHANGES" == true ]]; then
        unset '_EXEC_IMPLICATION_WITHDRAWALS[$family]'
        _exec_merge_implication_value _EXEC_IMPLICATION_ADDITIONS "$family" "${implications[$family]}" || return 2
        _EXEC_IMPLICATION_CHANGE_RECORDS+=("+$family=${implications[$family]}")
    fi
}

# Implication state is keyed by family: R=l/r and W=a/w. A withdrawal
# removes the family; e.g. !RRl means unset R, then set R=l.
_exec_apply_implications() {
    local expression="$1" implications_name="$2" index=0 length=${#1}
    local -n implications="$implications_name"

    if (( length == 0 )); then
        return 2
    fi

    while (( index < length )); do
        local family="${expression:index:1}"
        index=$((index + 1))
        case "$family" in
            '!')
                if (( index >= length )); then
                    return 2
                fi
                family="${expression:index:1}"
                index=$((index + 1))
                case "$family" in
                    H|O|S|T|F|R|W)
                        unset 'implications[$family]'
                        if [[ "$_EXEC_TRACK_IMPLICATION_CHANGES" == true ]]; then
                            unset '_EXEC_IMPLICATION_ADDITIONS[$family]'
                            _EXEC_IMPLICATION_WITHDRAWALS["$family"]=1
                            _EXEC_IMPLICATION_CHANGE_RECORDS+=("-$family")
                        fi
                        ;;
                    *)
                        return 2
                        ;;
                esac
                continue
                ;;
            H|O|S)
                if ! _exec_apply_implication_value "$implications_name" "$family" 1; then
                    return 2
                fi
                ;;
            T|F)
                local value=""
                while (( index < length )) && [[ "${expression:index:1}" =~ [0-9] ]]; do
                    value+="${expression:index:1}"
                    index=$((index + 1))
                done
                if [[ "$family" == F && -z "$value" ]]; then
                    return 2
                fi
                if [[ -z "$value" ]]; then
                    value=9223372036854775807
                fi
                if ! _exec_apply_implication_value "$implications_name" "$family" "$value"; then
                    return 2
                fi
                ;;
            R|W)
                local value="${expression:index:1}"
                case "$family:$value" in
                    R:l|R:r|W:a|W:w)
                        index=$((index + 1))
                        ;;
                    *)
                        if [[ "$family" == R ]]; then
                            value=r
                        else
                            value=w
                        fi
                        ;;
                esac
                if ! _exec_apply_implication_value "$implications_name" "$family" "$value"; then
                    return 2
                fi
                ;;
            *)
                return 2
                ;;
        esac
    done
}

_exec_type_matches() {
    local type_name="$1" token="$2" implications_name="$3" message status item
    local -n active_implications="$implications_name"
    local -A effective_implications=()
    for item in O R W T; do
        if [[ -v active_implications["$item"] ]]; then
            effective_implications["$item"]="${active_implications[$item]}"
        fi
    done
    local function_name="maia_command_type_${type_name//:/_}"
    if message="$("$function_name" "$token" effective_implications 2>&1 >/dev/null)"; then
        status=0
    else
        status=$?
    fi
    if [[ -n "$message" ]]; then
        _EXEC_TYPE_DENIAL_MESSAGES+=("$message")
    fi
    return "$status"
}

# Type implementations
maia_command_type_arg() {
    return 0
}
maia_command_type_argument() {
    return 0
}
maia_command_type_option() {
    [[ "$1" == -* && "$1" != '-' ]]
}
maia_command_type_short_opt() {
    [[ "$1" =~ ^-[[:alnum:]]$ ]]
}
maia_command_type_long_opt() {
    [[ "$1" =~ ^--[[:alnum:]][[:alnum:]-]*$ ]]
}
maia_command_type_operand() {
    local token="$1" implications_name="$2"
    local -n implications="$implications_name"
    if [[ "$token" == '~'* ]]; then
        return 1
    fi
    if [[ -v implications[O] ]]; then
        return 0
    fi
    if [[ "$token" != -* || "$token" == '-' ]]; then
        return 0
    fi
    return 1
}
maia_command_type_path() {
    maia_command_type_operand "$@"
}
maia_command_type_path_list() {
    maia_command_type_operand "$@"
}
maia_command_type_path_read() {
    maia_command_type_operand "$@"
}
maia_command_type_path_write() {
    maia_command_type_operand "$@"
}
maia_command_type_path_append() {
    maia_command_type_operand "$@"
}

# Expand or validate a path argument with the framework's existing path checker.
_exec_expand_path_operand() {
    local value="$1" recursive="${2:-nonrecursive}" mode="${3:-none}" expand="${4:-true}"
    local literal=false match escaped next i workspace_root status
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
                    '*'|'?'|'['|']'|$'\\') escaped+="$match"; literal=true; i=$((i + 1)); continue ;;
                esac
            fi
            escaped+="$next"
        done
        value="$escaped"
    fi
    workspace_root="$(resolve_workspace_root)"
    [[ -n "$workspace_root" ]] || return 2
    if [[ "$recursive" != nonrecursive ]]; then check_options+=(--depth "$recursive"); fi
    if [[ "$expand" != true || "$literal" == true ]]; then check_options+=(--no-expand); fi
    _EXEC_EXPANDED_FILTERED_COUNT=0
    if approval_file_expand_and_check_paths checked_paths "$workspace_root" "$mode" "${check_options[@]}" -- "$value"; then
        _EXEC_EXPANDED_PATHS=("${checked_paths[@]}")
        return 0
    else
        status=$?
        case "$status" in
            1|2|5) return 1 ;;
            4) return 3 ;;
            *) return 2 ;;
        esac
    fi
}

_exec_policy_relative_path() {
    local workspace_root="$1" path="$2" output_name="$3" candidate resolved
    local -n output_ref="$output_name"
    if [[ "$path" == /* ]]; then
        candidate="$path"
    else
        candidate="$workspace_root/$path"
    fi
    if ! resolved="$(realpath -m -- "$candidate" 2>/dev/null)"; then
        printf '[ERROR] Unable to resolve path: %s\n' "$path" >&2
        return 2
    fi
    if [[ "$workspace_root" == / ]]; then
        [[ "$resolved" == /* ]] || return 1
        output_ref="${resolved#/}"
        [[ -n "$output_ref" ]] || output_ref=.
    elif [[ "$resolved" == "$workspace_root" ]]; then
        output_ref=.
    elif [[ "$resolved" == "$workspace_root"/* ]]; then
        output_ref="${resolved#"$workspace_root"/}"
    else
        printf '[ERROR] Path resolves outside the workspace: %s\n' "$path" >&2
        return 1
    fi
}

_exec_emit_atom() {
    local token="$1" type_name="$2" output_name="$3" implications_name="$4"
    local denied_name="$5" filter_count_name="$6" filter_accepted_name="$7" emit_output="${8:-true}"
    local -n output="$output_name" implications="$implications_name"
    local -n denied="$denied_name" filter_count="$filter_count_name" filter_accepted="$filter_accepted_name"
    local mode=none recursive=nonrecursive status filtered=0 minimum=0 operation requested_operation file_decision file_rule recursive_deny_rule path policy_path checked_path absolute_path cache_key path_allowed rejected=0 accepted=0 message_file captured_message check_status workspace_root recursive_scope recursive_tree recursive_denied
    local -a file_operations=() operation_paths=()
    if [[ "$type_name" == path || "$type_name" == path:* ]]; then
        if [[ -v implications[T] ]]; then
            recursive="${implications[T]}"
        fi
        if [[ -v implications[S] ]]; then
            mode=strict
        elif [[ -v implications[F] ]]; then
            mode=filter
            minimum="${implications[F]}"
        fi
        case "$type_name" in
            path:read) file_operations=(read) ;;
            path:list) file_operations=(list) ;;
            path:write) file_operations=(write) ;;
            path:append) file_operations=(append) ;;
            path)
                if [[ "${implications[R]:-}" == l ]]; then
                    file_operations+=(list)
                elif [[ "${implications[R]:-}" == r ]]; then
                    file_operations+=(read)
                fi
                if [[ "${implications[W]:-}" == a ]]; then
                    file_operations+=(append)
                elif [[ "${implications[W]:-}" == w ]]; then
                    file_operations+=(write)
                fi
                ;;
        esac
        ((${#file_operations[@]} > 0)) || file_operations=(read)
        message_file="$(mktemp)" || return 2
        # Expansion is intentionally policy-neutral. The path type below
        # selects the read, list, write, or append policy to enforce.
        if _exec_expand_path_operand "$token" "$recursive" none true 2>"$message_file"; then
            status=0
        else
            status=$?
        fi
        captured_message="$(<"$message_file")"
        rm -f -- "$message_file"
        if [[ -n "$captured_message" ]]; then
            _EXEC_TYPE_DENIAL_MESSAGES+=("$captured_message")
        fi
        if (( status == 0 )); then
            filtered="${_EXEC_EXPANDED_FILTERED_COUNT:-0}"
            workspace_root="$(resolve_workspace_root)"
            [[ -n "$workspace_root" ]] || return 2
            for path in "${_EXEC_EXPANDED_PATHS[@]}"; do
                if _exec_policy_relative_path "$workspace_root" "$path" policy_path; then
                    :
                else
                    check_status=$?
                    (( check_status == 2 )) && return 2
                    denied=true
                    _EXEC_TYPE_DENIAL_MESSAGES+=("[ERROR] Path resolves outside the workspace: $path")
                    continue
                fi
                absolute_path="$workspace_root"
                [[ "$absolute_path" == / ]] || absolute_path+="/"
                [[ "$policy_path" == . ]] || absolute_path+="$policy_path"
                recursive_scope=false
                recursive_tree=false
                if [[ "$recursive" != nonrecursive ]]; then
                    recursive_scope=true
                    operation_paths=("$policy_path")
                    [[ -d "$absolute_path" ]] && recursive_tree=true
                else
                    operation_paths=("$policy_path")
                fi
                path_allowed=true
                recursive_denied=false
                for requested_operation in "${file_operations[@]}"; do
                    [[ "$recursive_denied" == true || "$path_allowed" == false ]] && break
                    # For reads and mutations, a possible deny anywhere in
                    # the recursive scope filters the operand without
                    # enumerating existing descendants. Listing is different:
                    # denied files may still be listed as metadata, so check
                    # the requested directory and its denied ancestors below.
                    if [[ "$recursive_tree" == true && "$requested_operation" != list ]] && approval_file_path_may_reach_denied "$policy_path" "$recursive" recursive_deny_rule; then
                        recursive_denied=true
                        path_allowed=false
                        if [[ "$mode" == filter ]]; then
                            _EXEC_TYPE_DENIAL_MESSAGES+=("[WARNING] Recursive access to $path is denied by rule '$recursive_deny_rule'.")
                        else
                            denied=true
                            _EXEC_TYPE_DENIAL_MESSAGES+=("[ERROR] Recursive access to $path is denied by rule '$recursive_deny_rule'.")
                        fi
                        break
                    fi
                    if [[ "$recursive_tree" == true ]]; then
                        if [[ "$requested_operation" == write || "$requested_operation" == append ]] && approval_file_path_may_reach_action readonly "$policy_path" "$recursive"; then
                            recursive_denied=true
                            path_allowed=false
                            if [[ "$mode" == filter ]]; then
                                _EXEC_TYPE_DENIAL_MESSAGES+=("[WARNING] Recursive access to $path may include a readonly path.")
                            else
                                denied=true
                                _EXEC_TYPE_DENIAL_MESSAGES+=("[ERROR] Recursive access to $path may include a readonly path.")
                            fi
                            break
                        fi
                        case "$requested_operation" in
                            read) ;;
                            write|append)
                                if approval_file_path_may_reach_action propose "$policy_path" "$recursive"; then
                                    _EXEC_PATH_PROPOSED=true
                                fi
                                if ! approval_file_recursive_grant_covers "$requested_operation" "$policy_path" "$recursive"; then
                                    _EXEC_PATH_PROPOSED=true
                                fi
                                ;;
                        esac
                    fi
                    [[ "$recursive_denied" == true ]] && break
                    for checked_path in "${operation_paths[@]}"; do
                        operation="$requested_operation"
                        absolute_path="$workspace_root"
                        [[ "$absolute_path" == / ]] || absolute_path+="/"
                        [[ "$checked_path" == . ]] || absolute_path+="$checked_path"
                        if [[ "$operation" == write ]]; then
                            if [[ -e "$absolute_path" || -L "$absolute_path" ]]; then operation=change; else operation=create; fi
                        fi
                        cache_key="$operation"$'\034'"$checked_path"
                        if [[ ${_EXEC_FILE_DECISION_CACHE[$cache_key]+present} ]]; then
                            file_decision="${_EXEC_FILE_DECISION_CACHE[$cache_key]}"
                            captured_message="${_EXEC_FILE_DECISION_MESSAGES_CACHE[$cache_key]}"
                        else
                            message_file="$(mktemp)" || return 2
                            if file_decision="$(approval_file_decision "$operation" "$checked_path" 2>"$message_file")"; then
                                check_status=0
                            else
                                check_status=$?
                            fi
                            captured_message="$(<"$message_file")"
                            rm -f -- "$message_file"
                            _EXEC_FILE_DECISION_CACHE[$cache_key]="$file_decision"
                            _EXEC_FILE_DECISION_MESSAGES_CACHE[$cache_key]="$captured_message"
                            if (( check_status != 0 )); then
                                [[ -n "$captured_message" ]] && _EXEC_TYPE_DENIAL_MESSAGES+=("$captured_message")
                                return 2
                            fi
                        fi
                        if [[ -n "$captured_message" ]]; then
                            _EXEC_TYPE_DENIAL_MESSAGES+=("$captured_message")
                        fi
                        case "$file_decision" in
                            allow) ;;
                            propose) _EXEC_PATH_PROPOSED=true ;;
                            deny)
                                if [[ "$recursive_tree" == true ]]; then
                                    recursive_denied=true
                                    path_allowed=false
                                    file_rule="$(approval_file_denial_rule "$operation" "$checked_path")"
                                    if [[ "$mode" == filter ]]; then
                                        if [[ -n "$file_rule" ]]; then
                                            _EXEC_TYPE_DENIAL_MESSAGES+=("[WARNING] Recursive access to $path is denied by rule '$file_rule'.")
                                        else
                                            _EXEC_TYPE_DENIAL_MESSAGES+=("[WARNING] Recursive access to $path is denied.")
                                        fi
                                    else
                                        denied=true
                                        if [[ -n "$file_rule" ]]; then
                                            _EXEC_TYPE_DENIAL_MESSAGES+=("[ERROR] Recursive access to $path is denied by rule '$file_rule'.")
                                        else
                                            _EXEC_TYPE_DENIAL_MESSAGES+=("[ERROR] Recursive access to $path is denied.")
                                        fi
                                    fi
                                    break
                                elif [[ "$mode" == filter ]]; then
                                    path_allowed=false
                                    _EXEC_TYPE_DENIAL_MESSAGES+=("[WARNING] Access to $path is denied.")
                                    break
                                else
                                    denied=true
                                    path_allowed=false
                                    _EXEC_TYPE_DENIAL_MESSAGES+=("[ERROR] Access to $path is denied.")
                                    break
                                fi
                                ;;
                            *) return 2 ;;
                        esac
                    done
                done
                if [[ "$recursive_denied" == true && "$mode" == filter ]]; then
                    path_allowed=false
                fi
                if [[ "$path_allowed" == true ]]; then
                    _EXEC_MATCHED_PATHS+=("$path")
                    accepted=$((accepted + 1))
                    if [[ "$emit_output" == true ]]; then output+=("$path"); fi
                else
                    rejected=$((rejected + 1))
                fi
            done
            filter_count=$((filter_count + filtered + rejected))
            filter_accepted=$((filter_accepted + accepted))
            return 0
        else
            case "$status" in
                1) return 1 ;;
                2) return 2 ;;
                3) denied=true; return 0 ;;
            esac
        fi
    fi
    if [[ "$emit_output" == true ]]; then output+=("$token"); fi
    return 0
}

_exec_insert_virtual_argument() {
    local args_name="$1" position="$2" token="$3" i count
    local -n args_ref="$args_name"
    count=${#args_ref[@]}
    (( position >= 0 && position <= count )) || return 2
    args_ref+=("")
    _EXEC_MATCH_VIRTUAL+=(false)
    for ((i=count; i>position; i--)); do
        args_ref[i]="${args_ref[i-1]}"
        _EXEC_MATCH_VIRTUAL[i]="${_EXEC_MATCH_VIRTUAL[i-1]}"
    done
    args_ref[position]="$token"
    _EXEC_MATCH_VIRTUAL[position]=true
}

# Return success when this group contains an exact literal for the current
# multi-character option. Such options (for example find's -depth) remain one
# token instead of being interpreted as a short-option bundle.
_exec_ast_has_literal() {
    local root="$1" token="$2" types_name="$3" values_name="$4" children_name="$5"
    local -n ast_types_ref="$types_name" ast_values_ref="$values_name" ast_children_ref="$children_name"
    local node child
    local -a pending=() children=()
    pending=("$root")
    while ((${#pending[@]} > 0)); do
        node="${pending[${#pending[@]}-1]}"
        unset 'pending[${#pending[@]}-1]'
        pending=("${pending[@]}")
        if [[ "${ast_types_ref[node]}" == atom ]] && _exec_literal_token "${ast_values_ref[node]}"; then
            local literal_value
            _exec_unescape_spec_literal "${ast_values_ref[node]}" literal_value
            if [[ "$literal_value" == "$token" ]]; then
                return 0
            fi
        fi
        children=()
        read -r -a children <<< "${ast_children_ref[node]}"
        for child in "${children[@]}"; do
            pending+=("$child")
        done
    done
    return 1
}

# Expand one short-option bundle in the match stream. The original argv token
# is added to output once; its logical option letters are matcher-only tokens.
_exec_expand_short_option_cluster() {
    local args_name="$1" position="$2" count_name="$3"
    local -n args_ref="$args_name" count_ref="$count_name"
    local token letters i prefix_count suffix_start
    local -a expanded_args=() expanded_virtual=()
    count_ref=0
    (( position < ${#args_ref[@]} )) || return 1
    token="${args_ref[position]}"
    [[ "$token" == -* && "$token" != --* ]] || return 1
    letters="${token:1}"
    (( ${#letters} > 1 )) || return 1
    [[ "$letters" =~ ^[[:alnum:]]+$ ]] || return 1
    prefix_count="$position"
    for ((i=0; i<prefix_count; i++)); do
        expanded_args+=("${args_ref[i]}")
        expanded_virtual+=("${_EXEC_MATCH_VIRTUAL[i]:-false}")
    done
    for ((i=0; i<${#letters}; i++)); do
        expanded_args+=("-${letters:i:1}")
        expanded_virtual+=(true)
    done
    suffix_start=$((position + 1))
    while (( suffix_start < ${#args_ref[@]} )); do
        expanded_args+=("${args_ref[suffix_start]}")
        expanded_virtual+=("${_EXEC_MATCH_VIRTUAL[suffix_start]:-false}")
        suffix_start=$((suffix_start + 1))
    done
    if [[ "${_EXEC_MATCH_VIRTUAL[position]:-false}" == false ]]; then
        _EXEC_MATCHED_OUTPUT+=("$token")
    fi
    args_ref=("${expanded_args[@]}")
    _EXEC_MATCH_VIRTUAL=("${expanded_virtual[@]}")
    count_ref="${#letters}"
}

# Replace the unconsumed suffix of a split bundle with a matcher-only ~r token.
_exec_collapse_short_option_remainder() {
    local args_name="$1" index="$2" end="$3" remainder="" i suffix_start
    local -n args_ref="$args_name"
    local -a collapsed_args=() collapsed_virtual=()
    (( end > index )) || return 0
    (( end <= ${#args_ref[@]} )) || return 2
    for ((i=index; i<end; i++)); do
        [[ "${args_ref[i]}" =~ ^-[[:alnum:]]$ ]] || return 2
        remainder+="${args_ref[i]:1}"
    done
    for ((i=0; i<index; i++)); do
        collapsed_args+=("${args_ref[i]}")
        collapsed_virtual+=("${_EXEC_MATCH_VIRTUAL[i]:-false}")
    done
    collapsed_args+=("~r$remainder")
    collapsed_virtual+=(true)
    suffix_start="$end"
    while (( suffix_start < ${#args_ref[@]} )); do
        collapsed_args+=("${args_ref[suffix_start]}")
        collapsed_virtual+=("${_EXEC_MATCH_VIRTUAL[suffix_start]:-false}")
        suffix_start=$((suffix_start + 1))
    done
    args_ref=("${collapsed_args[@]}")
    _EXEC_MATCH_VIRTUAL=("${collapsed_virtual[@]}")
}

_exec_ast_add() {
    local type="$1" value="$2" children="$3" minimum="$4" maximum="$5"
    local types_name="$6" values_name="$7" children_name="$8" minima_name="$9" maxima_name="${10}" output_name="${11}"
    local -n types="$types_name" values="$values_name" child_lists="$children_name" minima="$minima_name" maxima="$maxima_name" output="$output_name"
    output=${#types[@]}
    types+=("$type")
    values+=("$value")
    child_lists+=("$children")
    minima+=("$minimum")
    maxima+=("$maximum")
}

# Convert atom cardinalities in a group into group-scoped constraints. These
# are counted by the enclosing group's repeated match, not greedily consumed
# as a separate repetition of the atom.
_exec_prepare_group_cardinalities() {
    local root="$1" depth="$2" types_name="$3" values_name="$4" children_name="$5" count_name="$6"
    local -n ast_types_ref="$types_name" ast_values_ref="$values_name" ast_children_ref="$children_name" count_ref="$count_name"
    local node child
    local -a pending=() children=()
    count_ref=0
    # Top-level atom suffixes are ordinary repetitions. They become scoped
    # cardinality constraints only while preparing a group body.
    (( depth > 0 )) || return 0
    pending=("$root")
    while ((${#pending[@]} > 0)); do
        node="${pending[${#pending[@]}-1]}"
        unset 'pending[${#pending[@]}-1]'
        pending=("${pending[@]}")
        if [[ "${ast_types_ref[node]}" == member_constraint ]]; then
            count_ref=$((count_ref + 1))
            continue
        fi
        if [[ "${ast_types_ref[node]}" == repeat && "${ast_values_ref[node]}" == token ]]; then
            child="${ast_children_ref[node]}"
            if [[ "${ast_types_ref[child]}" != atom ]]; then
                _EXEC_PARSE_DETAIL="cardinality constraints may only be applied to atoms"
                return 2
            fi
            ast_types_ref[node]=member_constraint
            ast_values_ref[node]=""
            count_ref=$((count_ref + 1))
            continue
        fi
        # A nested group is prepared in its own parser frame and must not be
        # mistaken for a direct member of this group's cardinality scope.
        if [[ "${ast_types_ref[node]}" == repeat && "${ast_values_ref[node]}" == group ]]; then
            continue
        fi
        children=()
        read -r -a children <<< "${ast_children_ref[node]}"
        for child in "${children[@]}"; do
            pending+=("$child")
        done
    done
    return 0
}

# Return success when an AST subtree contains a cardinality-constrained member.
_exec_ast_has_member_constraint() {
    local root="$1" types_name="$2" children_name="$3"
    local -n ast_types_ref="$types_name" ast_children_ref="$children_name"
    local node child
    local -a pending=("$root") children=()
    while ((${#pending[@]} > 0)); do
        node="${pending[${#pending[@]}-1]}"
        unset 'pending[${#pending[@]}-1]'
        pending=("${pending[@]}")
        [[ "${ast_types_ref[node]}" == member_constraint ]] && return 0
        children=()
        read -r -a children <<< "${ast_children_ref[node]}"
        pending+=("${children[@]}")
    done
    return 1
}

# Flatten alternatives that are wrapped only by a single-occurrence group.
# This makes a choice nested in another choice part of the same alternative
# set, while retaining conjunctions, sequences, effects, and repeated groups.
# A group containing cardinality constraints is not transparent: preserve its
# boundary so those constraints are checked in the group where they were
# declared, rather than being accidentally moved into an enclosing group.
_exec_flatten_alternative_groups() {
    local root="$1" types_name="$2" values_name="$3" children_name="$4" minima_name="$5" maxima_name="$6"
    local -n ast_types_ref="$types_name" ast_values_ref="$values_name" ast_children_ref="$children_name" ast_minima_ref="$minima_name" ast_maxima_ref="$maxima_name"
    local node child grandchild group_child
    local -a pending=() children=() flattened=() nested_children=()
    pending=("$root")
    while ((${#pending[@]} > 0)); do
        node="${pending[${#pending[@]}-1]}"
        unset 'pending[${#pending[@]}-1]'
        pending=("${pending[@]}")
        children=()
        read -r -a children <<< "${ast_children_ref[node]}"
        if [[ "${ast_types_ref[node]}" == alternative ]]; then
            flattened=()
            for child in "${children[@]}"; do
                group_child=""
                if [[ "${ast_types_ref[child]}" == alternative ]]; then
                    group_child="$child"
                elif [[ "${ast_types_ref[child]}" == repeat && "${ast_values_ref[child]}" == group && "${ast_minima_ref[child]}" == 1 && "${ast_maxima_ref[child]}" == 1 ]]; then
                    if ! _exec_ast_has_member_constraint "$child" "$types_name" "$children_name"; then
                        group_child="${ast_children_ref[child]}"
                        if [[ "${ast_types_ref[group_child]}" != alternative && "${ast_types_ref[group_child]}" != member_constraint ]]; then
                            group_child=""
                        fi
                    fi
                fi
                if [[ -n "$group_child" && "${ast_types_ref[group_child]}" == alternative ]]; then
                    nested_children=()
                    read -r -a nested_children <<< "${ast_children_ref[group_child]}"
                    flattened+=("${nested_children[@]}")
                elif [[ -n "$group_child" && "${ast_types_ref[group_child]}" == member_constraint ]]; then
                    flattened+=("$group_child")
                else
                    flattened+=("$child")
                fi
            done
            ast_children_ref[node]="${flattened[*]}"
            children=("${flattened[@]}")
        fi
        for grandchild in "${children[@]}"; do
            pending+=("$grandchild")
        done
    done
}

_exec_validate_group_cardinality_scopes() {
    local root="$1" types_name="$2" values_name="$3" children_name="$4"
    local -n ast_types_ref="$types_name" ast_values_ref="$values_name" ast_children_ref="$children_name"
    local node depth child child_depth
    local -a pending_nodes=("$root") pending_depths=(0) children=()
    while ((${#pending_nodes[@]} > 0)); do
        node="${pending_nodes[${#pending_nodes[@]}-1]}"
        depth="${pending_depths[${#pending_depths[@]}-1]}"
        unset 'pending_nodes[${#pending_nodes[@]}-1]' 'pending_depths[${#pending_depths[@]}-1]'
        pending_nodes=("${pending_nodes[@]}")
        pending_depths=("${pending_depths[@]}")
        if [[ "${ast_types_ref[node]}" == member_constraint ]] && (( depth == 0 )); then
            _EXEC_PARSE_DETAIL="item cardinality is only allowed within a group"
            return 2
        fi
        child_depth="$depth"
        if [[ "${ast_types_ref[node]}" == repeat && "${ast_values_ref[node]}" == group ]]; then
            child_depth=$((depth + 1))
        fi
        children=()
        read -r -a children <<< "${ast_children_ref[node]}"
        for child in "${children[@]}"; do
            pending_nodes+=("$child")
            pending_depths+=("$child_depth")
        done
    done
    return 0
}

_exec_collect_group_cardinality_members() {
    local root="$1" types_name="$2" values_name="$3" children_name="$4" output_name="$5"
    local -n ast_types_ref="$types_name" ast_values_ref="$values_name" ast_children_ref="$children_name" members_ref="$output_name"
    local node child
    local -a pending=() children=()
    members_ref=()
    pending=("$root")
    while ((${#pending[@]} > 0)); do
        node="${pending[${#pending[@]}-1]}"
        unset 'pending[${#pending[@]}-1]'
        pending=("${pending[@]}")
        if [[ "${ast_types_ref[node]}" == member_constraint ]]; then
            members_ref+=("$node")
            continue
        fi
        if [[ "${ast_types_ref[node]}" == repeat && "${ast_values_ref[node]}" == group ]]; then
            continue
        fi
        children=()
        read -r -a children <<< "${ast_children_ref[node]}"
        for child in "${children[@]}"; do
            pending+=("$child")
        done
    done
}

# Add successful cardinality-member matches from one independently evaluated
# branch to the counts already accumulated from other successful branches.
_exec_add_group_cardinality_deltas() {
    local base_name="$1" branch_name="$2" total_name="$3" key delta
    local -n base_ref="$base_name" branch_ref="$branch_name" total_ref="$total_name"
    for key in "${!branch_ref[@]}"; do
        delta=$(( ${branch_ref[$key]:-0} - ${base_ref[$key]:-0} ))
        if (( delta > 0 )); then
            total_ref[$key]=$(( ${total_ref[$key]:-0} + delta ))
        fi
    done
}

_exec_repetition_bounds() {
    local token="$1" atom_name="$2" minimum_name="$3" maximum_name="$4"
    local atom_value minimum_value=1 maximum_value=1 index=0 char suffix candidate_hash=-1
    local -a escaped=()
    local -n atom_ref="$atom_name" minimum_ref="$minimum_name" maximum_ref="$maximum_name"
    atom_value="$token"

    # Track escaped characters so control-looking text such as foo\\#2..2
    # remains a literal, while an unescaped suffix is repetition syntax.
    while (( index < ${#token} )); do
        char="${token:index:1}"
        if [[ "$char" == $'\\' ]] && (( index + 1 < ${#token} )); then
            escaped[index+1]=1
            index=$((index + 2))
        else
            index=$((index + 1))
        fi
    done

    if (( ${#token} >= 3 )); then
        index=$((${#token} - 3))
        if [[ "${token:index:3}" == '...' && -z "${escaped[index]:-}" && -z "${escaped[index+1]:-}" && -z "${escaped[index+2]:-}" ]]; then
            atom_value="${token:0:index}"
            maximum_value=-1
        fi
    fi

    if [[ "$atom_value" == "$token" ]]; then
        for ((index=0; index<${#token}; index++)); do
            [[ "${token:index:1}" == '#' && -z "${escaped[index]:-}" ]] || continue
            suffix="${token:index}"
            if [[ "$suffix" =~ ^#([0-9]*)\.\.([0-9]*)$ ]]; then
                candidate_hash="$index"
                minimum_value="${BASH_REMATCH[1]}"
                maximum_value="${BASH_REMATCH[2]}"
            fi
        done
        if (( candidate_hash >= 0 )); then
            atom_value="${token:0:candidate_hash}"
            if [[ -z "$minimum_value" ]]; then minimum_value=0; fi
            if [[ -z "$maximum_value" ]]; then maximum_value=-1; fi
            # The two range dots must themselves be unescaped.
            local dots_index=$((candidate_hash + 1)) digit_end
            while (( dots_index < ${#token} )) && [[ "${token:dots_index:1}" =~ [0-9] ]]; do
                dots_index=$((dots_index + 1))
            done
            if [[ -n "${escaped[dots_index]:-}" || -n "${escaped[dots_index+1]:-}" ]]; then
                atom_value="$token"
                minimum_value=1
                maximum_value=1
            fi
        fi
    fi

    if [[ -z "$atom_value" ]]; then
        return 2
    fi
    if [[ "$maximum_value" != -1 ]] && (( 10#$minimum_value > 10#$maximum_value )); then
        return 2
    fi
    atom_ref="$atom_value"
    minimum_ref="$minimum_value"
    maximum_ref="$maximum_value"
    return 0
}

_exec_parse_sequence() {
    local tokens_name="$1" index_name="$2" types_name="$3" values_name="$4" children_name="$5" minima_name="$6" maxima_name="$7" root_name="$8"
    local -n tokens="$tokens_name" index="$index_name" root="$root_name"
    local -a children=()
    local child modifier expression token value
    while (( index < ${#tokens[@]} )) && [[ "${tokens[index]}" != '|' && "${tokens[index]}" != '&' ]]; do
        token="${tokens[index]}"
        if [[ "$token" == '=>' ]]; then
            ((${#children[@]} > 0)) || return 2
            index=$((index + 1))
            (( index < ${#tokens[@]} )) || return 2
            if [[ "${tokens[index]}" == '!' ]]; then
                index=$((index + 1))
                (( index < ${#tokens[@]} )) || return 2
                expression="!${tokens[index]}"
            elif [[ "${tokens[index]}" == '!'* ]]; then
                expression="${tokens[index]}"
            else
                expression="${tokens[index]}"
            fi
            index=$((index + 1))
            local -A implication_check=()
            _exec_apply_implications "$expression" implication_check || return 2
            child="${children[${#children[@]}-1]}"
            _exec_ast_add effect "$expression" "$child" 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" child
            children[${#children[@]}-1]="$child"
            continue
        fi
        if ! _exec_parse_item "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" child; then
            if [[ -z "$_EXEC_PARSE_DETAIL" ]]; then
                _EXEC_PARSE_DETAIL="cannot parse item: $token"
            fi
            return 2
        fi
        children+=("$child")
    done
    ((${#children[@]} > 0)) || return 2
    if ((${#children[@]} == 1)); then
        root="${children[0]}"
    else
        _exec_ast_add sequence '' "${children[*]}" 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$root_name"
    fi
}

_exec_parse_item() {
    local tokens_name="$1" index_name="$2" types_name="$3" values_name="$4" children_name="$5" minima_name="$6" maxima_name="$7" output_name="$8"
    local -n tokens_ref="$tokens_name" index_ref="$index_name" output_ref="$output_name"
    local negations=0 node
    while (( index_ref < ${#tokens_ref[@]} )) && [[ "${tokens_ref[index_ref]}" == '!' ]]; do
        negations=$((negations + 1))
        index_ref=$((index_ref + 1))
    done
    if (( index_ref >= ${#tokens_ref[@]} )); then
        _EXEC_PARSE_DETAIL="negation without an item"
        return 2
    fi
    _exec_parse_item_atom "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" node || return 2
    while (( negations > 0 )); do
        _exec_ast_add negate '' "$node" 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" output_ref
        node="$output_ref"
        negations=$((negations - 1))
    done
    output_ref="$node"
}

# Collect the literal argv values in an ensure/assume argument. Groups here
# are syntax for an argv array, not match alternatives; reject matcher nodes.
_exec_collect_literal_argv() {
    local root="$1" types_name="$2" values_name="$3" children_name="$4" output_name="$5"
    local -n ast_types_ref="$types_name" ast_values_ref="$values_name" ast_children_ref="$children_name" output_ref="$output_name"
    local node child value
    local -a pending=("$root") children=()
    output_ref=()
    while ((${#pending[@]} > 0)); do
        node="${pending[${#pending[@]}-1]}"
        unset 'pending[${#pending[@]}-1]'
        pending=("${pending[@]}")
        case "${ast_types_ref[node]}" in
            atom)
                value="${ast_values_ref[node]}"
                _exec_literal_token "$value" || return 2
                _exec_unescape_spec_literal "$value" value
                output_ref+=("$value")
                ;;
            sequence|repeat)
                if [[ "${ast_types_ref[node]}" == repeat && "${ast_values_ref[node]}" != group ]]; then
                    return 2
                fi
                children=()
                read -r -a children <<< "${ast_children_ref[node]}"
                for ((child=${#children[@]}-1; child>=0; child--)); do
                    pending+=("${children[child]}")
                done
                ;;
            *)
                return 2
                ;;
        esac
    done
    return 0
}

_exec_parse_item_atom() {
    local tokens_name="$1" index_name="$2" types_name="$3" values_name="$4" children_name="$5" minima_name="$6" maxima_name="$7" output_name="$8"
    local -n tokens="$tokens_name" index="$index_name" output="$output_name"
    local token value atom minimum maximum open close node_type parsed_before="" progress_index token_dump="" token_index
    token="${tokens[index]}"
    index=$((index + 1))
    if [[ "$token" =~ ^__EXEC_AST_NODE_([0-9]+)__$ ]]; then
        output="${BASH_REMATCH[1]}"
        return 0
    fi
    if ! _exec_repetition_bounds "$token" atom minimum maximum; then
        for ((progress_index=0; progress_index<index-1; progress_index++)); do
            if [[ -n "$parsed_before" ]]; then
                parsed_before+=" "
            fi
            parsed_before+="${tokens[progress_index]}"
        done
        for ((progress_index=0; progress_index<${#tokens[@]}; progress_index++)); do
            printf -v value '%q' "${tokens[progress_index]}"
            if [[ -n "$token_dump" ]]; then
                token_dump+=" "
            fi
            token_dump+="$value"
        done
        token_index=$((index - 1))
        _EXEC_PARSE_DETAIL="parse error at token $token_index '$token' after '$parsed_before' (lexer tokens: $token_dump): invalid repetition or empty item: $token"
        return 2
    fi
    open="${atom:0:1}"
    close="${atom: -1}"
    if [[ ( "$open" == '[' && "$close" == ']' ) || ( "$open" == '{' && "$close" == '}' ) ]]; then
        _EXEC_PARSE_DETAIL="unexpanded group reached item parser: $token"
        return 2
    fi
        case "$atom" in
            '~r'*)
            [[ "$atom" =~ ^~r([[:alnum:]]*)$ ]] || return 2
            value="${BASH_REMATCH[1]}"
            _exec_ast_add remainder "$value" '' 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" node
            if [[ "$token" == "$atom" ]]; then
                output="$node"
            else
                _exec_ast_add repeat token "$node" "$minimum" "$maximum" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$output_name"
            fi
            return 0
            ;;
        '~e'|'~ensure'|'~a'|'~assume')
            local action_minimum="$minimum" action_maximum="$maximum" operand_node operation_node action_guarded=false
            local -a action_tokens=() action_children=()
            if [[ "$token" == "$atom" ]]; then
                action_minimum=0
                action_maximum=-1
            else
                action_guarded=true
            fi
            (( index < ${#tokens[@]} )) || return 2
            value="${tokens[index]}"
            index=$((index + 1))
            if [[ "$value" =~ ^__EXEC_AST_NODE_([0-9]+)__$ ]]; then
                operand_node="${BASH_REMATCH[1]}"
            else
                _exec_ast_add atom "$value" '' 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" operand_node
            fi
            if ! _exec_collect_literal_argv "$operand_node" "$types_name" "$values_name" "$children_name" action_tokens; then
                _EXEC_PARSE_DETAIL="$atom requires a literal argument or a group of literal arguments"
                return 2
            fi
            ((${#action_tokens[@]} > 0)) || return 2
            for value in "${action_tokens[@]}"; do
                _exec_ast_add atom "$value" '' 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" node
                action_children+=("$node")
            done
            if [[ "$atom" == '~e' || "$atom" == '~ensure' ]]; then
                _exec_ast_add ensure "$action_guarded" "${action_children[*]}" "$action_minimum" "$action_maximum" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$output_name"
            else
                (( index < ${#tokens[@]} )) || return 2
                if ! _exec_parse_item "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" operation_node; then
                    _EXEC_PARSE_DETAIL="~assume requires an operation expression after its assumed argv"
                    return 2
                fi
                action_children+=("$operation_node")
                _exec_ast_add assume "${#action_tokens[@]}:$action_guarded" "${action_children[*]}" "$action_minimum" "$action_maximum" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$output_name"
            fi
            return 0
            ;;
        '!')
            (( index < ${#tokens[@]} )) || return 2
            _exec_parse_item "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" nested_atom_node || return 2
            _exec_ast_add negate '' "$nested_atom_node" 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$output_name"
            return 0
            ;;

        *)
            if [[ "$atom" == '<'*'>' ]]; then
                value="${atom:1:${#atom}-2}"
                case "$value" in
                    arg|argument|option|short-opt|long-opt|operand|path|path:list|path:read|path:write|path:append) ;;
                    *)
                        _EXEC_PARSE_DETAIL="unknown command-spec type: $value"
                        return 2
                        ;;
                esac
            fi
            if [[ "$token" == "$atom" ]]; then
                _exec_ast_add atom "$atom" '' 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$output_name"
            else
                local atom_node
                _exec_ast_add atom "$atom" '' 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" atom_node
                _exec_ast_add repeat token "$atom_node" "$minimum" "$maximum" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$output_name"
            fi
            return 0
            ;;
    esac
}

_exec_parse_and() {
    local tokens_name="$1" index_name="$2" types_name="$3" values_name="$4" children_name="$5" minima_name="$6" maxima_name="$7" root_name="$8"
    local -n tokens="$tokens_name" index="$index_name" root="$root_name"
    local -a operands=()
    local parsed_sequence
            if ! _exec_parse_sequence "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" parsed_sequence; then
                if [[ -z "$_EXEC_PARSE_DETAIL" ]]; then
                    _EXEC_PARSE_DETAIL="cannot parse sequence in conjunction"
                fi
                return 2
            fi
        operands+=("$parsed_sequence")
    while (( index < ${#tokens[@]} )) && [[ "${tokens[index]}" == '&' ]]; do
        index=$((index + 1))
        if ! _exec_parse_sequence "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" parsed_sequence; then
            if [[ -z "$_EXEC_PARSE_DETAIL" ]]; then
                _EXEC_PARSE_DETAIL="cannot parse sequence in conjunction"
            fi
            return 2
        fi
        operands+=("$parsed_sequence")
    done
    if ((${#operands[@]} == 1)); then
        root="${operands[0]}"
    else
        _exec_ast_add conjunction '' "${operands[*]}" 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$root_name"
    fi
}

_exec_parse_spec() {
    local tokens_name="$1" index_name="$2" types_name="$3" values_name="$4" children_name="$5" minima_name="$6" maxima_name="$7" root_name="$8"
    local -n tokens="$tokens_name" index="$index_name" root="$root_name"
    local -a operands=()
    local parsed_and
    if ! _exec_parse_and "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" parsed_and; then
        if [[ -z "$_EXEC_PARSE_DETAIL" ]]; then
            _EXEC_PARSE_DETAIL="cannot parse alternative"
        fi
        return 2
    fi
    operands+=("$parsed_and")
    while (( index < ${#tokens[@]} )) && [[ "${tokens[index]}" == '|' ]]; do
        index=$((index + 1))
        if ! _exec_parse_and "$tokens_name" "$index_name" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" parsed_and; then
            if [[ -z "$_EXEC_PARSE_DETAIL" ]]; then
                _EXEC_PARSE_DETAIL="cannot parse alternative"
            fi
            return 2
        fi
        operands+=("$parsed_and")
    done
    if ((${#operands[@]} == 1)); then
        root="${operands[0]}"
    else
        _exec_ast_add alternative '' "${operands[*]}" 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$root_name"
    fi
}

# Parse nested groups iteratively. Group contents are lexed into a flat token
# store and pushed as frames; completed child groups are replaced by AST-node
# references before their parent fragment is parsed. No parser function calls
# itself, so nested groups do not depend on Bash dynamic-scope nameref behavior.
_exec_parse_spec_iterative() {
    local source_name="$1" types_name="$2" values_name="$3" children_name="$4" minima_name="$5" maxima_name="$6" root_name="$7"
    local -n source_tokens="$source_name" root_ref="$root_name"
    local -a flat_tokens=() frame_starts=() frame_ends=() frame_positions=() frame_parents=() frame_parent_tokens=() frame_minima=() frame_maxima=() frame_explicit=()
    local -a child_tokens=() parse_tokens=()
    local depth=0 position end token atom minimum maximum open close body child_name child_end parent_token node frame_root parse_index group_explicit
    flat_tokens=("${source_tokens[@]}")
    frame_starts=(0)
    frame_ends=("${#flat_tokens[@]}")
    frame_positions=(0)
    frame_parents=(-1)
    frame_parent_tokens=(-1)
    frame_minima=(0)
    frame_maxima=(1)
    frame_explicit=(false)
    while (( depth >= 0 )); do
        position="${frame_positions[depth]}"
        end="${frame_ends[depth]}"
        if (( position < end )); then
            token="${flat_tokens[position]}"
            frame_positions[depth]=$((position + 1))
            if ! _exec_repetition_bounds "$token" atom minimum maximum; then
                _EXEC_PARSE_DETAIL="invalid item or repetition: $token"
                return 2
            fi
            open="${atom:0:1}"
            close="${atom: -1}"
            if [[ ( "$open" == '[' && "$close" == ']' ) || ( "$open" == '{' && "$close" == '}' ) ]]; then
                group_explicit=false
                [[ "$atom" == "$token" ]] || group_explicit=true
                body="${atom:1:${#atom}-2}"
                if [[ "$atom" == "$token" ]]; then
                    if [[ "$open" == '[' ]]; then minimum=0; maximum=1; else minimum=1; maximum=1; fi
                elif [[ "$token" == *'#..'* ]]; then
                    if [[ "$open" == '[' ]]; then minimum=0; else minimum=1; fi
                elif [[ "$maximum" == -1 && "$open" == '[' && "$token" == *'...' ]]; then
                    minimum=0
                fi
                child_tokens=()
                if ! _exec_lex "$body" child_tokens; then
                    _EXEC_PARSE_DETAIL="invalid group contents: $body"
                    return 2
                fi
                child_name="_EXEC_PARSE_FRAME_${depth}_${position}"
                child_end=${#flat_tokens[@]}
                flat_tokens+=("${child_tokens[@]}")
                depth=$((depth + 1))
                frame_starts[depth]="$child_end"
                frame_ends[depth]="${#flat_tokens[@]}"
                frame_positions[depth]="$child_end"
                frame_parents[depth]=$((depth - 1))
                frame_parent_tokens[depth]="$position"
                frame_minima[depth]="$minimum"
                frame_maxima[depth]="$maximum"
                frame_explicit[depth]="$group_explicit"
            fi
            continue
        fi

        parse_tokens=()
        local frame_index
        for ((frame_index=frame_starts[depth]; frame_index<frame_ends[depth]; frame_index++)); do
            parse_tokens+=("${flat_tokens[frame_index]}")
        done
        parse_index=0
        frame_root=""
        if (( depth > 0 )); then
            _EXEC_PARSE_ITEM_CARDINALITY_ALLOWED=true
        else
            _EXEC_PARSE_ITEM_CARDINALITY_ALLOWED=false
        fi
        if ((${#parse_tokens[@]} == 0)); then
            _EXEC_PARSE_DETAIL="empty specification fragment"
            return 2
        fi
        if ! _exec_parse_spec parse_tokens parse_index "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" frame_root; then
            if [[ -z "$_EXEC_PARSE_DETAIL" ]]; then
                _EXEC_PARSE_DETAIL="could not parse specification fragment"
            fi
            return 2
        fi
        _exec_flatten_alternative_groups "$frame_root" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name"
        local frame_cardinality_count=0
        if ! _exec_prepare_group_cardinalities "$frame_root" "$depth" "$types_name" "$values_name" "$children_name" frame_cardinality_count; then
            return 2
        fi
        if (( parse_index != ${#parse_tokens[@]} )); then
            local parsed_before="" token_dump="" progress_index unexpected_token
            for ((progress_index=0; progress_index<parse_index; progress_index++)); do
                if [[ -n "$parsed_before" ]]; then
                    parsed_before+=" "
                fi
                parsed_before+="${parse_tokens[progress_index]}"
            done
            for ((progress_index=0; progress_index<${#parse_tokens[@]}; progress_index++)); do
                printf -v token '%q' "${parse_tokens[progress_index]}"
                if [[ -n "$token_dump" ]]; then
                    token_dump+=" "
                fi
                token_dump+="$token"
            done
            unexpected_token="${parse_tokens[parse_index]}"
            _EXEC_PARSE_DETAIL="parse error at token $parse_index '$unexpected_token' after '$parsed_before' (lexer tokens: $token_dump): unconsumed token: $unexpected_token"
            return 2
        fi
        if (( depth == 0 )); then
            if ! _exec_validate_group_cardinality_scopes "$frame_root" "$types_name" "$values_name" "$children_name"; then
                return 2
            fi
            root_ref="$frame_root"
            return 0
        fi
        local group_node parent_depth
        parent_depth="${frame_parents[depth]}"
        if [[ "${frame_explicit[depth]}" == true && "$parent_depth" -gt 0 ]]; then
            # A suffixed group used inside another group is a constrained member
            # of that enclosing group. Evaluate one group match per enclosing
            # iteration; the suffix bounds count successful member matches.
            local group_match_node
            _exec_ast_add repeat group "$frame_root" 1 1 "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" group_match_node
            _exec_ast_add member_constraint '' "$group_match_node" "${frame_minima[depth]}" "${frame_maxima[depth]}" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" group_node
        elif [[ "${frame_minima[depth]}" == 1 && "${frame_maxima[depth]}" == 1 ]] && (( frame_cardinality_count == 0 )); then
            group_node="$frame_root"
        else
            _exec_ast_add repeat group "$frame_root" "${frame_minima[depth]}" "${frame_maxima[depth]}" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" group_node
        fi
        parent_token="${frame_parent_tokens[depth]}"
        flat_tokens[parent_token]="__EXEC_AST_NODE_${group_node}__"
        depth=$((depth - 1))
    done
    return 2
}

_exec_eval_conjunction_order() {
    local children_text="$1" types_name="$2" values_name="$3" children_name="$4" minima_name="$5" maxima_name="$6"
    local args_name="$7" index_name="$8" implications_name="$9" ensures_name="${10}" denied_name="${11}" filter_count_name="${12}" filter_accepted_name="${13}"
    local -n args_ref="$args_name" index_ref="$index_name" implications_ref="$implications_name" ensures_ref="$ensures_name"
    local child status child_end selected_end base_index child_path_count before_child_path_count record_start
    local child_matched any_child_matched=false child_match_count maximum_match_count=0
    local -A base_implications=() merged_implications=() base_cardinality_counts=() merged_cardinality_counts=() child_cardinality_counts=()
    local -a children=() base_args=() base_virtual=() base_output=() selected_args=() selected_virtual=() selected_output=() child_output=() base_ensures=()
    local -a base_changes=() merged_changes=() child_changes=()
    local selected_output_is_path=false child_output_is_path=false item
    read -r -a children <<< "$children_text"
    base_index="$index_ref"
    base_args=("${args_ref[@]}")
    base_virtual=("${_EXEC_MATCH_VIRTUAL[@]}")
    base_output=("${_EXEC_MATCHED_OUTPUT[@]}")
    base_ensures=("${ensures_ref[@]}")
    _exec_copy_implications "$implications_name" base_implications
    base_changes=("${_EXEC_IMPLICATION_CHANGE_RECORDS[@]}")
    _exec_copy_implications _EXEC_GROUP_CARDINALITY_COUNTS base_cardinality_counts
    _exec_copy_implications base_cardinality_counts merged_cardinality_counts
    selected_end="$base_index"
    selected_args=("${base_args[@]}")
    selected_virtual=("${base_virtual[@]}")
    selected_output=("${base_output[@]}")
    for child in "${children[@]}"; do
        # Each conjunct tests the same command-level position and incoming
        # implication state. Its logged changes are committed only after every
        # conjunct succeeds.
        args_ref=("${base_args[@]}")
        _EXEC_MATCH_VIRTUAL=("${base_virtual[@]}")
        index_ref="$base_index"
        _EXEC_MATCHED_OUTPUT=("${base_output[@]}")
        _exec_copy_implications base_implications "$implications_name"
        _EXEC_IMPLICATION_CHANGE_RECORDS=("${base_changes[@]}")
        _exec_rebuild_implication_change_maps _EXEC_IMPLICATION_CHANGE_RECORDS || return 2
        _exec_copy_implications base_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
        record_start=${#_EXEC_IMPLICATION_CHANGE_RECORDS[@]}
        before_child_path_count=${#_EXEC_MATCHED_PATHS[@]}
        _exec_eval_node "$child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
        status=$?
        child_matched="$_EXEC_LAST_NODE_MATCHED"
        child_match_count="$_EXEC_LAST_NODE_MATCH_COUNT"
        if (( child_match_count > maximum_match_count )); then maximum_match_count="$child_match_count"; fi
        if (( status != 0 )); then
            args_ref=("${base_args[@]}")
            _EXEC_MATCH_VIRTUAL=("${base_virtual[@]}")
            index_ref="$base_index"
            _EXEC_MATCHED_OUTPUT=("${base_output[@]}")
            _exec_copy_implications base_implications "$implications_name"
            _EXEC_IMPLICATION_CHANGE_RECORDS=("${base_changes[@]}")
            _exec_rebuild_implication_change_maps _EXEC_IMPLICATION_CHANGE_RECORDS || return 2
            _exec_copy_implications base_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
            return "$status"
        fi

        [[ "$child_matched" == true ]] && any_child_matched=true
        child_changes=("${_EXEC_IMPLICATION_CHANGE_RECORDS[@]:record_start}")
        merged_changes+=("${child_changes[@]}")
        _exec_copy_implications _EXEC_GROUP_CARDINALITY_COUNTS child_cardinality_counts
        _exec_add_group_cardinality_deltas base_cardinality_counts child_cardinality_counts merged_cardinality_counts
        child_end="$index_ref"
        child_output=("${_EXEC_MATCHED_OUTPUT[@]}")
        child_path_count=${#_EXEC_MATCHED_PATHS[@]}
        child_output_is_path=false
        if (( child_path_count > before_child_path_count )); then
            child_output_is_path=true
        fi
        if [[ "$child_output_is_path" == true && "$selected_output_is_path" != true ]] || [[ "$selected_output_is_path" != true && "$child_end" -gt "$selected_end" ]]; then
            selected_end="$child_end"
            selected_args=("${args_ref[@]}")
            selected_virtual=("${_EXEC_MATCH_VIRTUAL[@]}")
            selected_output=("${child_output[@]}")
            selected_output_is_path="$child_output_is_path"
        fi
    done

    _exec_copy_implications base_implications merged_implications
    _exec_apply_implication_changes merged_implications merged_changes || return 2
    _exec_copy_implications merged_implications "$implications_name"
    _exec_copy_implications merged_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
    _EXEC_IMPLICATION_CHANGE_RECORDS=("${base_changes[@]}" "${merged_changes[@]}")
    _exec_rebuild_implication_change_maps _EXEC_IMPLICATION_CHANGE_RECORDS || return 2

    args_ref=("${selected_args[@]}")
    _EXEC_MATCH_VIRTUAL=("${selected_virtual[@]}")
    index_ref="$selected_end"
    _EXEC_MATCHED_OUTPUT=("${selected_output[@]}")

    # Ensure effects do not disappear when another conjunct supplies the
    # consuming match. Add ensured output tokens once, at their recorded point.
    local ensure_record ensure_position ensure_value insert_position inserted_count=0 already_present
    for ensure_record in "${ensures_ref[@]}"; do
        already_present=false
        for item in "${base_ensures[@]}"; do
            if [[ "$item" == "$ensure_record" ]]; then
                already_present=true
                break
            fi
        done
        [[ "$already_present" == true ]] && continue
        ensure_position="${ensure_record%%$'\t'*}"
        ensure_value="${ensure_record#*$'\t'}"
        already_present=false
        for item in "${_EXEC_MATCHED_OUTPUT[@]}"; do
            if [[ "$item" == "$ensure_value" ]]; then
                already_present=true
                break
            fi
        done
        [[ "$already_present" == true ]] && continue
        insert_position=$((ensure_position + inserted_count))
        if (( insert_position > ${#_EXEC_MATCHED_OUTPUT[@]} )); then
            insert_position=${#_EXEC_MATCHED_OUTPUT[@]}
        fi
        _EXEC_MATCHED_OUTPUT=("${_EXEC_MATCHED_OUTPUT[@]:0:insert_position}" "$ensure_value" "${_EXEC_MATCHED_OUTPUT[@]:insert_position}")
        inserted_count=$((inserted_count + 1))
    done
    _EXEC_LAST_NODE_MATCHED="$any_child_matched"
    _EXEC_LAST_NODE_MATCH_COUNT="$maximum_match_count"
    return 0
}

_exec_eval_node() {
    local node="$1" types_name="$2" values_name="$3" children_name="$4" minima_name="$5" maxima_name="$6"
    local args_name="$7" index_name="$8" implications_name="$9" ensures_name="${10}" denied_name="${11}" filter_count_name="${12}" filter_accepted_name="${13}"
    local -n types="$types_name" values="$values_name" child_lists="$children_name" minima="$minima_name" maxima="$maxima_name"
    local -n args="$args_name" index="$index_name" implications="$implications_name" ensures="$ensures_name" denied="$denied_name" filter_count="$filter_count_name" filter_accepted="$filter_accepted_name"
    local child value type_name status item base_index best_index matched branch_denied best_denied repetitions maximum minimum start_index expression child_match_count sequence_match_count previous_child_match_count branch_match_count selected_match_count=0 token_index
    local sequence_matched=false child_matched=false
    local -A base_implications=() best_implications=() merged_implications=()
    local -A saved_implication_additions=() saved_implication_withdrawals=() before_implication_additions=() before_implication_withdrawals=()
    local -A repeat_implication_additions=() repeat_implication_withdrawals=() saved_cardinality_counts=()
    local -a base_ensures=() best_ensures=() merged_ensures=() saved_output=() best_output=() saved_args=() saved_virtual=() selected_args=() selected_virtual=()
    # Each node reports only its own match contribution. In particular, ensure
    # must not inherit a prior sibling's successful match state.
    _EXEC_LAST_NODE_MATCHED=false
    _EXEC_LAST_NODE_MATCH_COUNT=0
    case "${types[node]}" in
        atom)
            if (( index >= ${#args[@]} )); then
                return 1
            fi
            value="${args[index]}"
            local emit_output=true
            if [[ "${_EXEC_MATCH_VIRTUAL[index]:-false}" != false ]]; then
                emit_output=false
            fi
            item="${values[node]}"
            if [[ "$item" == '<'*'>' ]]; then
                type_name="${item:1:${#item}-2}"
                local -A type_implications=()
                _exec_copy_implications "$implications_name" type_implications
                case "$type_name" in
                    path:list) type_implications[R]=l ;;
                    path:read) type_implications[R]=r ;;
                    path:write) type_implications[W]=w ;;
                    path:append) type_implications[W]=a ;;
                esac
                _exec_type_matches "$type_name" "$value" type_implications
                status=$?
                if (( status == 1 )); then
                    return 1
                elif (( status != 0 && status != 2 )); then
                    return 2
                fi
                index=$((index + 1))
                if (( status == 2 )); then
                    denied=true
                    _EXEC_LAST_NODE_MATCHED=true
                    _EXEC_LAST_NODE_MATCH_COUNT=1
                    return 0
                fi
                _exec_emit_atom "$value" "$type_name" _EXEC_MATCHED_OUTPUT type_implications "$denied_name" "$filter_count_name" "$filter_accepted_name" "$emit_output"
                status=$?
                if (( status == 0 )); then
                    _EXEC_LAST_NODE_MATCHED=true
                    _EXEC_LAST_NODE_MATCH_COUNT=1
                fi
                return "$status"
            fi
            _exec_match_pattern "$item" "$value"
            status=$?
            if (( status == 2 )); then
                return 2
            fi
            if (( status != 0 )); then
                return 1
            fi
            index=$((index + 1))
            if [[ "$value" == '--' ]]; then
                _exec_apply_implications O "$implications_name" || return 2
            fi
            if [[ "$emit_output" == true ]]; then
                _EXEC_MATCHED_OUTPUT+=("$value")
            fi
            _EXEC_LAST_NODE_MATCHED=true
            _EXEC_LAST_NODE_MATCH_COUNT=1
            return 0
            ;;
        member_constraint)
            value="${_EXEC_GROUP_CARDINALITY_COUNTS[$node]:-0}"
            child="${child_lists[node]}"
            _exec_eval_node "$child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
            status=$?
            child_matched="$_EXEC_LAST_NODE_MATCHED"
            child_match_count="$_EXEC_LAST_NODE_MATCH_COUNT"
            if (( status != 0 )); then
                return "$status"
            fi
            if [[ "$child_matched" == true ]]; then
                _EXEC_GROUP_CARDINALITY_COUNTS[$node]=$((value + 1))
            fi
            _EXEC_LAST_NODE_MATCHED="$child_matched"
            _EXEC_LAST_NODE_MATCH_COUNT="$child_match_count"
            return 0
            ;;
        remainder)
            if (( index >= ${#args[@]} )); then
                return 1
            fi
            value="${args[index]}"
            if [[ "$value" != '~r'* || ${#value} -le 2 ]]; then
                return 1
            fi
            value="${value#~r}"
            if [[ -n "${values[node]}" && "${values[node]}" != "$value" ]]; then
                return 1
            fi
            index=$((index + 1))
            _EXEC_LAST_NODE_MATCHED=true
            _EXEC_LAST_NODE_MATCH_COUNT=1
            return 0
            ;;
        ensure)
            minimum="${minima[node]}"
            maximum="${maxima[node]}"
            if [[ "${values[node]}" == true ]] && { (( _EXEC_PREVIOUS_NODE_MATCH_COUNT < minimum )) || { (( maximum >= 0 )) && (( _EXEC_PREVIOUS_NODE_MATCH_COUNT > maximum )); }; }; then
                return 0
            fi
            local ensure_child ensure_value
            local -a ensure_children=()
            read -r -a ensure_children <<< "${child_lists[node]}"
            for ensure_child in "${ensure_children[@]}"; do
                ensure_value="${values[ensure_child]}"
                if (( index < ${#args[@]} )) && [[ "${args[index]}" == "$ensure_value" ]]; then
                    index=$((index + 1))
                fi
                ensures+=("${#_EXEC_MATCHED_OUTPUT[@]}"$'\t'"$ensure_value")
                _EXEC_MATCHED_OUTPUT+=("$ensure_value")
            done
            return 0
            ;;
        assume)
            minimum="${minima[node]}"
            maximum="${maxima[node]}"
            local assumed_count="${values[node]%%:*}" action_guarded="${values[node]#*:}"
            if [[ "$action_guarded" == true ]] && { (( _EXEC_PREVIOUS_NODE_MATCH_COUNT < minimum )) || { (( maximum >= 0 )) && (( _EXEC_PREVIOUS_NODE_MATCH_COUNT > maximum )); }; }; then
                return 0
            fi
            local operation_child saved_index saved_output
            local -a assumed_argv=() saved_args_for_assume=() saved_virtual_for_assume=() saved_output_for_assume=() saved_paths_for_assume=()
            local assumed_child
            read -r -a ensure_children <<< "${child_lists[node]}"
            for ((token_index=0; token_index<assumed_count; token_index++)); do
                assumed_child="${ensure_children[token_index]}"
                assumed_argv+=("${values[assumed_child]}")
            done
            operation_child="${ensure_children[assumed_count]}"
            saved_index="$index"
            saved_args_for_assume=("${args[@]}")
            saved_virtual_for_assume=("${_EXEC_MATCH_VIRTUAL[@]}")
            saved_output_for_assume=("${_EXEC_MATCHED_OUTPUT[@]}")
            saved_paths_for_assume=("${_EXEC_MATCHED_PATHS[@]}")
            args=("${assumed_argv[@]}")
            _EXEC_MATCH_VIRTUAL=()
            for ((token_index=0; token_index<${#assumed_argv[@]}; token_index++)); do _EXEC_MATCH_VIRTUAL+=(true); done
            index=0
            _EXEC_MATCHED_OUTPUT=()
            _exec_eval_node "$operation_child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
            status=$?
            args=("${saved_args_for_assume[@]}")
            _EXEC_MATCH_VIRTUAL=("${saved_virtual_for_assume[@]}")
            index="$saved_index"
            _EXEC_MATCHED_OUTPUT=("${saved_output_for_assume[@]}")
            _EXEC_MATCHED_PATHS=("${saved_paths_for_assume[@]}")
            _EXEC_LAST_NODE_MATCHED=false
            _EXEC_LAST_NODE_MATCH_COUNT=0
            return "$status"
            ;;
        effect)
            child="${child_lists[node]}"
            _exec_eval_node "$child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
            status=$?
            child_matched="$_EXEC_LAST_NODE_MATCHED"
            child_match_count="$_EXEC_LAST_NODE_MATCH_COUNT"
            if (( status != 0 )); then
                return "$status"
            fi
            expression="${values[node]}"
            _exec_apply_implications "$expression" "$implications_name" || return 2
            _EXEC_LAST_NODE_MATCHED="$child_matched"
            _EXEC_LAST_NODE_MATCH_COUNT="$child_match_count"
            return 0
            ;;
        negate)
            child="${child_lists[node]}"
            base_index="$index"
            local saved_path_proposed="$_EXEC_PATH_PROPOSED" saved_denied="$denied" saved_filter_count="$filter_count" saved_filter_accepted="$filter_accepted"
            local -a saved_type_messages=("${_EXEC_TYPE_DENIAL_MESSAGES[@]}") saved_paths=("${_EXEC_MATCHED_PATHS[@]}") probe_messages=()
            _exec_copy_implications _EXEC_IMPLICATION_ADDITIONS saved_implication_additions
            _exec_copy_implications _EXEC_IMPLICATION_WITHDRAWALS saved_implication_withdrawals
            _exec_copy_implications _EXEC_GROUP_CARDINALITY_COUNTS saved_cardinality_counts
            saved_output=("${_EXEC_MATCHED_OUTPUT[@]}")
            saved_args=("${args[@]}")
            saved_virtual=("${_EXEC_MATCH_VIRTUAL[@]}")
            _exec_copy_implications "$implications_name" base_implications
            base_ensures=("${ensures[@]}")
            _exec_eval_node "$child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
            status=$?
            if (( status == 2 )); then
                probe_messages=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:${#saved_type_messages[@]}}")
            fi
            index="$base_index"
            args=("${saved_args[@]}")
            _EXEC_MATCH_VIRTUAL=("${saved_virtual[@]}")
            _EXEC_MATCHED_OUTPUT=("${saved_output[@]}")
            _EXEC_MATCHED_PATHS=("${saved_paths[@]}")
            _EXEC_TYPE_DENIAL_MESSAGES=("${saved_type_messages[@]}")
            _exec_copy_implications base_implications "$implications_name"
            ensures=("${base_ensures[@]}")
            denied="$saved_denied"
            filter_count="$saved_filter_count"
            filter_accepted="$saved_filter_accepted"
            _EXEC_PATH_PROPOSED="$saved_path_proposed"
            _exec_copy_implications saved_implication_additions _EXEC_IMPLICATION_ADDITIONS
            _exec_copy_implications saved_implication_withdrawals _EXEC_IMPLICATION_WITHDRAWALS
            _exec_copy_implications saved_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
            if (( status == 1 )); then
                _EXEC_LAST_NODE_MATCHED=true
                _EXEC_LAST_NODE_MATCH_COUNT=1
                return 0
            fi
            if (( status == 2 )); then
                _EXEC_TYPE_DENIAL_MESSAGES+=("${probe_messages[@]}")
                return 2
            fi
            return 1
            ;;
        sequence)
            sequence_matched=false
            sequence_match_count=0
            previous_child_match_count=0
            for child in ${child_lists[node]}; do
                _EXEC_PREVIOUS_NODE_MATCH_COUNT="$previous_child_match_count"
                _exec_eval_node "$child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
                status=$?
                (( status == 0 )) || return "$status"
                child_match_count="$_EXEC_LAST_NODE_MATCH_COUNT"
                previous_child_match_count="$child_match_count"
                sequence_match_count=$((sequence_match_count + child_match_count))
                [[ "$_EXEC_LAST_NODE_MATCHED" == true ]] && sequence_matched=true
            done
            _EXEC_LAST_NODE_MATCHED="$sequence_matched"
            _EXEC_LAST_NODE_MATCH_COUNT="$sequence_match_count"
            return 0
            ;;
        conjunction)
            _exec_eval_conjunction_order "${child_lists[node]}" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
            return $?
            ;;
        alternative)
            base_index="$index"
            _exec_copy_implications "$implications_name" base_implications
            base_ensures=("${ensures[@]}")
            saved_output=("${_EXEC_MATCHED_OUTPUT[@]}")
            local -a saved_paths=("${_EXEC_MATCHED_PATHS[@]}") selected_paths=()
            saved_args=("${args[@]}")
            saved_virtual=("${_EXEC_MATCH_VIRTUAL[@]}")
            selected_args=()
            selected_virtual=()
            local base_denied="$denied" base_filter_count="$filter_count" base_filter_accepted="$filter_accepted"
            local base_path_proposed="$_EXEC_PATH_PROPOSED" merged_path_proposed="$_EXEC_PATH_PROPOSED"
            local base_denial_count=${#_EXEC_TYPE_DENIAL_MESSAGES[@]}
            local any_match=false any_neutral_ensure=false branch_matched=false neutral_selected=false any_permitted=false selected_index="$base_index" selected_denied=false selected_branch=false neutral_index="$base_index"
            local -a neutral_args=() neutral_virtual=() neutral_output=()
            local selected_filter_count="$base_filter_count" selected_filter_accepted="$base_filter_accepted"
            local ensure_record ensure_position ensure_value insert_position inserted_count=0 already_present
            local -A outer_implication_additions=() outer_implication_withdrawals=() merged_implication_additions=() merged_implication_withdrawals=()
            local -A base_cardinality_counts=() merged_cardinality_counts=() branch_cardinality_counts=()
            _exec_copy_implications _EXEC_GROUP_CARDINALITY_COUNTS base_cardinality_counts
            _exec_copy_implications base_cardinality_counts merged_cardinality_counts
            _exec_copy_implications _EXEC_IMPLICATION_ADDITIONS outer_implication_additions
            _exec_copy_implications _EXEC_IMPLICATION_WITHDRAWALS outer_implication_withdrawals
            local branch_index_var="_EXEC_ALT_${node}_index" branch_implications_var="_EXEC_ALT_${node}_implications" branch_ensures_var="_EXEC_ALT_${node}_ensures"
            local branch_denied_var="_EXEC_ALT_${node}_denied" branch_filter_count_var="_EXEC_ALT_${node}_filter_count" branch_filter_accepted_var="_EXEC_ALT_${node}_filter_accepted"
            local "$branch_index_var" "$branch_denied_var" "$branch_filter_count_var" "$branch_filter_accepted_var"
            local -A "$branch_implications_var"
            local -a "$branch_ensures_var"
            local -n branch_index_ref="$branch_index_var" branch_denied_ref="$branch_denied_var" branch_filter_count_ref="$branch_filter_count_var" branch_filter_accepted_ref="$branch_filter_accepted_var"
            local -n branch_implications_ref="$branch_implications_var" branch_ensures_ref="$branch_ensures_var"
            local -a merged_denial_messages=() selected_output=("${saved_output[@]}") selected_ensures=("${base_ensures[@]}")
            merged_implications=()
            merged_ensures=("${base_ensures[@]}")
            for child in ${child_lists[node]}; do
                branch_index_ref="$base_index"
                branch_denied_ref="$base_denied"
                branch_filter_count_ref="$base_filter_count"
                _EXEC_PATH_PROPOSED="$base_path_proposed"
                branch_filter_accepted_ref="$base_filter_accepted"
                _exec_copy_implications base_implications "$branch_implications_var"
                _exec_copy_implications base_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
                _EXEC_IMPLICATION_ADDITIONS=()
                _EXEC_IMPLICATION_WITHDRAWALS=()
                branch_ensures_ref=("${base_ensures[@]}")
                local -a branch_output=("${saved_output[@]}") branch_denial_messages=()
                args=("${saved_args[@]}")
                _EXEC_MATCH_VIRTUAL=("${saved_virtual[@]}")
                _EXEC_MATCHED_OUTPUT=("${branch_output[@]}")
                _EXEC_MATCHED_PATHS=("${saved_paths[@]}")
                _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:base_denial_count}")
                _exec_eval_node "$child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$branch_index_var" "$branch_implications_var" "$branch_ensures_var" "$branch_denied_var" "$branch_filter_count_var" "$branch_filter_accepted_var"
                status=$?
                branch_matched="$_EXEC_LAST_NODE_MATCHED"
                branch_match_count="$_EXEC_LAST_NODE_MATCH_COUNT"
                if (( status == 2 )); then
                    local -a failed_branch_messages=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:base_denial_count}")
                    _EXEC_MATCHED_OUTPUT=("${saved_output[@]}")
                    _EXEC_MATCHED_PATHS=("${saved_paths[@]}")
                    args=("${saved_args[@]}")
                    _EXEC_MATCH_VIRTUAL=("${saved_virtual[@]}")
                    _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:base_denial_count}" "${failed_branch_messages[@]}")
                    index="$base_index"
                    denied="$base_denied"
                    _EXEC_PATH_PROPOSED="$base_path_proposed"
                    filter_count="$base_filter_count"
                    filter_accepted="$base_filter_accepted"
                    _exec_copy_implications base_implications "$implications_name"
                    _exec_copy_implications base_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
                    _exec_copy_implications outer_implication_additions _EXEC_IMPLICATION_ADDITIONS
                    _exec_copy_implications outer_implication_withdrawals _EXEC_IMPLICATION_WITHDRAWALS
                    ensures=("${base_ensures[@]}")
                    return 2
                fi
                if (( status == 0 )); then
                    _exec_copy_implications _EXEC_GROUP_CARDINALITY_COUNTS branch_cardinality_counts
                    _exec_add_group_cardinality_deltas base_cardinality_counts branch_cardinality_counts merged_cardinality_counts
                    if [[ "$branch_matched" == true ]]; then
                        any_match=true
                    elif ((${#branch_ensures_ref[@]} > ${#base_ensures[@]})) && [[ "$neutral_selected" != true ]]; then
                        any_neutral_ensure=true
                        neutral_selected=true
                        neutral_index="$branch_index_ref"
                        neutral_args=("${args[@]}")
                        neutral_virtual=("${_EXEC_MATCH_VIRTUAL[@]}")
                        neutral_output=("${_EXEC_MATCHED_OUTPUT[@]}")
                    fi
                    if [[ "$_EXEC_PATH_PROPOSED" == true ]]; then
                        merged_path_proposed=true
                    fi
                    for item in "${!_EXEC_IMPLICATION_WITHDRAWALS[@]}"; do
                        merged_implication_withdrawals["$item"]=1
                    done
                    for item in "${!_EXEC_IMPLICATION_ADDITIONS[@]}"; do
                        _exec_merge_implication_value merged_implication_additions "$item" "${_EXEC_IMPLICATION_ADDITIONS[$item]}" || return 2
                    done
                    for item in "${branch_ensures_ref[@]}"; do
                        already_present=false
                        for value in "${merged_ensures[@]}"; do
                            if [[ "$value" == "$item" ]]; then already_present=true; break; fi
                        done
                        [[ "$already_present" == true ]] || merged_ensures+=("$item")
                    done
                    if (( ${#_EXEC_TYPE_DENIAL_MESSAGES[@]} > base_denial_count )); then
                        branch_denial_messages=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:base_denial_count}")
                        merged_denial_messages+=("${branch_denial_messages[@]}")
                    fi
                    if [[ "$branch_matched" == true ]]; then
                        if [[ "$base_denied" != true && "$branch_denied_ref" != true ]]; then
                            if [[ "$any_permitted" != true || "$branch_index_ref" -gt "$selected_index" ]]; then
                                selected_index="$branch_index_ref"
                                selected_match_count="$branch_match_count"
                                selected_output=("${_EXEC_MATCHED_OUTPUT[@]}")
                                selected_paths=("${_EXEC_MATCHED_PATHS[@]}")
                                selected_ensures=("${branch_ensures_ref[@]}")
                                selected_args=("${args[@]}")
                                selected_virtual=("${_EXEC_MATCH_VIRTUAL[@]}")
                                selected_filter_count="$branch_filter_count_ref"
                                selected_filter_accepted="$branch_filter_accepted_ref"
                                selected_denied=false
                                selected_branch=true
                            fi
                            any_permitted=true
                        elif [[ "$any_permitted" != true && ( "$selected_branch" != true || "$branch_index_ref" -gt "$selected_index" ) ]]; then
                            selected_index="$branch_index_ref"
                            selected_match_count="$branch_match_count"
                            selected_output=("${_EXEC_MATCHED_OUTPUT[@]}")
                            selected_ensures=("${branch_ensures_ref[@]}")
                            selected_args=("${args[@]}")
                            selected_virtual=("${_EXEC_MATCH_VIRTUAL[@]}")
                            selected_filter_count="$branch_filter_count_ref"
                            selected_filter_accepted="$branch_filter_accepted_ref"
                            selected_denied=true
                            selected_branch=true
                        fi
                    fi
                fi
            done
            if [[ "$any_match" != true ]]; then
                _EXEC_MATCHED_OUTPUT=("${saved_output[@]}")
                _EXEC_MATCHED_PATHS=("${saved_paths[@]}")
                args=("${saved_args[@]}")
                _EXEC_MATCH_VIRTUAL=("${saved_virtual[@]}")
                _EXEC_PATH_PROPOSED="$base_path_proposed"
                _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:base_denial_count}")
                index="$base_index"
                denied="$base_denied"
                filter_count="$base_filter_count"
                filter_accepted="$base_filter_accepted"
                _exec_copy_implications base_implications "$implications_name"
                _exec_copy_implications base_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
                _exec_copy_implications outer_implication_additions _EXEC_IMPLICATION_ADDITIONS
                _exec_copy_implications outer_implication_withdrawals _EXEC_IMPLICATION_WITHDRAWALS
                if [[ "$any_neutral_ensure" == true ]]; then
                    args=("${neutral_args[@]}")
                    _EXEC_MATCH_VIRTUAL=("${neutral_virtual[@]}")
                    index="$neutral_index"
                    _EXEC_MATCHED_OUTPUT=("${neutral_output[@]}")
                    ensures=("${merged_ensures[@]}")
                    _EXEC_LAST_NODE_MATCHED=false
                    _EXEC_LAST_NODE_MATCH_COUNT=0
                    return 0
                fi
                ensures=("${base_ensures[@]}")
                _EXEC_LAST_NODE_MATCHED=false
                _EXEC_LAST_NODE_MATCH_COUNT=0
                return 1
            fi
            # Alternatives are independent: retain implications and ensures
            # from every matching branch, while argv consumption/output follows
            # the successful branch that matched furthest.
            inserted_count=0
            for ensure_record in "${merged_ensures[@]}"; do
                already_present=false
                for item in "${selected_ensures[@]}"; do
                    if [[ "$item" == "$ensure_record" ]]; then already_present=true; break; fi
                done
                [[ "$already_present" == true ]] && continue
                ensure_position="${ensure_record%%$'\t'*}"
                ensure_value="${ensure_record#*$'\t'}"
                insert_position=$((ensure_position + inserted_count))
                if (( insert_position < ${#selected_output[@]} )) && [[ "${selected_output[insert_position]}" == "$ensure_value" ]]; then
                    continue
                fi
                if (( insert_position > ${#selected_output[@]} )); then insert_position=${#selected_output[@]}; fi
                selected_output=("${selected_output[@]:0:insert_position}" "$ensure_value" "${selected_output[@]:insert_position}")
                inserted_count=$((inserted_count + 1))
            done
            _exec_copy_implications base_implications merged_implications
            for item in "${!merged_implication_withdrawals[@]}"; do
                unset 'merged_implications[$item]'
            done
            for item in "${!merged_implication_additions[@]}"; do
                _exec_merge_implication_value merged_implications "$item" "${merged_implication_additions[$item]}" || return 2
            done
            _exec_copy_implications outer_implication_additions _EXEC_IMPLICATION_ADDITIONS
            _exec_copy_implications outer_implication_withdrawals _EXEC_IMPLICATION_WITHDRAWALS
            for item in "${!merged_implication_withdrawals[@]}"; do
                _EXEC_IMPLICATION_WITHDRAWALS["$item"]=1
                unset '_EXEC_IMPLICATION_ADDITIONS[$item]'
            done
            for item in "${!merged_implication_additions[@]}"; do
                _exec_merge_implication_value _EXEC_IMPLICATION_ADDITIONS "$item" "${merged_implication_additions[$item]}" || return 2
            done
            index="$selected_index"
            args=("${selected_args[@]}")
            _EXEC_MATCH_VIRTUAL=("${selected_virtual[@]}")
            _EXEC_MATCHED_OUTPUT=("${selected_output[@]}")
            _EXEC_MATCHED_PATHS=("${selected_paths[@]}")
            _EXEC_PATH_PROPOSED="$merged_path_proposed"
            _exec_copy_implications merged_implications "$implications_name"
            _exec_copy_implications merged_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
            ensures=("${merged_ensures[@]}")
            filter_count="$selected_filter_count"
            filter_accepted="$selected_filter_accepted"
            _EXEC_LAST_NODE_MATCHED=true
            _EXEC_LAST_NODE_MATCH_COUNT="$selected_match_count"
            if [[ "$base_denied" == true || "$any_permitted" != true ]]; then
                denied=true
                _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:base_denial_count}" "${merged_denial_messages[@]}")
            else
                denied="$base_denied"
                _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:base_denial_count}")
            fi
            return 0
            ;;
        repeat)
            child="${child_lists[node]}"
            minimum="${minima[node]}"
            maximum="${maxima[node]}"
            repetitions=0
            start_index="$index"
            local repeat_denied="$denied" repeat_filter_count="$filter_count" repeat_filter_accepted="$filter_accepted"
            local repeat_path_proposed="$_EXEC_PATH_PROPOSED"
            local repeat_output_count=${#_EXEC_MATCHED_OUTPUT[@]} repeat_denial_count=${#_EXEC_TYPE_DENIAL_MESSAGES[@]}
            local -A repeat_implications=()
            local -a repeat_ensures=("${ensures[@]}")
            _exec_copy_implications "$implications_name" repeat_implications
            _exec_copy_implications _EXEC_IMPLICATION_ADDITIONS repeat_implication_additions
            _exec_copy_implications _EXEC_IMPLICATION_WITHDRAWALS repeat_implication_withdrawals
            local -a repeat_args=("${args[@]}") repeat_virtual=("${_EXEC_MATCH_VIRTUAL[@]}") repeat_paths=("${_EXEC_MATCHED_PATHS[@]}") group_cardinality_members=()
            local -A repeat_cardinality_counts=() before_cardinality_counts=()
            local cluster_end=0 cluster_count=0 cardinality_member cardinality_count cardinality_minimum cardinality_maximum cardinality_failed=false
            if [[ "${types[node]}" == repeat && "${values[node]}" == group ]]; then
                _exec_collect_group_cardinality_members "$child" "$types_name" "$values_name" "$children_name" group_cardinality_members
                if ((${#group_cardinality_members[@]} > 0)); then
                    _exec_copy_implications _EXEC_GROUP_CARDINALITY_COUNTS repeat_cardinality_counts
                    for cardinality_member in "${group_cardinality_members[@]}"; do
                        _EXEC_GROUP_CARDINALITY_COUNTS[$cardinality_member]=0
                    done
                fi
            fi
            while (( maximum < 0 || repetitions < maximum )); do
                if [[ "${types[node]}" == repeat && "${values[node]}" == group && "${implications[H]+present}" == present ]]; then
                    if (( cluster_end <= index )); then
                        cluster_end=0
                        if (( index < ${#args[@]} )) && ! _exec_ast_has_literal "$child" "${args[index]}" "$types_name" "$values_name" "$children_name"; then
                            if _exec_expand_short_option_cluster "$args_name" "$index" cluster_count; then
                                cluster_end=$((index + cluster_count))
                            else
                                status=$?
                                if (( status == 2 )); then
                                    return 2
                                fi
                            fi
                        fi
                    fi
                elif (( cluster_end > index )); then
                    _exec_collapse_short_option_remainder "$args_name" "$index" "$cluster_end" || return 2
                    cluster_end=0
                fi
                local before_index="$index" before_denied="$denied" before_filter_count="$filter_count" before_filter_accepted="$filter_accepted"
                local before_path_proposed="$_EXEC_PATH_PROPOSED"
                local before_output_count=${#_EXEC_MATCHED_OUTPUT[@]} before_denial_count=${#_EXEC_TYPE_DENIAL_MESSAGES[@]}
                local -A before_implications=()
                local -a before_ensures=("${ensures[@]}")
                _exec_copy_implications "$implications_name" before_implications
                _exec_copy_implications _EXEC_IMPLICATION_ADDITIONS before_implication_additions
                _exec_copy_implications _EXEC_IMPLICATION_WITHDRAWALS before_implication_withdrawals
                local -a before_args=("${args[@]}") before_virtual=("${_EXEC_MATCH_VIRTUAL[@]}") before_paths=("${_EXEC_MATCHED_PATHS[@]}")
                _exec_copy_implications _EXEC_GROUP_CARDINALITY_COUNTS before_cardinality_counts
                _exec_eval_node "$child" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" "$args_name" "$index_name" "$implications_name" "$ensures_name" "$denied_name" "$filter_count_name" "$filter_accepted_name"
                status=$?
                child_matched="$_EXEC_LAST_NODE_MATCHED"
                if (( status != 0 )); then
                    local -a failed_repeat_messages=()
                    if (( status == 2 )); then
                        failed_repeat_messages=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:before_denial_count}")
                    fi
                    index="$before_index"
                    args=("${before_args[@]}")
                    _EXEC_MATCH_VIRTUAL=("${before_virtual[@]}")
                    _EXEC_MATCHED_PATHS=("${before_paths[@]}")
                    denied="$before_denied"
                    _EXEC_PATH_PROPOSED="$before_path_proposed"
                    filter_count="$before_filter_count"
                    filter_accepted="$before_filter_accepted"
                    _exec_copy_implications before_implications "$implications_name"
                    _exec_copy_implications before_implication_additions _EXEC_IMPLICATION_ADDITIONS
                    _exec_copy_implications before_implication_withdrawals _EXEC_IMPLICATION_WITHDRAWALS
                    _exec_copy_implications before_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
                    ensures=("${before_ensures[@]}")
                    _EXEC_MATCHED_OUTPUT=("${_EXEC_MATCHED_OUTPUT[@]:0:before_output_count}")
                    _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:before_denial_count}")
                    if (( status == 2 )); then
                        index="$start_index"
                        denied="$repeat_denied"
                        filter_count="$repeat_filter_count"
                        filter_accepted="$repeat_filter_accepted"
                        _exec_copy_implications repeat_implications "$implications_name"
                        _exec_copy_implications repeat_implication_additions _EXEC_IMPLICATION_ADDITIONS
                        _exec_copy_implications repeat_implication_withdrawals _EXEC_IMPLICATION_WITHDRAWALS
                        _exec_copy_implications repeat_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
                        ensures=("${repeat_ensures[@]}")
                        args=("${repeat_args[@]}")
                        _EXEC_MATCH_VIRTUAL=("${repeat_virtual[@]}")
                        _EXEC_MATCHED_PATHS=("${repeat_paths[@]}")
                        _EXEC_PATH_PROPOSED="$repeat_path_proposed"
                        _EXEC_MATCHED_OUTPUT=("${_EXEC_MATCHED_OUTPUT[@]:0:repeat_output_count}")
                        _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:repeat_denial_count}" "${failed_repeat_messages[@]}")
                        return 2
                    fi
                    break
                fi
                if [[ "$child_matched" != true ]]; then
                    break
                fi
                repetitions=$((repetitions + 1))
                if (( index == before_index || maximum == 1 )); then
                    break
                fi
            done
            if (( cluster_end > index )); then
                _exec_collapse_short_option_remainder "$args_name" "$index" "$cluster_end" || return 2
            fi
            if ((${#group_cardinality_members[@]} > 0)); then
                for cardinality_member in "${group_cardinality_members[@]}"; do
                    cardinality_count="${_EXEC_GROUP_CARDINALITY_COUNTS[$cardinality_member]:-0}"
                    cardinality_minimum="${minima[cardinality_member]}"
                    cardinality_maximum="${maxima[cardinality_member]}"
                    if (( cardinality_count < cardinality_minimum )) || { (( cardinality_maximum >= 0 )) && (( cardinality_count > cardinality_maximum )); }; then
                        cardinality_failed=true
                        break
                    fi
                done
            fi
            if (( repetitions < minimum )) || [[ "$cardinality_failed" == true ]]; then
                index="$start_index"
                denied="$repeat_denied"
                filter_count="$repeat_filter_count"
                filter_accepted="$repeat_filter_accepted"
                _exec_copy_implications repeat_implications "$implications_name"
                _exec_copy_implications repeat_implication_additions _EXEC_IMPLICATION_ADDITIONS
                _exec_copy_implications repeat_implication_withdrawals _EXEC_IMPLICATION_WITHDRAWALS
                _exec_copy_implications repeat_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
                ensures=("${repeat_ensures[@]}")
                args=("${repeat_args[@]}")
                _EXEC_MATCH_VIRTUAL=("${repeat_virtual[@]}")
                _EXEC_MATCHED_PATHS=("${repeat_paths[@]}")
                _EXEC_PATH_PROPOSED="$repeat_path_proposed"
                _EXEC_MATCHED_OUTPUT=("${_EXEC_MATCHED_OUTPUT[@]:0:repeat_output_count}")
                _EXEC_TYPE_DENIAL_MESSAGES=("${_EXEC_TYPE_DENIAL_MESSAGES[@]:0:repeat_denial_count}")
                return 1
            fi
            if ((${#group_cardinality_members[@]} > 0)); then
                _exec_copy_implications repeat_cardinality_counts _EXEC_GROUP_CARDINALITY_COUNTS
            fi
            if (( repetitions > 0 )); then
                _EXEC_LAST_NODE_MATCHED=true
            else
                _EXEC_LAST_NODE_MATCHED=false
            fi
            _EXEC_LAST_NODE_MATCH_COUNT="$repetitions"
            return 0
            ;;
        *)
            return 2
            ;;
    esac
}

_exec_rule_command_matches() {
    local rule="$1" command="$2" reason_name="$3" body suffix leading_command status
    local -n reason_ref="$reason_name"
    reason_ref=""
    if ! approval_rule_split_suffix "$rule" body suffix; then
        reason_ref="invalid rule suffix"
        return 2
    fi
    read -r leading_command _ <<< "$body"
    if [[ -z "$leading_command" ]]; then
        reason_ref="missing leading command pattern"
        return 2
    fi
    case "$leading_command" in
        '['*|'{'*|'<'*|'!'|'~e'|'~ensure'|'~a'|'~assume'|'|'|'&'|'=>')
            reason_ref="leading groups, types, and operators are not allowed"
            return 2
            ;;
    esac
    _exec_match_pattern "$leading_command" "$command"
    status=$?
    if (( status == 2 )); then
        reason_ref="invalid leading command regular expression"
    fi
    return "$status"
}

_exec_compile_rule() {
    local rule="$1" reason_name="$2" rule_index="$3" body suffix ast_root
    local types_name="_EXEC_RULE_AST_TYPES_${3}" values_name="_EXEC_RULE_AST_VALUES_${3}"
    local children_name="_EXEC_RULE_AST_CHILDREN_${3}" minima_name="_EXEC_RULE_AST_MINIMA_${3}" maxima_name="_EXEC_RULE_AST_MAXIMA_${3}"
    local -n reason_ref="$reason_name"
    local -a spec_tokens=() node_types=() node_values=() node_children=() node_minima=() node_maxima=()
    reason_ref="suffix"
    if ! approval_rule_split_suffix "$rule" body suffix; then
        return 1
    fi
    case "$suffix" in
        exec|deny|propose) ;;
        *) return 1 ;;
    esac
    reason_ref="lex"
    if ! _exec_lex "$body" spec_tokens; then
        return 1
    fi
    if ((${#spec_tokens[@]} == 0)); then
        reason_ref="empty specification"
        return 1
    fi
    reason_ref="parse"
    _EXEC_PARSE_DETAIL=""
    if ! _exec_parse_spec_iterative spec_tokens node_types node_values node_children node_minima node_maxima ast_root; then
        if [[ -n "$_EXEC_PARSE_DETAIL" ]]; then
            reason_ref="parse: $_EXEC_PARSE_DETAIL"
        fi
        return 1
    fi
    declare -g -a "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name"
    local -n stored_types="$types_name" stored_values="$values_name" stored_children="$children_name" stored_minima="$minima_name" stored_maxima="$maxima_name"
    stored_types=("${node_types[@]}")
    stored_values=("${node_values[@]}")
    stored_children=("${node_children[@]}")
    stored_minima=("${node_minima[@]}")
    stored_maxima=("${node_maxima[@]}")
    _EXEC_RULE_ROOTS+=("$ast_root")
    case "$suffix" in
        exec) _EXEC_RULE_POLICIES+=(allow) ;;
        deny) _EXEC_RULE_POLICIES+=(deny) ;;
        propose) _EXEC_RULE_POLICIES+=(propose) ;;
    esac
    _EXEC_RULE_BODIES+=("$body")
}

_exec_load_approval_rules() {
    local command="$1"
    if [[ "$_EXEC_APPROVAL_RULES_LOADED" == true && "$_EXEC_APPROVAL_RULES_COMMAND" == "$command" ]]; then
        return 0
    fi
    local session_path cache_file rule compile_error candidate_status rule_index old_index
    for ((old_index=0; old_index<${#_EXEC_RULE_ROOTS[@]}; old_index++)); do
        unset -v "_EXEC_RULE_AST_TYPES_${old_index}" "_EXEC_RULE_AST_VALUES_${old_index}" "_EXEC_RULE_AST_CHILDREN_${old_index}" "_EXEC_RULE_AST_MINIMA_${old_index}" "_EXEC_RULE_AST_MAXIMA_${old_index}"
    done
    _EXEC_RULE_BODIES=()
    _EXEC_RULE_POLICIES=()
    _EXEC_RULE_ROOTS=()
    _EXEC_APPROVAL_RULES_LOADED=false
    session_path="$(resolve_session_path)"
    if [[ -z "$session_path" ]]; then
        return 1
    fi
    cache_file="$session_path/exec-approval.rules"
    if [[ -f "$cache_file" ]]; then
        while IFS= read -r rule || [[ -n "$rule" ]]; do
            if approval_rule_parse_line "$rule" rule; then
                _exec_rule_command_matches "$rule" "$command" compile_error
                candidate_status=$?
                if (( candidate_status == 1 )); then
                    continue
                elif (( candidate_status != 0 )); then
                    printf '[WARNING] Skipping invalid execution approval rule (%s) in %s: %s\n' "$compile_error" "$cache_file" "$rule" >&2
                    continue
                fi
                rule_index=${#_EXEC_RULE_BODIES[@]}
                if ! _exec_compile_rule "$rule" compile_error "$rule_index"; then
                    printf '[WARNING] Skipping invalid execution approval rule (%s) in %s: %s\n' "$compile_error" "$cache_file" "$rule" >&2
                    continue
                fi
            fi
        done < "$cache_file" || return 1
    fi
    _EXEC_APPROVAL_RULES_COMMAND="$command"
    _EXEC_APPROVAL_RULES_LOADED=true
}

_exec_rule_matches() {
    local rule_index="$1" command="$2" path_denied_name="$3" filter_count_name="$4" filter_accepted_name="$5"
    shift 5
    local -n path_denied="$path_denied_name" filter_count="$filter_count_name" filter_accepted="$filter_accepted_name"
    local types_name="_EXEC_RULE_AST_TYPES_${rule_index}" values_name="_EXEC_RULE_AST_VALUES_${rule_index}"
    local children_name="_EXEC_RULE_AST_CHILDREN_${rule_index}" minima_name="_EXEC_RULE_AST_MINIMA_${rule_index}" maxima_name="_EXEC_RULE_AST_MAXIMA_${rule_index}"
    local -a argv=("$command" "$@")
    local argument_index=0 ast_root="${_EXEC_RULE_ROOTS[rule_index]}" status minimum=1 arg_slot
    local -a prior_denials=() active_ensures=()
    local -A active_implications=([F]=1 [R]=r [H]=1)
    local denied_by_type=false path_filter_count=0 path_filter_accepted=0
    prior_denials=("${_EXEC_TYPE_DENIAL_MESSAGES[@]}")
    _EXEC_TYPE_DENIAL_MESSAGES=()
    _EXEC_MATCHED_OUTPUT=()
    _EXEC_MATCHED_PATHS=()
    _EXEC_MATCH_VIRTUAL=()
    for ((arg_slot=0; arg_slot<${#argv[@]}; arg_slot++)); do
        _EXEC_MATCH_VIRTUAL+=(false)
    done
    path_denied=false
    filter_count=0
    filter_accepted=0
    _EXEC_PARSE_DETAIL=""
    _EXEC_PATH_PROPOSED=false
    _EXEC_IMPLICATION_ADDITIONS=()
    _EXEC_IMPLICATION_WITHDRAWALS=()
    _EXEC_GROUP_CARDINALITY_COUNTS=()
    _EXEC_TRACK_IMPLICATION_CHANGES=true
    _exec_eval_node "$ast_root" "$types_name" "$values_name" "$children_name" "$minima_name" "$maxima_name" argv argument_index active_implications active_ensures denied_by_type path_filter_count path_filter_accepted
    status=$?
    _EXEC_TRACK_IMPLICATION_CHANGES=false
    if (( status != 0 )); then
        if (( status == 2 )); then
            _EXEC_TYPE_DENIAL_MESSAGES=("${prior_denials[@]}" "${_EXEC_TYPE_DENIAL_MESSAGES[@]}")
        else
            _EXEC_TYPE_DENIAL_MESSAGES=("${prior_denials[@]}")
        fi
        return "$status"
    fi
    if (( argument_index != ${#argv[@]} )); then
        _EXEC_TYPE_DENIAL_MESSAGES=("${prior_denials[@]}")
        return 1
    fi
    if [[ -v active_implications[F] ]]; then
        minimum="${active_implications[F]}"
    fi
    if (( path_filter_count > 0 && path_filter_accepted < minimum )); then
        denied_by_type=true
    fi
    path_denied="$denied_by_type"
    # The executable name is matched but is not returned as an argument.
    if ((${#_EXEC_MATCHED_OUTPUT[@]} > 0)); then
        _EXEC_MATCHED_OUTPUT=("${_EXEC_MATCHED_OUTPUT[@]:1}")
    fi
    _EXEC_TYPE_DENIAL_MESSAGES=("${prior_denials[@]}" "${_EXEC_TYPE_DENIAL_MESSAGES[@]}")
    if [[ "$denied_by_type" == true ]]; then
        return 3
    fi
    if [[ "$_EXEC_PATH_PROPOSED" == true ]]; then
        return 5
    fi
    return 0
}

# Resolve execution approval rules in file order. A matching :deny or :propose
# rule is terminal. Matching :exec rules are aggregated after the scan; path
# lists from their permitted results must agree or the result is propose.
# Matcher status 5 denotes a fully matching rule whose file-policy check
# produced propose.
exec_approval_decision() {
    local decision_name="$1" args_name="$2"
    local -n decision_ref="$decision_name" args_ref="$args_name"
    decision_ref=propose
    args_ref=()
    _EXEC_TYPE_DENIAL_MESSAGES=()
    _EXEC_FILE_DECISION_CACHE=()
    _EXEC_FILE_DECISION_MESSAGES_CACHE=()
    shift 2
    (($# > 0)) || return 0
    local command="$1" rule_index status policy rule_suffix rule_text candidate_path_denied=false candidate_recursive_deny=false message
    local exec_allow=false exec_deny=false exec_propose=false exec_matched=false exec_selected=false terminal_matched=false
    local paths_baseline_set=false paths_disagree=false path_index
    local -a call_args=() selected_exec_args=() selected_exec_paths=() selected_exec_messages=() candidate_messages=() candidate_paths=()
    local -a paths_baseline=()
    shift
    call_args=("$@")
    _exec_load_approval_rules "$command" || return 2
    for ((rule_index=0; rule_index<${#_EXEC_RULE_BODIES[@]}; rule_index++)); do
        candidate_path_denied=false
        local candidate_filter_count=0 candidate_filter_accepted=0
        policy="${_EXEC_RULE_POLICIES[rule_index]}"
        _EXEC_TYPE_DENIAL_MESSAGES=()
        _exec_rule_matches "$rule_index" "$command" candidate_path_denied candidate_filter_count candidate_filter_accepted "${call_args[@]}"
        status=$?
        candidate_messages=("${_EXEC_TYPE_DENIAL_MESSAGES[@]}")
        if (( status == 4 )); then
            case "$policy" in
                allow) rule_suffix=exec ;;
                deny) rule_suffix=deny ;;
                propose) rule_suffix=propose ;;
            esac
            rule_text="${_EXEC_RULE_BODIES[rule_index]}:$rule_suffix"
            printf '[WARNING] Skipping invalid execution approval rule (%s): %s\n' "$_EXEC_PARSE_DETAIL" "$rule_text" >&2
            continue
        elif (( status == 2 )); then
            # A checker error aborts the decision; its captured message is
            # relevant even though no rule can be selected.
            _EXEC_TYPE_DENIAL_MESSAGES=("${candidate_messages[@]}")
            for message in "${_EXEC_TYPE_DENIAL_MESSAGES[@]}"; do printf '%s\n' "$message" >&2; done
            return 2
        elif (( status == 1 )); then
            continue
        fi

        candidate_recursive_deny=false
        if (( status == 3 )); then
            for message in "${candidate_messages[@]}"; do
                if [[ "$message" == "[ERROR] Recursive access to "* || "$message" == "[WARNING] Recursive access to "* ]]; then
                    candidate_recursive_deny=true
                    break
                fi
            done
        fi
        if [[ "$candidate_recursive_deny" == true ]]; then
            terminal_matched=true
            decision_ref=deny
            _EXEC_TYPE_DENIAL_MESSAGES=("${candidate_messages[@]}")
            break
        fi

        case "$policy" in
            deny)
                terminal_matched=true
                decision_ref=deny
                _EXEC_TYPE_DENIAL_MESSAGES=("${candidate_messages[@]}")
                ;;
            propose)
                terminal_matched=true
                if (( status == 3 )); then
                    # A denied path in a :propose rule is a hard denial.
                    decision_ref=deny
                else
                    decision_ref=propose
                    args_ref=("${_EXEC_MATCHED_OUTPUT[@]}")
                fi
                _EXEC_TYPE_DENIAL_MESSAGES=("${candidate_messages[@]}")
                ;;
            allow)
                exec_matched=true
                if [[ "$exec_selected" != true ]]; then
                    selected_exec_args=("${_EXEC_MATCHED_OUTPUT[@]}")
                    selected_exec_paths=("${_EXEC_MATCHED_PATHS[@]}")
                    selected_exec_messages=("${candidate_messages[@]}")
                    exec_selected=true
                fi
                case "$status" in
                    0)
                        exec_allow=true
                        candidate_paths=("${_EXEC_MATCHED_PATHS[@]}")
                        if [[ "$paths_baseline_set" != true ]]; then
                            paths_baseline=("${candidate_paths[@]}")
                            paths_baseline_set=true
                        elif ((${#candidate_paths[@]} != ${#paths_baseline[@]})); then
                            paths_disagree=true
                        else
                            for ((path_index=0; path_index<${#paths_baseline[@]}; path_index++)); do
                                if [[ "${candidate_paths[path_index]}" != "${paths_baseline[path_index]}" ]]; then
                                    paths_disagree=true
                                    break
                                fi
                            done
                        fi
                        ;;
                    3) exec_deny=true ;;
                    5) exec_propose=true ;;
                esac
                continue
                ;;
        esac
        break
    done

    if [[ "$terminal_matched" == true ]]; then
        for message in "${_EXEC_TYPE_DENIAL_MESSAGES[@]}"; do printf '%s\n' "$message" >&2; done
        return 0
    fi

    if [[ "$exec_matched" == true ]]; then
        _EXEC_TYPE_DENIAL_MESSAGES=("${selected_exec_messages[@]}")
        args_ref=("${selected_exec_args[@]}")
        if [[ "$exec_deny" == true && "$exec_allow" != true && "$exec_propose" != true ]]; then
            decision_ref=deny
        elif [[ "$exec_allow" == true && "$exec_deny" != true && "$exec_propose" != true && "$paths_disagree" != true ]]; then
            decision_ref=allow
        else
            # Disagreeing allow/deny/propose votes, or differing accepted path
            # lists, require the user to decide. The first matching :exec rule
            # supplies the representative command and its messages.
            decision_ref=propose
        fi
        for message in "${_EXEC_TYPE_DENIAL_MESSAGES[@]}"; do printf '%s\n' "$message" >&2; done
        return 0
    fi

    policy="$(get_setting default_exec_policy)"
    case "$policy" in
        allow|propose|deny) decision_ref="$policy" ;;
        *) decision_ref=propose ;;
    esac
    if [[ "$decision_ref" == allow ]]; then args_ref=("${call_args[@]}"); fi
    return 0
}

# Parse a limited-shell command line and expand pathname patterns in one
# operation. Callers should use this instead of invoking the two stages
# separately. The output array is unchanged on failure.
exec_parse_and_expand_command_line() {
    local output_name="$1" command_line="$2" basepath="$3"
    [[ -n "$output_name" && -d "$basepath" ]] || return 2
    local -a raw_words=() final_words=()
    if ! parse_command_line raw_words "$command_line"; then return 2; fi
    if ! expand_command_line final_words raw_words "$basepath"; then return 2; fi
    local -n output_ref="$output_name"
    output_ref=("${final_words[@]}")
}
