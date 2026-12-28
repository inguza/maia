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
# Reads and listings are denied only by applicable :deny rules. Mutations are
# denied by :deny or :readonly, proposed by :propose, and otherwise require a
# matching grant. An unmatched mutation is proposed.
# Usage: approval_file_decision <read|list|create|change|append|...> <path> [...]
approval_file_decision() {
    if (($# < 2)); then
        printf 'deny\n'
        return 0
    fi

    local operation="$1"
    shift
    local pattern rule_action path active_entry
    local rules_file="$(file_for_scope session file-approval.txt)"
    local decision=allow
    local matched_grant matched_propose
    for path in "$@"; do
        local path_decision=""
        matched_grant=false
        matched_propose=false
        if [[ "$operation" == list ]]; then
            if approval_file_list_path_is_denied "$path"; then
                path_decision=deny
            fi
        elif [[ "$operation" == read ]]; then
            if approval_file_read_path_is_denied "$path"; then
                path_decision=deny
            fi
        elif [[ -n "$rules_file" && -f "$rules_file" ]]; then
	    local rule
            while IFS= read -r rule || [[ -n "$rule" ]]; do
                approval_rule_parse_line "$rule" active_entry || continue
                approval_rule_split_suffix "$active_entry" pattern rule_action || continue
                [[ "$path" == $pattern ]] || continue

                case "$rule_action" in
                    deny)
                        path_decision=deny
                        break
                        ;;
                    readonly)
                        case "$operation" in
                            read|list)
				:
				;;
                            *)
				path_decision=deny
				break
				;;
                        esac
                        ;;
                    propose)
                        case "$operation" in
                            read|list)
				:
				;;
                            *)
				matched_propose=true
				;;
                        esac
                        ;;
                    *)
                        case "$operation" in
                            read|list)
				:
				;;
                            *)
                                if approval_effect_allows file "$rule_action" "$operation"; then
                                    matched_grant=true
                                fi
                                ;;
                        esac
                        ;;
                esac
            done < "$rules_file"
        fi
        if [[ -z "$path_decision" ]]; then
            case "$operation" in
                read|list)
		    path_decision=allow
		    ;;
                *)
                    if [[ "$matched_propose" == true ]]; then
                        path_decision=propose
                    elif [[ "$matched_grant" == true ]]; then
                        path_decision=allow
                    else
                        path_decision=propose
                    fi
                    ;;
            esac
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

# Listing an existing directory reads its contents, but merely listing an
# existing file reveals its presence/metadata rather than its content. If a
# requested path is absent, check it and each ancestor: a denied directory
# must not be bypassed by asking for a missing path below it.
approval_file_list_path_is_denied() {
    local path="$1" current workspace_root filesystem_path
    workspace_root="$(resolve_workspace_root)"
    [[ -n "$workspace_root" ]] || return 1
    filesystem_path="$path"
    if [[ "$path" != /* ]]; then
        filesystem_path="$workspace_root/$path"
    fi
    if [[ -d "$filesystem_path" ]]; then
        approval_file_path_is_denied "$path"
        return $?
    fi
    if [[ -e "$filesystem_path" || -L "$filesystem_path" ]]; then
        return 1
    fi
    current="${path%/}"
    [[ -n "$current" ]] || current=.
    while :; do
        if approval_file_path_is_denied "$current"; then
            return 0
        fi
        [[ "$current" != . && "$current" != / ]] || break
        case "$current" in
            */*) current="${current%/*}"; [[ -n "$current" ]] || current=/ ;;
            *) current=. ;;
        esac
    done
    return 1
}

# Reading file content requires being able to reach the file through its
# parent directories, as well as being allowed to read the file itself. A deny
# on the file controls its content; a deny on an ancestor directory controls
# access to entries beneath that directory. This makes read at least as
# restrictive as list without repeating the list check in the matcher.
approval_file_read_path_is_denied() {
    local path="$1" current
    if approval_file_path_is_denied "$path"; then
        return 0
    fi
    current="${path%/*}"
    [[ "$current" != "$path" ]] || current=.
    [[ -n "$current" ]] || current=/
    while :; do
        if approval_file_path_is_denied "$current"; then
            return 0
        fi
        [[ "$current" != . && "$current" != / ]] || break
        case "$current" in
            */*) current="${current%/*}"; [[ -n "$current" ]] || current=/ ;;
            *) current=. ;;
        esac
    done
    return 1
}

# Collect the root and its descendants through the requested depth. Depth zero
# contains only the root; an unlimited depth walks the full existing tree.
# Symlinked directories are included as entries but not followed, avoiding
# cycles and traversal outside the checked workspace.
approval_file_paths_within_depth() {
    local output_name="$1" root="$2" depth="$3" current level child
    local had_nullglob=false had_dotglob=false
    local -a queue_paths=() queue_levels=()
    local -n output_paths="$output_name"
    output_paths=()
    [[ "$root" == ./* ]] && root="${root#./}"
    queue_paths=("$root")
    queue_levels=(0)
    shopt -q nullglob && had_nullglob=true
    shopt -q dotglob && had_dotglob=true
    shopt -s nullglob dotglob
    while ((${#queue_paths[@]} > 0)); do
        current="${queue_paths[0]}"
        level="${queue_levels[0]}"
        queue_paths=("${queue_paths[@]:1}")
        queue_levels=("${queue_levels[@]:1}")
        output_paths+=("$current")
        if [[ -d "$current" && ! -L "$current" ]] && { [[ "$depth" == unlimited ]] || (( level < depth )); }; then
            for child in "$current"/*; do
                queue_paths+=("$child")
                queue_levels+=($((level + 1)))
            done
        fi
    done
    [[ "$had_nullglob" == true ]] || shopt -u nullglob
    [[ "$had_dotglob" == true ]] || shopt -u dotglob
}


# Collect active rules with the requested file-policy action.
approval_file_action_patterns() {
    local output_name="$1" action="$2" rules_file rule active_entry pattern rule_action
    local -n output="$output_name"
    output=()
    rules_file="$(file_for_scope session file-approval.txt)"
    [[ -n "$rules_file" && -f "$rules_file" ]] || return 0
    while IFS= read -r rule || [[ -n "$rule" ]]; do
        approval_rule_parse_line "$rule" active_entry || continue
        approval_rule_split_suffix "$active_entry" pattern rule_action || continue
        [[ "$rule_action" == "$action" ]] || continue
        output+=("${pattern#./}")
    done < "$rules_file"
}

# Return success if an operation has a grant pattern that covers every
# possible descendant path beneath a recursive root. This is deliberately
# limited to a trailing wildcard; narrower grants cannot prove that an
# arbitrary recursive writer's future targets are all permitted.
approval_file_recursive_grant_covers() {
    local operation="$1" root="${2#./}" depth="$3" action pattern prefix suffix
    local -a actions=() patterns=()
    [[ "$depth" == 0 ]] && return 0
    case "$operation" in
        write) actions=(write) ;;
        append) actions=(append write) ;;
        *) return 1 ;;
    esac
    if [[ "$root" == . ]]; then
        prefix=""
    else
        prefix="${root%/}/"
    fi
    for action in "${actions[@]}"; do
        approval_file_action_patterns patterns "$action"
        for pattern in "${patterns[@]}"; do
            [[ "$pattern" == "$prefix"* ]] || continue
            suffix="${pattern#"$prefix"}"
            if [[ "$suffix" == '*' || "$suffix" == '**' ]]; then
                return 0
            fi
        done
    done
    return 1
}

# Return success when a matching rule action applies to the traversal root or
# could apply to a descendant within depth. Unlike directory inheritance, an
# action on an ancestor path does not apply to a child path.
approval_file_path_may_reach_action() {
    local action="$1" root="${2#./}" depth="$3" pattern root_component pattern_component
    local i root_count pattern_count
    local -a patterns=() root_components=() pattern_components=()
    approval_file_action_patterns patterns "$action"
    ((${#patterns[@]} > 0)) || return 1
    [[ -n "$root" ]] || root=.
    root="${root%/}"
    [[ -n "$root" ]] || root=.
    if [[ "$root" != . ]]; then
        IFS='/' read -r -a root_components <<< "$root"
    fi
    root_count=${#root_components[@]}

    for pattern in "${patterns[@]}"; do
        pattern="${pattern#./}"
        while [[ "$pattern" == */ ]]; do pattern="${pattern%/}"; done
        [[ -n "$pattern" && "$pattern" != /* ]] || continue
        pattern_components=()
        IFS='/' read -r -a pattern_components <<< "$pattern"
        pattern_count=${#pattern_components[@]}
        ((${pattern_count} > 0)) || continue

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

        if (( pattern_count == root_count )); then
            return 0
        fi
        if (( pattern_count > root_count )) && { [[ "$depth" == unlimited ]] || (( pattern_count - root_count <= depth )); }; then
            return 0
        fi
    done
    return 1
}

# Return success when traversing from a root could reach a path matched by an
# explicit deny rule. Compare path components against deny globs; do not
# enumerate filesystem descendants.
approval_file_path_may_reach_denied() {
    local root="${1#./}" depth="${2:-unlimited}" output_name="${3:-}" pattern root_component pattern_component
    local i root_count pattern_count
    if [[ -n "$output_name" ]]; then printf -v "$output_name" '%s' ''; fi
    local -a denied_patterns=() root_components=() pattern_components=()
    approval_file_denied_patterns denied_patterns
    ((${#denied_patterns[@]} > 0)) || return 1
    [[ -n "$root" ]] || root=.

    if approval_file_path_is_denied "$root"; then
        if [[ -n "$output_name" ]]; then
            for pattern in "${denied_patterns[@]}"; do
                pattern="${pattern#./}"
                if [[ "$root" == $pattern ]]; then
                    printf -v "$output_name" '%s' "$pattern:deny"
                    break
                fi
            done
        fi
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
            if [[ -n "$output_name" ]]; then printf -v "$output_name" '%s' "$pattern:deny"; fi
            return 0
        fi

        # Remaining pattern components are the minimum number of levels below
        # this root at which a denied path could occur. Count them all, including
        # literal components after a wildcard (for example dir-denied*/*).
        if [[ "$depth" == unlimited ]] || (( pattern_count - root_count <= depth )); then
            if [[ -n "$output_name" ]]; then printf -v "$output_name" '%s' "$pattern:deny"; fi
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

# Print the rule responsible for a denied operation, if any. Listing a missing
# path checks the nearest existing path and its ancestors, matching list policy.
approval_file_denial_rule() {
    local operation="$1" path="${2#./}" current filesystem_path workspace_root rules_file rule active_entry pattern action candidate
    local -a candidates=()
    if [[ "$operation" == list ]]; then
        workspace_root="$(resolve_workspace_root)"
        [[ -n "$workspace_root" ]] || return 1
        filesystem_path="$path"
        [[ "$path" == /* ]] || filesystem_path="$workspace_root/$path"
        if [[ -d "$filesystem_path" ]]; then
            candidates=("$path")
        elif [[ -e "$filesystem_path" || -L "$filesystem_path" ]]; then
            return 1
        else
            current="${path%/}"
            [[ -n "$current" ]] || current=.
            while :; do
                candidates+=("$current")
                [[ "$current" != . && "$current" != / ]] || break
                case "$current" in
                    */*) current="${current%/*}"; [[ -n "$current" ]] || current=/ ;;
                    *) current=. ;;
                esac
            done
        fi
    else
        candidates=("$path")
    fi
    rules_file="$(file_for_scope session file-approval.txt)"
    [[ -n "$rules_file" && -f "$rules_file" ]] || return 1
    for candidate in "${candidates[@]}"; do
        while IFS= read -r rule || [[ -n "$rule" ]]; do
            approval_rule_parse_line "$rule" active_entry || continue
            approval_rule_split_suffix "$active_entry" pattern action || continue
            [[ "$candidate" == $pattern ]] || continue
            case "$action" in
                deny) printf '%s\n' "$pattern:deny"; return 0 ;;
                readonly)
                    case "$operation" in
                        read|list) ;;
                        *) printf '%s\n' "$pattern:readonly"; return 0 ;;
                    esac
                    ;;
            esac
        done < "$rules_file"
    done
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
