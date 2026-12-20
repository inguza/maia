# File approval policy matching.
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

. "$MAIA_CORE_LIB_DIR/approval-common.sh"

# Print allow, propose, or deny for an already path-checked file operation.
# A matching readonly restriction wins over proposals and grants; proposals
# win over grants. Unmatched mutations use default_file_policy. Callers must
# expand and check paths with approval_file_expand_and_check_paths first.
# Usage: approval_file_decision <operation> <path> [<path> ...]
approval_file_decision() {
    if (($# < 2)); then
        printf 'deny\n'
        return 0
    fi

    local operation="$1"
    shift
    local rules_file rule pattern rule_action path path_decision decision active_entry
    local default_policy
    rules_file="$(file_for_scope session file-approval.txt)"
    default_policy="$(get_setting default_file_policy)"
    case "$default_policy" in
        allow|propose|deny) ;;
        *) default_policy=propose ;;
    esac

    decision=allow
    local matched_grant matched_propose
    for path in "$@"; do
        path_decision=""
        matched_grant=false
        matched_propose=false
        if [[ -n "$rules_file" && -f "$rules_file" ]]; then
            while IFS= read -r rule || [[ -n "$rule" ]]; do
                approval_rule_parse_line "$rule" active_entry || continue
                approval_rule_split_suffix "$active_entry" pattern rule_action || continue
                [[ "$path" == $pattern ]] || continue

                case "$rule_action" in
                    deny)
                        :
                        ;;
                    readonly)
                        if [[ "$operation" != read ]]; then
                            path_decision=deny
                            break
                        fi
                        ;;
                    propose)
                        [[ "$operation" == read ]] || matched_propose=true
                        ;;
                    *)
                        if [[ "$operation" != read ]] && approval_effect_allows file "$rule_action" "$operation"; then
                            matched_grant=true
                        fi
                        ;;
                esac
            done < "$rules_file"
        fi
        if [[ -z "$path_decision" ]]; then
            if [[ "$operation" == read ]]; then
                path_decision=allow
            elif [[ "$matched_propose" == true ]]; then
                path_decision=propose
            elif [[ "$matched_grant" == true ]]; then
                path_decision=allow
            else
                path_decision="$default_policy"
            fi
        fi
        if [[ "$path_decision" == deny ]]; then
            decision=deny
            break
        elif [[ "$path_decision" == propose && "$decision" != deny ]]; then
            decision=propose
        fi
    done
    printf '%s\n' "$decision"
}

# Return success when traversing from a root could reach a path matched by an
# explicit deny rule. Compare path components against deny globs; do not
# enumerate filesystem descendants.
approval_file_path_may_reach_denied() {
    local root="${1#./}" depth="${2:-unlimited}" pattern root_component pattern_component
    local i root_count pattern_count
    local -a denied_patterns=() root_components=() pattern_components=()
    approval_file_denied_patterns denied_patterns
    ((${#denied_patterns[@]} > 0)) || return 1
    [[ -n "$root" ]] || root=.

    if approval_file_path_is_denied "$root"; then
        return 0
    fi

    root="${root%/}"
    [[ -n "$root" ]] || root=.
    if [[ "$root" != . ]]; then
        IFS='/' read -r -a root_components <<< "$root"
    fi
    root_count=${#root_components[@]}

    for pattern in "${denied_patterns[@]}"; do
        pattern="${pattern#./}"
        while [[ "$pattern" == */ ]]; do
            pattern="${pattern%/}"
        done
        [[ -n "$pattern" ]] || continue
        [[ "$pattern" != /* ]] || continue
        pattern_components=()
        IFS='/' read -r -a pattern_components <<< "$pattern"
        pattern_count=${#pattern_components[@]}
        ((${pattern_count} > 0)) || continue

        # Components shared with the root must match. Bash glob matching here
        # is component-local, so wildcards cannot consume a slash.
        local matches_root=true
        for ((i=0; i<root_count && i<pattern_count; i++)); do
            root_component="${root_components[i]}"
            pattern_component="${pattern_components[i]}"
            if [[ "$root_component" != $pattern_component ]]; then
                matches_root=false
                break
            fi
        done
        [[ "$matches_root" == true ]] || continue

        # A matching deny pattern at or above the traversal root denies access
        # to the root itself, regardless of the descendant depth being checked.
        if (( pattern_count <= root_count )); then
            return 0
        fi

        # Remaining pattern components are the minimum number of levels below
        # this root at which a denied path could occur. Count them all, including
        # literal components after a wildcard (for example dir-denied*/*).
        if [[ "$depth" == unlimited ]] || (( pattern_count - root_count <= depth )); then
            return 0
        fi
    done
    return 1
}

# Collect active deny globs for traversal tools that can prune denied trees.
approval_file_denied_patterns() {
    local output_name="$1" rules_file rule active_entry pattern action
    local -n output="$output_name"
    output=()
    rules_file="$(file_for_scope session file-approval.txt)"
    [[ -n "$rules_file" && -f "$rules_file" ]] || return 0
    while IFS= read -r rule || [[ -n "$rule" ]]; do
        approval_rule_parse_line "$rule" active_entry || continue
        approval_rule_split_suffix "$active_entry" pattern action || continue
        [[ "$action" == deny ]] || continue
        output+=("${pattern#./}")
    done < "$rules_file"
}

# Return success only when a path matches an explicit file :deny rule.
# Used by read tools and context injection; defaults/proposals do not deny reads.
approval_file_path_is_denied() {
    local path="${1#./}" rules_file rule pattern action active_entry
    rules_file="$(file_for_scope session file-approval.txt)"
    [[ -n "$rules_file" && -f "$rules_file" ]] || return 1
    while IFS= read -r rule || [[ -n "$rule" ]]; do
        approval_rule_parse_line "$rule" active_entry || continue
        approval_rule_split_suffix "$active_entry" pattern action || continue
        [[ "$action" == deny ]] || continue
        if [[ "$path" == $pattern ]]; then
            return 0
        fi
    done < "$rules_file"
    return 1
}

# Expand pathspecs, validate workspace containment, and apply file-deny policy.
# Recursive mode rejects roots that could reach a denied path; ordinary mode
# checks only each expanded path. Filter mode omits denied paths, while strict
# mode rejects the whole list. The output array is appended only on success.
# Return codes: 0 accepted, 1 too few remain after filtering, 2 outside the
# workspace, 3 unable to resolve, 4 strict mode encountered a denied path.
# Usage: approval_file_expand_and_check_paths <output-array> <workspace-root>
#        <filter|strict|none> [--recursive] [--minimum <count>] [--no-expand]
#        [--maximum <count>] [--default-root <path>] [--] [<pathspec> ...]
approval_file_expand_and_check_paths() {
    local output_name="$1" workspace_root="$2" mode="$3" recursive=nonrecursive depth=unlimited minimum=1 maximum="" default_root=""
    local spec match resolved relative_path path_candidate denied=false match_denied match_recursive default_root_only=false check_mode expanded_count=0 expand=true filtered_count=0 filtered_count_name=""
    shift 3
    while (($# > 0)); do
        case "$1" in
            --recursive)
                recursive=recursive
                depth=unlimited
                shift
                ;;
            --depth)
                recursive=recursive
                depth="$2"
                shift 2
                ;;
            --minimum)
                minimum="$2"
                shift 2
                ;;
            --maximum)
                maximum="$2"
                shift 2
                ;;
            --filtered-count)
                filtered_count_name="$2"
                shift 2
                ;;
            --default-root)
                default_root="$2"
                shift 2
                ;;
            --no-expand)
                expand=false
                shift
                ;;
            --)
                shift
                break
                ;;
            *)
                break
                ;;
        esac
    done
    local -n output_paths="$output_name"
    local -a input_specs=("$@") matches=() accepted=()
    if ((${#input_specs[@]} == 0)) && [[ -n "$default_root" ]]; then
        input_specs=("$default_root")
        default_root_only=true
    fi

    minimum=$((10#$minimum))
    if ! workspace_root="$(realpath -m -- "$workspace_root" 2>/dev/null)"; then
        return 3
    fi

    for spec in "${input_specs[@]}"; do
        if [[ "$spec" == \~ || "$spec" == \~/* ]]; then
            printf '[ERROR] Path must be relative to the workspace: %s\n' "$spec" >&2
            return 2
        fi
        matches=()
        if [[ "$expand" == true ]]; then
            case "$spec" in
                *'*'*|*'?'*|*'['*|*@\(*)
                    if ! mapfile_from_command matches bash -O extglob -O globstar -c 'cd -- "$1" && compgen -G "$2"' _ "$workspace_root" "$spec"; then
                        matches=()
                    fi
                    ;;
                *) matches=("$spec") ;;
            esac
        else
            matches=("$spec")
        fi
        if ((${#matches[@]} == 0)); then
            # Keep unmatched patterns for the wrapped command to diagnose.
            matches=("$spec")
        fi
        expanded_count=$((expanded_count + ${#matches[@]}))
        if [[ -n "$maximum" ]] && (( expanded_count > maximum )); then
            printf '[ERROR] Too many paths matched; at most %s are permitted.\n' "$maximum" >&2
            return 5
        fi

        for match in "${matches[@]}"; do
            match_denied=false
            match_recursive=false
            check_mode="$mode"
            if [[ "$default_root_only" == true ]]; then
                check_mode=strict
            fi
            path_candidate="$match"
            if [[ "$match" != /* ]]; then
                path_candidate="$workspace_root/$match"
            fi
            if ! resolved="$(realpath -m -- "$path_candidate" 2>/dev/null)"; then
                printf '[ERROR] Unable to resolve path: %s\n' "$match" >&2
                return 3
            fi
            if [[ "$workspace_root" == / ]]; then
                if [[ "$resolved" != /* ]]; then
                    printf '[ERROR] Path resolves outside the workspace: %s\n' "$match" >&2
                    return 2
                fi
                relative_path="${resolved#/}"
                [[ -n "$relative_path" ]] || relative_path=.
            elif [[ "$resolved" == "$workspace_root" ]]; then
                relative_path=.
            elif [[ "$resolved" == "$workspace_root"/* ]]; then
                relative_path="${resolved#"$workspace_root"/}"
            else
                printf '[ERROR] Path resolves outside the workspace: %s\n' "$match" >&2
                return 2
            fi

            if [[ "$check_mode" == strict || "$check_mode" == filter ]]; then
                if [[ "$recursive" == recursive && -d "$resolved" ]]; then
                    match_recursive=true
                    if approval_file_path_may_reach_denied "$relative_path" "$depth"; then
                        denied=true
                        match_denied=true
                    fi
                elif approval_file_path_is_denied "$relative_path"; then
                    denied=true
                    match_denied=true
                fi
            fi
            if [[ "$match_denied" != true && "$default_root_only" != true ]]; then
                accepted+=("$match")
            fi
            if [[ "$match_denied" == true ]]; then
                filtered_count=$((filtered_count + 1))
                if [[ "$match_recursive" == true ]]; then
                    case "$check_mode" in
                        filter)
                            printf '[WARNING] Recursive access to %s is denied.\n' "$match" >&2
                            ;;
                        strict)
                            printf '[ERROR] Recursive access to %s is denied.\n' "$match" >&2
                            return 4
                            ;;
                    esac
                else
                    case "$check_mode" in
                        filter)
                            printf '[WARNING] Access to %s is denied.\n' "$match" >&2
                            ;;
                        strict)
                            printf '[ERROR] Access to %s is denied.\n' "$match" >&2
                            return 4
                            ;;
                    esac
                fi
            fi
        done
    done

    if [[ "$denied" == true ]] && ((${#accepted[@]} < minimum)); then
        printf '[ERROR] Not enough permitted paths remain after applying file access policy.\n' >&2
        return 1
    fi
    output_paths+=("${accepted[@]}")
    if [[ -n "$filtered_count_name" ]]; then
        local -n filtered_count_output="$filtered_count_name"
        filtered_count_output="$filtered_count"
    fi
    return 0
}
