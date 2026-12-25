#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

history_usage() {
    cat <<'EOF'
USAGE

  maia history [OPTIONS] <subcommand> [ARGS...]
  maia history [ARGS...]

Manage and manipulate the command history.

COMMANDS

  show [filters] [<selector> ...]
    Display the selection. With no selection the default is the last turn.

  sticky [filters] [<selector> ...]
    Mark selected entries as always loaded/shown in the UI.

  unsticky [filters] [<selector> ...]
    Mark selected entries as no longer always loaded/shown UI.

  retain [filters] [<selector> ...]
    Preserve selected entries through compaction, prune, delete and hide.

  unretain [filters] [<selector> ...]
    Stop preserving selected entries through compaction, prune, delete and hide.

  pop [options] [<n>]
    Remove & print last n entries (default 1).

    NOTE! Does not have any safety checks. Use with care.

  top [options] [<n>]
    Remove & print first n entries (default 1).

    NOTE! Does not have any safety checks. Use with care.

  delete [filters] [<selector> ...]
    Delete entries selected by the union of selectors. Does not affect retained entries.

    NOTE! Does not have any safety checks. Use with care.

  hide [filters] [<selector> ...]
    Hide selected entries. Does not affect retained entries.

  unhide [filters] [<selector> ...]
    Unhide selected entries.

  replace <index>
    Replace the entry with the given permanent global index. Replacement content is read from stdin.

  run <tool-call-id>
    Run a saved tool call again and replace its matching tool result.

  prune [--reduce|--edit|--cut] [filters] [<selector> ...]
    Prune selected entries. Does not affect retained entries.

    --cut
      Replace entire message with a placeholder during pruning.

    --edit
      Edit messages in an editor during pruning.

    --reduce
      Replace large blocks with a placeholder during pruning.

  restore [filters] [<selector> ...]
    Restore selected entries as they were before pruning. Will also unhide them.

  search [filters] [<selector> ...] [--] <keyword...>
    Find entries containing the keyword text within the union of selected entries.
    With no selector, search all entries. Use -- before keyword text that could
    also be parsed as a selector.

  summarize|compact [filters] [<selector> ...]
    Summarize the selected entries. The selected history is sent as context and,
    after a successful response, selected non-retained entries are hidden. Retained
    entries may be included in the summary but are not hidden.

  TODO: [filters] [<selector> ...] not yet implemented.

  verify
    Verify that the history content is correct. Will print problematic entries.

  repair
    Repair incorrect history entries.

  clear
    Remove all entries from the active history while preserving permanent index counters.

    NOTE! Affects retained entries too.

  wipe
    Remove all entries and reset permanent index counters. Use for internal testing.

    NOTE! Affects retained entries too.


OPTIONS

  -h, --help
    Show this help message and exit.

  --raw, --json
    Print in json format. Applicable to show, search, pop and top.


FILTERS

  Positive role filters combine with OR.

  -a, --assistant     Include assistant messages.
  -u, --user          Include user messages.
  -t, --tool, --tools Include tool messages.
  -r, --reasoning     Include reasoning messages.

  Negative role filters exclude roles.

  --not-user          Exclude user messages.
  --not-assistant     Exclude assistant messages.
  --not-tool(s)       Exclude tool messages.
  --not-reasoning     Exclude reasoning messages.

  If positive and negative role filters are mixed, include the union of positive
  roles, then exclude the negative roles. With no role filter, all roles qualify.

  State filters combine with AND.

    --sticky / --not-sticky
    --hidden / --not-hidden (--visible)
    --retained / --not-retained


SELECTORS

  Selector syntax:
    <selector1> [<selector2> [...]]

  Each selector has the syntax:
    [specifier[:specifier]]:[numeric range]
    [numeric range]
    [specifier[:specifier]]

  Omitted range bounds are allowed. A specifier followed by a colon and no range,
  such as user:, uses that specifier's default range. Multiple selectors are combined
  as a union; filters narrow that union. Numeric selectors match permanent indexes.
  Deleted entries are absent and do not renumber the remaining entries. Relative selectors
  such as last use history order. The canonical range separator is '..'.

  Multiple selectors are joined together in the history order.

  Numeric range syntax:
    [n][..[m]]

    n..m                 positions n through m, inclusive
    n..                  positions n through the last existing entry
    ..m                  from the start through position m

  n and m can have the following values:

    p			 entry with position p, starting from 0
    [s]-q		 entry q positions before s
    s			 list end specifier (default to last)

  Position means the permanent entry index number in the selected sequence. Deleted
  entries are counted.

  An index specifier tell the type of index used:
    global (default)     Use global position (default if not specified)
    <role>		 Use that role's position sequence (user, assistant, tool, reasoning)
    turn                 select turns by their starting user entry's user position

  A turn selector's position identifies its starting user entry by user position.
  It selects that user entry and all following assistant, tool, and reasoning
  entries up to, but not including, the next user entry. If a user entry is
  deleted, remaining entries are grouped using the user entries still present.

  The list end specifier (s above) tell where the last entry is:

    last (default)	 the last not-deleted entry
    end			 the last index
    next		 where the next entry will be added (end + 1)

  It is also possible to specify the type of entries to select:
    sticky               sticky entries
    non-sticky		 non sticky entries
    hidden		 hidden entries
    non-hidden		 not hidden entries
    retained		 retained entries
    non-retained	 not retained entries

  For the show subcommand it is also possible to specify:
    summary    		  Insert count summaries for entries omitted by the other selectors.

  Aliases		 Alias of
    last		 last-0 (the last entry)
    end			 end-0
    next		 next-0
    visible		 non-hidden
    turn		 turn-0 if before .. and last:turn-0 after ..
    prompt               user:last-0
    all			 ..

  Defaults:
    With no selector, show defaults to the last turn and all other subcommands
    default to all entries.


  all sticky entries, use 'sticky' or 'all --sticky'. Multiple selectors are
  combined as a union, duplicates are removed, and results remain in conversation
  order.

  Selection examples:

  last			 -0..-0 (the last non-deleted entry)
  turn			 the last turn
  turn:-2..		 the last three turns (or fewer if some are deleted)
  user:0..15		 User entries with user index 0 to and including 15
  sticky turn:-2..	 all sticky entries plus the last three turns
  --sticky turn:-2..	 only sticky entries in those three turns

EXAMPLES

    maia history prune --assistant --reduce 0..10 12 15..20
      Prune assistant messages in specified global-index ranges by reducing content.

    maia history prune --tool --cut last
      Cut the last entry if it is a tool message.

    maia history prune --user --edit
      Edit last user message in the full history.

    maia history summarize

NOTES

  Entry indexes are permanent. Deleting an entry does not change
  the indexes of the remaining entries, so numeric ranges may contain
  gaps and select only entries that still exist. Index numbers start
  at zero (0).

  Pruning modes differ per role (see documentation).

  Summary records are inserted in history order before, between, or after selected entries:
    {
      "type": "summary",
      "first_index": N,
      "last_index": N,
      "turns": {
        "visible": N,
        "hidden": N,
        "omitted": N
      },
      "entries": {
        "visible": N,
        "hidden": N,
        "omitted": N
      }
    }
  Summary categories are exclusive. Entries excluded by role or state filters
  count as omitted regardless of their hidden flag. Entries excluded only by a
  selector range count as visible or hidden. Turn counts use user entries only.

EOF
    exit 0
}

# Translate a selector into a jq expression returning current array positions.
# Range arithmetic is performed on permanent indexes, not compacted array offsets.
history_endpoint_jq() {
    local endpoint="$1" maximum="$2" next_index="$3" offset=0
    if [[ "$endpoint" == "MAX" ]]; then
        echo "$maximum"
    elif [[ "$endpoint" =~ ^-([0-9]+)$ ]]; then
        echo "(${maximum} - ${BASH_REMATCH[1]})"
    elif [[ "$endpoint" =~ ^(last|end|next)(-([0-9]+))?$ ]]; then
        if [[ -n "${BASH_REMATCH[3]}" ]]; then
            offset="${BASH_REMATCH[3]}"
        fi
        case "${BASH_REMATCH[1]}" in
            last)
                echo "(${maximum} - ${offset})"
                ;;
            end)
                echo "(${next_index} - 1 - ${offset})"
                ;;
            next)
                echo "(${next_index} - ${offset})"
                ;;
        esac
    elif [[ "$endpoint" =~ ^[0-9]+$ ]]; then
        echo "$endpoint"
    else
        return 1
    fi
}

range_defaults() {
    local raw="$1" index_field="index" turn_mode=0
    local -a parts=() state_tests=() range_parts=()
    local part range="" max_expr start_expr end_expr start="" end="" state

    if [[ "$raw" == *: ]]; then
        raw="${raw%:}"
    fi
    IFS=: read -r -a parts <<< "$raw"
    for part in "${parts[@]}"; do
        case "$part" in
            global)
                index_field="index"
                ;;
            user|assistant|tool|reasoning)
                index_field="${part}_index"
                ;;
            turn)
                turn_mode=1
                index_field="user_index"
                ;;
            sticky)
                state_tests+=(".sticky == true")
                ;;
            non-sticky)
                state_tests+=(".sticky != true")
                ;;
            hidden)
                state_tests+=(".hidden == true")
                ;;
            non-hidden)
                state_tests+=(".hidden != true")
                ;;
            retained)
                state_tests+=(".retain == true")
                ;;
            non-retained)
                state_tests+=(".retain != true")
                ;;
            *)
                if [[ -z "$range" ]]; then
                    range="$part"
                else
                    die "Invalid history selector '$raw'."
                fi
                ;;
        esac
    done

    if [[ -z "$range" ]]; then
        if (( turn_mode )); then
            range="last"
        else
            range=".."
        fi
    fi
    if [[ "$range" == ".." ]]; then
        start="0"
        end="MAX"
    elif [[ "$range" == *..* ]]; then
        if [[ "$range" == *..*..* ]]; then
            die "Invalid history range '$range'."
        fi
        start="${range%%..*}"
        end="${range#*..}"
        if [[ -z "$start" ]]; then
            start="0"
        fi
        if [[ -z "$end" ]]; then
            end="MAX"
        fi
    else
        start="$range"
        end="$range"
    fi

    if [[ "$start" != "0" && ! "$start" =~ ^[0-9]+$ && ! "$start" =~ ^(last|end|next)(-[0-9]+)?$ && ! "$start" =~ ^-[0-9]+$ ]]; then
        die "Invalid history range '$range'."
    fi
    if [[ "$end" != "MAX" && ! "$end" =~ ^[0-9]+$ && ! "$end" =~ ^(last|end|next)(-[0-9]+)?$ && ! "$end" =~ ^-[0-9]+$ ]]; then
        die "Invalid history range '$range'."
    fi

    local counter_name="${index_field%_index}"
    if [[ "$index_field" == "index" ]]; then
        counter_name="global"
    fi
    # last uses the greatest existing position; end/next use the permanent counter.
    local base="(. as \$history | ([\$history[] | .${index_field}? | select(type == \"number\")] | max // -1) as \$max | \$envelope.next_index.${counter_name} as \$next"
    start_expr="$(history_endpoint_jq "$start" '$max' '$next')"
    end_expr="$(history_endpoint_jq "$end" '$max' '$next')"

    local state_expr="true"
    for state in "${state_tests[@]}"; do
        state_expr+=" and ($state)"
    done

    if (( turn_mode )); then
        echo "${base} | ([\$history | to_entries[] | select(.value.role == \"user\" and (.value.user_index // -1) >= ${start_expr} and (.value.user_index // -1) <= ${end_expr}) | .key]) as \$starts | [\$starts[] as \$start | ([\$history | to_entries[] | select(.value.role == \"user\" and .key > \$start) | .key] | first // (\$history | length)) as \$finish | range(\$start; \$finish)] | unique | map(. as \$position | select(\$history[\$position] | ${state_expr}) | \$position))"
    else
        echo "${base} | [\$history | to_entries[] | select((.value.${index_field} // -1) >= ${start_expr} and (.value.${index_field} // -1) <= ${end_expr}) | .key] | map(. as \$position | select(\$history[\$position] | ${state_expr}) | \$position))"
    fi
}

# Role and entry-state options are filters applied after selector union.
history_reset_filters() {
    history_include_roles=()
    history_exclude_roles=()
    history_require_flags=()
    history_forbid_flags=()
}

history_add_filter() {
    local option="$1" role="" flag=""
    case "$option" in
        -u|--user)
            role="user"
            ;;
        -a|--assistant)
            role="assistant"
            ;;
        -t|--tool|--tools)
            role="tool"
            ;;
        -r|--reasoning)
            role="reasoning"
            ;;
        --not-user)
            history_exclude_roles+=(user)
            return 0
            ;;
        --not-assistant)
            history_exclude_roles+=(assistant)
            return 0
            ;;
        --not-tool|--not-tools)
            history_exclude_roles+=(tool)
            return 0
            ;;
        --not-reasoning)
            history_exclude_roles+=(reasoning)
            return 0
            ;;
        --sticky)
            flag="sticky"
            ;;
        --not-sticky)
            flag="not-sticky"
            ;;
        --hidden)
            flag="hidden"
            ;;
        --not-hidden|--visible)
            flag="not-hidden"
            ;;
        --retained)
            flag="retained"
            ;;
        --not-retained)
            flag="not-retained"
            ;;
        *)
            return 1
            ;;
    esac
    if [[ -n "$role" ]]; then
        history_include_roles+=("$role")
    elif [[ "$flag" == not-* ]]; then
        history_forbid_flags+=("${flag#not-}")
    else
        history_require_flags+=("$flag")
    fi
    return 0
}

history_filter_expression() {
    local -a clauses=() roles=()
    local role flag role_json i joined

    if (( ${#history_include_roles[@]} > 0 )); then
        for role in "${history_include_roles[@]}"; do
            if [[ " ${roles[*]} " != *" $role "* ]]; then
                roles+=("$role")
            fi
        done
        role_json='['
        for role in "${roles[@]}"; do
            if [[ "$role_json" != '[' ]]; then
                role_json+=','
            fi
            role_json+="\"$role\""
        done
        role_json+=']'
        clauses+=("($role_json | index(\$entry.role)) != null")
    fi

    roles=()
    for role in "${history_exclude_roles[@]}"; do
        if [[ " ${roles[*]} " != *" $role "* ]]; then
            roles+=("$role")
        fi
    done
    if (( ${#roles[@]} > 0 )); then
        role_json='['
        for role in "${roles[@]}"; do
            if [[ "$role_json" != '[' ]]; then
                role_json+=','
            fi
            role_json+="\"$role\""
        done
        role_json+=']'
        clauses+=("($role_json | index(\$entry.role)) == null")
    fi

    for flag in "${history_require_flags[@]}"; do
        case "$flag" in
            sticky)
                clauses+=("\$entry.sticky == true")
                ;;
            hidden)
                clauses+=("\$entry.hidden == true")
                ;;
            retained)
                clauses+=("\$entry.retain == true")
                ;;
        esac
    done
    for flag in "${history_forbid_flags[@]}"; do
        case "$flag" in
            sticky)
                clauses+=("\$entry.sticky != true")
                ;;
            hidden)
                clauses+=("\$entry.hidden != true")
                ;;
            retained)
                clauses+=("\$entry.retain != true")
                ;;
        esac
    done
    if (( ${#clauses[@]} == 0 )); then
        echo true
        return
    fi
    joined="${clauses[0]}"
    for ((i=1; i<${#clauses[@]}; i++)); do
        joined+=" and ${clauses[$i]}"
    done
    echo "$joined"
}

history_is_selector() {
    local value="$1" part range_seen=0
    local -a parts=()

    if [[ "$value" == *: && -n "${value%:}" ]]; then
        value="${value%:}"
    fi
    if [[ "$value" == "all" || "$value" == ".." ||
          "$value" == "sticky" || "$value" == "last" || "$value" == "end" ||
          "$value" == "next" || "$value" == "turn" || "$value" == "prompt" ||
          "$value" == "visible" || "$value" == "summary" ]]; then
        return 0
    fi
    IFS=: read -r -a parts <<< "$value"
    for part in "${parts[@]}"; do
        case "$part" in
            global|user|assistant|tool|reasoning|turn|sticky|non-sticky|hidden|non-hidden|retained|non-retained|visible|all|prompt|summary)
                :
                ;;
            *)
                if (( range_seen )) || [[ ! "$part" =~ ^([0-9]+|last|end|next)(-[0-9]+)?(\.\.([0-9]+|last|end|next|-[0-9]+)?(-[0-9]+)?)?$ && ! "$part" =~ ^-[0-9]+\.\.$ ]]; then
                    return 1
                fi
                range_seen=1
                ;;
        esac
    done
    return 0
}

history_parse_selection_args() {
    history_reset_filters
    history_selectors=()
    local arg
    for arg in "$@"; do
        if history_add_filter "$arg"; then
            continue
        fi
        history_is_selector "$arg" || die "Invalid history selector or filter '$arg'."
        history_selectors+=("$arg")
    done
}

history_selection_expression() {
    local history_file="$1"
    shift
    local -a selectors=("$@")
    if (( ${#selectors[@]} == 0 )); then
        selectors=(..)
    fi
    local selector expression union="" filter
    for selector in "${selectors[@]}"; do
        if [[ "$selector" == "all" ]]; then
            selector=".."
        elif [[ "$selector" == "prompt" ]]; then
            selector="user:last"
        else
            selector="${selector/#prompt:/user:}"
            selector="${selector//:prompt/:user}"
        fi
        if [[ "$selector" == "visible" ]]; then
            selector="non-hidden"
        else
            selector="${selector/#visible:/non-hidden:}"
            selector="${selector//:visible/:non-hidden}"
        fi
        if ! expression="$(range_defaults "$selector")"; then
            return 1
        fi
        if [[ -n "$union" ]]; then
            union+=", "
        fi
        union+="(\$entries | ${expression})[]"
    done
    filter="$(history_filter_expression)"
    echo "(. as \$envelope | .entries as \$entries | [${union}] | unique | sort | map(. as \$position | \$entries[\$position] as \$entry | select(${filter}) | \$position))"
}

add_original_reference() {
    local content="$1"
    local prune_id="$2"
    local marker="<<Original text reference: $prune_id>>"

    if [[ "$content" != *"$marker"* ]]; then
        content="${content}\n${marker}"
    fi
    echo -e "$content"
}

# Apply hide, unhide, and delete actions without leaving a visible tool result
# separated from its assistant tool call. The selected range is evaluated
# against indexed history, then the update is committed under the history lock.
history_update_tool_relationships() {
    local history_file="$1" action="$2"
    shift 2
    local slice
    slice="$(history_selection_expression "$history_file" "$@")"

    acquire_lock "${history_file}.lock" ""
    local history_json indexed_history
    if ! history_json="$(jq '.' "$history_file")"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    indexed_history="$(jq '.entries' <<<"$history_json")"

    local selected_indexes
    if ! selected_indexes="$(jq "$slice" <<<"$history_json")"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    if [[ "$action" == "hide" || "$action" == "delete" ]]; then
        if ! selected_indexes="$(jq --argjson indexes "$selected_indexes" '
            . as $messages
            | [ $indexes[] as $index
                | select($messages[$index].retain != true)
                | $index
              ]
        ' <<<"$indexed_history")"; then
            release_lock "${history_file}.lock"
            return 1
        fi
    fi

    local selected_call_ids
    if ! selected_call_ids="$(jq --argjson indexes "$selected_indexes" '
        . as $messages
        | [ $indexes[] as $index
            | $messages[$index]
            | select(.role == "assistant")
            | .tool_calls[]?.id
            | select(type == "string" and length > 0)
          ]
        | unique
    ' <<<"$indexed_history")"; then
        release_lock "${history_file}.lock"
        return 1
    fi

    if [[ "$action" == "unhide" ]]; then
        local missing_call_results
        if ! missing_call_results="$(jq --argjson indexes "$selected_indexes" '
            . as $messages
            | [ $indexes[] as $index
                | $messages[$index] as $assistant
                | select($assistant.role == "assistant"
                         and ($assistant.tool_calls? | type) == "array")
                | $assistant.tool_calls[] as $call
                | select(
                    [ $messages[($index + 1):][]
                      | select(.role == "tool" and .tool_call_id == $call.id)
                    ] | length == 0
                  )
              ]
            | length > 0
        ' <<<"$indexed_history")"; then
            release_lock "${history_file}.lock"
            return 1
        fi
        if [[ "$missing_call_results" == "true" ]]; then
            warn "Cannot unhide this assistant response: one or more tool results are missing or deleted."
            release_lock "${history_file}.lock"
            return 1
        fi
    fi

    local blocked
    if ! blocked="$(jq --arg action "$action" \
        --argjson indexes "$selected_indexes" \
        --argjson call_ids "$selected_call_ids" '
        . as $messages
        | [ $indexes[] as $index
            | $messages[$index] as $item
            | select($item.role == "tool")
            | $item.tool_call_id as $call_id
            | [ $messages[]
                | select(.role == "assistant"
                         and any(.tool_calls[]?; .id == $call_id))
              ] as $parents
            | if $action == "unhide" then
                select(($parents | length) == 0
                       or (([$parents[] | select(.hidden != true)] | length) == 0
                           and (($call_ids | index($call_id)) == null)))
              else
                select(($parents | length) > 0
                       and (($call_ids | index($call_id)) == null))
              end
          ]
        | length > 0
    ' <<<"$indexed_history")"; then
        release_lock "${history_file}.lock"
        return 1
    fi

    if [[ "$blocked" == "true" ]]; then
        case "$action" in
            hide)
                warn "Cannot hide a tool result while its assistant tool call remains in history. Hide the assistant entry instead."
                ;;
            delete)
                warn "Cannot delete a tool result while its assistant tool call remains in history. Delete the assistant entry instead."
                ;;
            unhide)
                warn "Cannot unhide a tool result unless its matching assistant tool call is visible or included in the same unhide range."
                ;;
        esac
        release_lock "${history_file}.lock"
        return 1
    fi

    local status=0
    json_modify "$history_file" \
        --arg action "$action" \
        --argjson indexes "$selected_indexes" \
        --argjson call_ids "$selected_call_ids" '
        .entries |= (to_entries
        | map(
            .key as $index
            | .value as $item
            | (($indexes | index($index)) != null) as $selected
            | if $action == "hide" then
                if $selected
                   or ($item.role == "tool"
                       and $item.retain != true
                       and ($call_ids | index($item.tool_call_id)) != null)
                then
                    $item + {hidden: true}
                else
                    $item
                end
              elif $action == "unhide" then
                if $selected
                   or ($item.role == "tool"
                       and ($call_ids | index($item.tool_call_id)) != null)
                then
                    $item | del(.hidden)
                else
                    $item
                end
              elif $selected then
                empty
              elif $item.role == "tool"
                   and $item.retain != true
                   and ($call_ids | index($item.tool_call_id)) != null
              then
                    $item + {hidden: true}
              else
                    $item
              end
        )
    )
    ' || status=$?
    release_lock "${history_file}.lock"
    return "$status"
}

history_restore_range() {
    local history_file="$1"
    shift
    local slice
    slice="$(history_selection_expression "$history_file" "$@")"
    acquire_lock "${history_file}.lock" ""
    local history_json indexed_history
    if ! history_json="$(jq '.' "$history_file")"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    indexed_history="$(jq '.entries' <<<"$history_json")"

    local selected_indexes
    if ! selected_indexes="$(jq "$slice" <<<"$history_json")"; then
        release_lock "${history_file}.lock"
        return 1
    fi

    local restore_filter='
        . as $history
        | ([ $indexes[] as $index
             | $history[$index]
             | select(has("backup") and (.backup.tool_calls? | type) == "array")
             | .backup.tool_calls[]?.id
             | select(type == "string" and length > 0)
           ] | unique) as $restored_tool_call_ids
        | to_entries
        | map(
            .key as $index
            | .value as $item
            | if (($indexes | index($index)) != null) and ($item | has("backup")) then
                ($item
                 | if .backup | has("content") then .content = .backup.content else . end
                 | if .backup | has("tool_calls") then .tool_calls = .backup.tool_calls else . end
                 | if .backup | has("data") then .data = .backup.data else . end
                 | if .call_pruned == true then
                     del(.summarized)
                   else
                     del(.hidden, .summarized, .call_pruned)
                   end)
              else
                $item
              end
          )
        | map(
            if .role == "tool"
               and (.tool_call_id as $id | ($restored_tool_call_ids | index($id)) != null)
            then del(.hidden, .call_pruned)
            else .
            end
          )
    '

    local prospective
    if ! prospective="$(jq --argjson indexes "$selected_indexes" "$restore_filter" <<<"$indexed_history")"; then
        release_lock "${history_file}.lock"
        return 1
    fi

    local before_issues after_issues
    if ! before_issues="$(jq -f "$MAIA_CORE_LIB_DIR/history-verify.jq" <<<"$indexed_history" | jq -S -s 'sort_by(.problem, .timestamp, .id, .tool_call_id)')" ||
       ! after_issues="$(jq -f "$MAIA_CORE_LIB_DIR/history-verify.jq" <<<"$prospective" | jq -S -s 'sort_by(.problem, .timestamp, .id, .tool_call_id)')"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    if [[ "$before_issues" != "$after_issues" ]]; then
        warn "Cannot restore these entries: the restore would leave an assistant tool call without a later result, or a tool result without a visible call. Restore the complete tool exchange first."
        release_lock "${history_file}.lock"
        return 1
    fi

    local status=0
    json_modify "$history_file" --argjson indexes "$selected_indexes" \
        ".entries |= (${restore_filter})" || status=$?
    release_lock "${history_file}.lock"
    return "$status"
}

history_run_tool() {
    local history_file="$1" call_id="$2"
    if [[ -z "$call_id" || "$call_id" == *$'\n'* || "$call_id" == *$'\r'* ]]; then
        warn "A valid tool-call ID is required."
        return 1
    fi

    local call_record result_count
    acquire_lock "${history_file}.lock" ""
    if ! call_record="$(jq -c --arg id "$call_id" '
        .entries as $messages
        | [ $messages[]
            | select(.role == "assistant" and .hidden != true and .call_pruned != true)
            | .tool_calls[]?
            | select(.id == $id and .call_pruned != true)
            | {name: .function.name, arguments: .function.arguments}
          ]
        | if length == 1 then .[0] else empty end
    ' "$history_file")"; then
        release_lock "${history_file}.lock"
        warn "Unable to read history."
        return 1
    fi
    if [[ -z "$call_record" ]]; then
        release_lock "${history_file}.lock"
        warn "No unique, unpruned assistant tool call found for '$call_id'."
        return 1
    fi
    result_count="$(jq --arg id "$call_id" '[.entries[] | select(.role == "tool" and .tool_call_id == $id)] | length' "$history_file")" || {
        release_lock "${history_file}.lock"
        warn "Unable to read tool result from history."
        return 1
    }
    if [[ "$result_count" != "1" ]]; then
        release_lock "${history_file}.lock"
        warn "Expected exactly one matching tool result for '$call_id'."
        return 1
    fi

    local func_name func_args
    func_name="$(jq -r '.name // empty' <<<"$call_record")"
    func_args=''
    IFS= read -r -d '' func_args < <(jq -j '.arguments // empty' <<<"$call_record") || true
    if [[ -z "$func_name" || -z "$func_args" || "$func_args" == "<<Pruned>>" ]] ||
       ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$func_args"; then
        release_lock "${history_file}.lock"
        warn "The saved tool name or arguments are missing or pruned; refusing to run it."
        return 1
    fi
    release_lock "${history_file}.lock"

    local output_file="$(mktemp)"
    local run_command="${MAIA_BIN:-$0}"
    if ! "$run_command" tool run --raw "$func_name" "$func_args" >"$output_file"; then
        rm -f "$output_file"
        warn "Unable to rerun tool '$func_name'."
        return 1
    fi
    local max_tool_output=$(get_setting max_tool_output)
    limit_tool_output "$output_file" "$call_id" "$max_tool_output"

    # Reacquire the history lock only for the commit. Verify the saved call and
    # result still exist unchanged before replacing the result by stable call ID.
    acquire_lock "${history_file}.lock" ""
    local still_matches
    if ! still_matches="$(jq --arg id "$call_id" --arg name "$func_name" --arg arguments "$func_args" '
        .entries as $messages
        | {
            calls: [ $messages[]
                | select(.role == "assistant" and .hidden != true and .call_pruned != true)
                | .tool_calls[]?
                | select(.id == $id and .function.name == $name
                         and .function.arguments == $arguments)
              ],
            results: [ $messages[] | select(.role == "tool" and .tool_call_id == $id) ]
          }
        | (.calls | length) == 1 and (.results | length) == 1
    ' "$history_file")"; then
        release_lock "${history_file}.lock"
        rm -f "$output_file"
        warn "Unable to verify the saved tool call after execution."
        return 1
    fi
    if [[ "$still_matches" != "true" ]]; then
        release_lock "${history_file}.lock"
        rm -f "$output_file"
        warn "History changed while the tool was running; its result was not replaced."
        return 1
    fi

    local update_status=0
    json_modify "$history_file" --arg id "$call_id" --rawfile output "$output_file" '
        .entries |= map(
            if .role == "tool" and .tool_call_id == $id then
                (if has("backup") then . else
                    .backup = ({ }
                        + (if has("content") then {content: .content} else {} end)
                        + (if has("tool_calls") then {tool_calls: .tool_calls} else {} end)
                        + (if has("data") then {data: .data} else {} end))
                 end)
                | .content = $output
            else . end
        )
    ' || update_status=$?
    release_lock "${history_file}.lock"
    if (( update_status != 0 )); then
        rm -f "$output_file"
        warn "Unable to update the matching tool result in history."
        return "$update_status"
    fi
    cat "$output_file"
    rm -f "$output_file"
}

history_prune() {
    local role
    local -a selection_args=() selectors=()
    local -a history_selectors=() history_include_roles=() history_exclude_roles=()
    local -a history_require_flags=() history_forbid_flags=()

    # Default mode from config; mode options may appear among filters/selectors.
    local mode=$(get_setting "prune_mode")
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --reduce|--edit|--cut)
                mode="${1#--}"
                shift
                ;;
            --)
                shift
                selection_args+=("$@")
                break
                ;;
            *)
                selection_args+=("$1")
                shift
                ;;
        esac
    done
    history_parse_selection_args "${selection_args[@]}"
    selectors=("${history_selectors[@]}")
    if (( ${#selectors[@]} == 0 )); then
        selectors=(..)
    fi
    local history_file="$(resolve_history_meta)"
    local selection_expression
    selection_expression="$(history_selection_expression "$history_file" "${selectors[@]}")"

    acquire_lock "${history_file}.lock"
    if [[ "$mode" == "cut" ]]; then
        local cut_filter cut_status=0
        cut_filter="include \"history-prune-cut\"; (${selection_expression}) as \$positions | history_prune_cut(\$positions)"
        json_modify "$history_file" -L "$MAIA_CORE_LIB_DIR" "$cut_filter" || cut_status=$?
        release_lock "${history_file}.lock"
        if (( cut_status != 0 )); then
            return "$cut_status"
        fi
        info "Pruning done for selected entries '${selectors[*]}' with mode '$mode'."
        return 0
    fi
    local history_json=$(jq '.' "$history_file")
    local selected_positions selected_indexes
    selected_positions="$(jq "$selection_expression" <<<"$history_json")" || {
        release_lock "${history_file}.lock"
        return 1
    }
    selected_indexes="$(jq --argjson positions "$selected_positions" '[.entries as $entries | $positions[] | $entries[.] | select(.retain != true) | .index]' <<<"$history_json")" || {
        release_lock "${history_file}.lock"
        return 1
    }

    local tmpfile=$(mktemp)
    jq '.entries' <<<"$history_json" > "$tmpfile"
    local jq_select='. as $history | [$history[] as $entry | select(($indexes | index($entry.index)) != null) | $entry]'
    for role in user assistant tool reasoning; do
        local entries=$(jq --arg role "$role" --argjson indexes "$selected_indexes" "$jq_select | map(select(.role == \$role))" "$tmpfile")
        local count=$(jq 'length' <<<"$entries" | read_file)
        if [[ $count == 0 ]]; then
            continue
        fi
	# Make a backup of all potentially updated entries
	json_modify "$tmpfile" --arg role "$role" --argjson indexes "$selected_indexes" '
	  map(
	      .index as $index |
	      if .role == $role and ($indexes | index($index)) != null and (has("backup") | not) then
	        .backup = (
		  {}
		  + (if has("content") then {content: .content} else {} end)
		  + (if has("tool_calls") then {tool_calls: .tool_calls} else {} end)
		  + (if has("data") then {data: .data} else {} end)
		)
	      else
	        .
	      end
	    )
	    '

	local i=0
        for (( i=0; i < count; i++ )); do
            local ts=$(jq -r ".[$i].timestamp" <<<"$entries" | read_file)
            local id=$(jq -r ".[$i].id" <<<"$entries" | read_file)
            local prune_id="${ts}-${id}"

            # Backup original if not already backed up
            # Get actual role_index of the entry
            local role_index=$(jq -r ".[$i].${role}_index" <<<"$entries" | read_file)
	    local global_index=$(jq -r ".[$i].index" <<<"$entries" | read_file)

	    local orig_content=$(jq -r "map(select(.index == $global_index)) | .[0].content" "$tmpfile" | read_file)
	    if [[ "$orig_content" == "null" ]] ; then
		orig_content=""
	    fi
            local orig_tool_calls=$(jq -r "map(select(.index == $global_index)) | .[0].tool_calls" "$tmpfile" | read_file)
	    if [[ "$orig_tool_calls" == "null" ]] ; then
		orig_tool_calls=""
	    fi
	    local new_content="$orig_content"
	    local new_tool_calls="$orig_tool_calls"

            if [[ "$mode" == "cut" ]]; then
                # Cut mode replaces content and/or tool_calls accordingly
		local trimmed_content=$(printf '%s' "$orig_content" | \
		    sed '/^\s*$/d;/^<<Original text reference: .*>>$/d;/^<<Pruned tool_calls>>$/d;')
                if [[ -n "$trimmed_content" ]]; then
                    # Replace content with prune placeholder including prune_id
		    new_content="<<Pruned>>\n"
                fi
                if [[ -n "$orig_tool_calls" ]]; then
                    # Remove tool_calls completely
                    # If no content, add prune placeholder to content to indicate pruning
		    new_content="$new_content<<Pruned tool_calls>>"
		fi
		# For explanation see reduce case below
		if (( ${#orig_content} + 64 + ${#orig_tool_calls} < ${#new_content} + ${#new_tool_calls} )); then
		    # Restore because the pruning information is larger than the original
		    new_content="$orig_content"
		    new_tool_calls="$orig_tool_calls"
		elif [[ -n "$orig_tool_calls" ]]; then
		    # Delete the tool_calls first before we update the message, but make sure to mark the
		    # tool responses so the API still accept requests.
		    json_modify "$tmpfile" '
		      . as $messages |
		      (($messages | map(select(.index == '"$global_index"')) | .[0].tool_calls) // [] | map(.id)) as $pruned_ids |
		      map(
		        if .index == '"$global_index"' then
			   del(.tool_calls)
			elif .role == "tool" and .retain != true and
			     (.tool_call_id as $id | ($pruned_ids | index($id)) != null) then
			  . + {hidden: true, call_pruned: true}
			else
			  .
			end
		      )
		    '
                fi
            elif [[ "$mode" == "edit" ]]; then
                # Edit mode: open editor for content and tool_calls separately if present
                local edit_tmp=$(mktemp)
		local editor="${MAIA_EDITOR:-${EDITOR:-vi}}"
                if [[ -n "$orig_content" ]]; then
                    local edit_tmp=$(mktemp)
                    printf '%s' "$orig_content" > "$edit_tmp"
		    # TODO, allow either MAIA_EDITOR or EDITOR
                    "$editor" "$edit_tmp"
                    local new_content=$(read_file "$edit_tmp")
                fi
                if [[ -n "$orig_tool_calls" ]]; then
                    printf '%s' "$orig_tool_calls" > "$edit_tmp"
		    # TODO, allow either MAIA_EDITOR or EDITOR
                    "$editor" "$edit_tmp"
                    local new_tool_calls=$(read_file "$edit_tmp")
                fi
                rm -f "$edit_tmp"
            elif [[ "$mode" == "reduce" ]]; then
                # Reduce content directly with prune.pl.
                # For assistant tool_calls, remove arguments while keeping function names and IDs.
                if [[ "$role" == "assistant" && -n "$orig_content" ]] ; then
                    new_content=$(printf '%s' "$orig_content" | "$MAIA_CORE_LIB_DIR/prune.pl" "$i")
                fi
                if [[ "$role" == "assistant" && -n "$orig_tool_calls" ]] ; then
		    # If the string is less than 16 chacters there is no point to prune because the
		    # prune information is larger.
		    # <<Original text reference: 20260818T100213-db222f2e>> + <<Pruned>>
                    local new_tool_calls="$(jq '
		      map(
		        if ((.function.arguments // "") | length) > 64
			then
			  .function.arguments = "<<Pruned>>"
			else
			  .
			end
		      )
		      ' <<<"$orig_tool_calls")"
                fi
                if [[ "$role" == "tool" ]] ; then
		    new_content="<<Pruned>>"
		fi
		# Reduce for user does nothing
		# NOTE. We should not do this generally unless we get rid of the del call above
		# 55 is the length of <<Original text reference: 20260818T100213-47388249>> (#54) + two \n
		# We select a few more because it can be worth to keep history in slightly more casese when the
		# pruning gain is really small.
		if (( ${#orig_content} + 64 + ${#orig_tool_calls} < ${#new_content} + ${#new_tool_calls} )); then
		    # Restore because the pruning information is larger than the original
		    new_content="$orig_content"
		    new_tool_calls="$orig_tool_calls"
		fi
            else
                die "Unknown prune mode: '$mode'. Valid modes are reduce, edit, cut."
            fi
	    if [[ "$orig_content" != "$new_content" || "$orig_tool_calls" != "$new_tool_calls" ]] ; then
		new_content=$(add_original_reference "$new_content" "$prune_id")
	    fi
	    # Now it is time to update
	    if [[ "$orig_content" != "$new_content" ]] ; then
		json_modify "$tmpfile" --arg content "$new_content" \
		   "map(if .index == $global_index then .content = \$content else . end)"
	    fi
	    if [[ "$orig_tool_calls" != "$new_tool_calls" ]] ; then
		json_modify "$tmpfile" --arg tool_calls "$new_tool_calls" \
		   "map(if .index == $global_index then .tool_calls = \$tool_calls else . end)"
	    fi
        done

    done

    # Write final updated history
    json_modify "$history_file" --slurpfile updated "$tmpfile" '.entries = $updated[0]'
    rm -f "$tmpfile"
    release_lock "${history_file}.lock"
    info "Pruning done for selected entries '${selectors[*]}' with mode '$mode'."
}


history_update_flag_range() {
    local history_file="$1" action="$2"
    shift 2
    local flag enabled slice
    case "$action" in
        sticky|unsticky)
            flag="sticky"
            ;;
        retain|unretain)
            flag="retain"
            ;;
        *)
            warn "Unknown history flag action '$action'."
            return 1
            ;;
    esac
    if [[ "$action" == "sticky" || "$action" == "retain" ]]; then
        enabled="on"
    else
        enabled="off"
    fi
    slice="$(history_selection_expression "$history_file" "$@")"

    acquire_lock "${history_file}.lock" ""
    local history_json indexed_history
    if ! history_json="$(jq '.' "$history_file")"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    indexed_history="$(jq '.entries' <<<"$history_json")"
    local selected_indexes
    if ! selected_indexes="$(jq "$slice" <<<"$history_json")"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    if [[ "$selected_indexes" == "[]" ]]; then
        info "No history entries selected."
        release_lock "${history_file}.lock"
        return 0
    fi

    # A tool exchange is one logical history item for sticky/retain purposes:
    # selecting either its assistant call or a result updates the whole exchange.
    local call_ids related_indexes
    if ! call_ids="$(jq --argjson indexes "$selected_indexes" '
        . as $messages
        | [ $indexes[] as $index
            | $messages[$index] as $item
            | if $item.role == "assistant" then
                $item.tool_calls[]?.id
              elif $item.role == "tool" then
                $item.tool_call_id
              else empty end
            | select(type == "string" and length > 0)
          ] | unique
    ' <<<"$indexed_history")"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    if ! related_indexes="$(jq --argjson indexes "$selected_indexes" --argjson call_ids "$call_ids" '
        . as $messages
        | ($indexes + [ $messages | to_entries[]
            | select((.value.role == "tool" and (.value.tool_call_id as $id | ($call_ids | index($id)) != null))
                or (.value.role == "assistant" and any(.value.tool_calls[]?; .id as $id | ($call_ids | index($id)) != null)))
            | .key
          ]) | unique
    ' <<<"$indexed_history")"; then
        release_lock "${history_file}.lock"
        return 1
    fi
    if [[ "$flag" == "retain" && "$enabled" == "on" ]]; then
        local has_hidden
        if ! has_hidden="$(jq --argjson indexes "$related_indexes" '
            any(to_entries[]; . as $entry | (($indexes | index($entry.key)) != null) and $entry.value.hidden == true)
        ' <<<"$indexed_history")"; then
            release_lock "${history_file}.lock"
            return 1
        fi
        if [[ "$has_hidden" == "true" ]]; then
            warn "A hidden entry cannot be retained. Unhide the entry and its related tool exchange first."
            release_lock "${history_file}.lock"
            return 1
        fi
    fi

    local status=0
    json_modify "$history_file" --arg flag "$flag" --argjson indexes "$related_indexes" --arg enabled "$enabled" '
        .entries |= (to_entries
        | map(
            .key as $index
            | .value as $item
            | if ($indexes | index($index | tonumber)) != null then
                if $enabled == "on" then $item + {($flag): true}
                else $item | del(.[$flag])
                end
              else $item end
          )
    )
    ' || status=$?
    release_lock "${history_file}.lock"
    return "$status"
}

handle_history_command() {
    local -a history_selectors=() history_include_roles=() history_exclude_roles=()
    local -a history_require_flags=() history_forbid_flags=()

    # 1) Help wins
    if [[ "$1" =~ ^-h|--help$ ]]; then
        history_usage
    fi
    if [[ "$2" =~ ^-h|--help$ ]]; then
        history_usage
    fi

    # Load merged config
    local scope="session"
    load_settings "$scope"

    local history_dir=$(resolve_session_base)
    local history_name=$(resolve_session_name)  # Resolve the active history name using `used`
    local history_file="$(resolve_history_meta)"
    ensure_session_exists
    ensure_history_exists "$history_file"
    local cmd="${1:-}"
    case "$cmd" in
	# No arguments passed → Default to "show" behavior
	"")
	    handle_history_command show turn # Show the last turn
	    ;;

	show)
	    shift
	    local raw_output=0 arg
	    local -a selectors=()
	    history_reset_filters
            for arg in "$@"; do
                if [[ -z "$arg" ]]; then
                    continue
                fi
		case "$arg" in
		    --raw|--json)
                        raw_output=1
                        ;;
		    -u|--user|-a|--assistant|-t|--tool|--tools|-r|--reasoning|--not-user|--not-assistant|--not-tool|--not-tools|--not-reasoning|--sticky|--not-sticky|--hidden|--not-hidden|--visible|--retained|--not-retained)
			history_add_filter "$arg"
			;;
		    *)
                        selectors+=("$arg")
                        ;;
		esac
	    done
            if (( ${#selectors[@]} == 0 )); then
		selectors=(turn)
            fi
	    if (( raw_output )); then
		history_show_entries "$history_file" "${selectors[@]}"
	    else
		history_show_entries "$history_file" "${selectors[@]}" | jq -r -f "$MAIA_CORE_LIB_DIR/history-print-summary.jq"
	    fi
	    ;;

	pop)
	    shift
	    local raw_output=0
	    local n=1
	    for arg in "$@"; do
		case "$arg" in
		    --raw|--json)
                        raw_output=1
                        ;;
		    *)
			if [[ "$arg" =~ ^[0-9]+$ ]]; then
			    n="$arg"
			else
			    die "Invalid argument for pop: '$arg'"
			fi
			;;
		esac
	    done
	    local total=$(jq '.entries | length' "$history_file" | read_file)
	    # If total is zero, nothing to pop; just print info and return
	    if (( total == 0 )); then
		notice "Nothing to pop from history '$history_name' (history is empty)."
		return
	    fi
	    if (( n > total )); then
		n=$total
		notice "Asked to pop more entries than what is in history. Popping $n entries."
	    fi
	    # If n is zero, nothing to pop
	    if (( n == 0 )); then
		return
	    fi
	    # pop is count-based: select the final n existing entries in history order,
	    # independently of gaps in their permanent indexes.
	    if (( raw_output )); then
		jq --argjson n "$n" '
                    .entries as $entries
                    | [$entries | to_entries[]
                       | select(.key >= (($entries | length) - $n))
                       | .value]
                ' "$history_file"
	    else
		jq --argjson n "$n" '
                    .entries as $entries
                    | [$entries | to_entries[]
                       | select(.key >= (($entries | length) - $n))
                       | .value]
                ' "$history_file" | jq -r -f "$MAIA_CORE_LIB_DIR/history-print-summary.jq"
	    fi
	    # Remove last n entries
	    local tmp=$(mktemp)
	    exclusive_json_modify "$history_file" --argjson n "$n" '
                .entries as $entries
                | .entries = [$entries | to_entries[]
                    | select(.key < (($entries | length) - $n))
                    | .value]
            '
            local entry_word="entries"
            if (( n == 1 )); then
                entry_word="entry"
            fi
            info "Popped the last $n $entry_word from history '$history_name'."
	    ;;

	top)
	    shift
	    local raw_output=0
	    local n=1
	    for arg in "$@"; do
		case "$arg" in
		    --raw|--json)
                        raw_output=1
                        ;;
		    *)
			if [[ "$arg" =~ ^[0-9]+$ ]]; then
			    n="$arg"
			else
			    die "Invalid argument for top: '$arg'"
			fi
			;;
		esac
	    done
	    local total=$(jq '.entries | length' "$history_file" | read_file)
	    # If total is zero, nothing to top; just print info and return
	    if (( total == 0 )); then
		notice "Nothing to top from history '$history_name' (history is empty)."
		return
	    fi
	    if (( n > total )); then
		notice "Asked to top more entries than what is in history. Topping $n entries."
		n=$total
	    fi
	    # If n is zero, nothing to top
	    if (( n == 0 )); then
		return
	    fi
            # top is positional: print the first n entries in current history order.
	    if (( raw_output )); then
		jq --argjson n "$n" '.entries[0:$n]' "$history_file"
	    else
		jq --argjson n "$n" '.entries[0:$n]' "$history_file" | jq -r -f "$MAIA_CORE_LIB_DIR/history-print-summary.jq"
	    fi
	    # Remove first n entries
	    local tmp=$(mktemp)
	    exclusive_json_modify "$history_file" ".entries |= .[ $n :]"
            local entry_word="entries"
            if (( n == 1 )); then
                entry_word="entry"
            fi
            info "Popped the first $n $entry_word from history '$history_name'."
	    ;;

	replace)
	    shift
	    [[ $# -eq 1 && "$1" =~ ^[0-9]+$ ]] || die "Usage: maia history replace <index>"
	    local replace_index="$1"
	    local replacement
	    replacement="$(cat)"
	    exclusive_json_modify "$history_file" --arg replacement "$replacement" --argjson index "$replace_index" '
	      .entries |= map(
	        if .index == $index then
	          (if has("backup") then . else
	            .backup = ({ }
	              + (if has("content") then {content: .content} else {} end)
	              + (if has("tool_calls") then {tool_calls: .tool_calls} else {} end)
	              + (if has("data") then {data: .data} else {} end))
	           end)
	          | .content = $replacement
	        else . end
	      )
	    '
	    info "History entry $replace_index replaced."
	    ;;

	sticky|unsticky|retain|unretain)
	    local flag_action="$cmd"
	    shift
	    history_parse_selection_args "$@"
	    if ! history_update_flag_range "$history_file" "$flag_action" "${history_selectors[@]}"; then
                return 1
            fi
	    info "History entries updated for '$flag_action'."
	    ;;

	run)
	    shift
	    [[ $# -eq 1 ]] || die "Usage: maia history run <tool-call-id>"
	    history_run_tool "$history_file" "$1"
	    ;;

	restore)
	    shift
            history_parse_selection_args "$@"
            if ! history_restore_range "$history_file" "${history_selectors[@]}"; then
                return 1
            fi
	    info "Entries restored in history '$history_name'."
	    ;;

	hide)
	    shift
            history_parse_selection_args "$@"
            if ! history_update_tool_relationships "$history_file" hide "${history_selectors[@]}"; then
                return 1
            fi
            info "Entries hidden in history '$history_name'."
	    ;;

	unhide)
	    shift
            history_parse_selection_args "$@"
            if ! history_update_tool_relationships "$history_file" unhide "${history_selectors[@]}"; then
                return 1
            fi
            info "Entries unhidden in history '$history_name'."
	    ;;

	delete)
	    shift
            history_parse_selection_args "$@"
	    if ! history_update_tool_relationships "$history_file" delete "${history_selectors[@]}"; then
                return 1
            fi
	    info "Entries deleted from history '$history_name'."
	    ;;

	summarize|compact)
	    shift
	    local -a selectors=() compact_selectors=()
	    if [[ $# -eq 0 ]]; then
	        selectors=(non-hidden retained)
	    else
	        history_parse_selection_args "$@"
	        selectors=("${history_selectors[@]}")
	    fi
	    local selection_expression selected_positions selected_count compact_indexes index
	    selection_expression="$(history_selection_expression "$history_file" "${selectors[@]}")"
	    selected_positions="$(jq "$selection_expression" "$history_file")" || return 1
	    selected_count="$(jq 'length' <<<"$selected_positions")"
	    if (( selected_count == 0 )); then
		info "No history entries selected for summarization."
		return 0
	    fi

	    local context_file
	    context_file="$(mktemp)"
	    if ! jq --argjson positions "$selected_positions" '
		.entries as $entries
		| {entries: [$positions[] as $position | $entries[$position]]}
	    ' "$history_file" > "$context_file"; then
		rm -f "$context_file"
		return 1
	    fi
	    compact_indexes="$(jq '[.entries[] | select(.retain != true) | .index]' "$context_file")" || {
		rm -f "$context_file"
		return 1
	    }
	    while IFS= read -r index; do
		if [[ -n "$index" ]]; then
		    compact_selectors+=("global:$index")
		fi
	    done < <(jq -r '.[]' <<<"$compact_indexes")

	    . "$MAIA_CORE_LIB_DIR/send.sh"
	    local request summary status
	    request="$(prompt_for_scope "session" "summarize")"
	    summary="$(handle_send_command --history-context-file "$context_file" --hide-user-message --no-files --no-tools --no-skills "$request")"
	    status=$?
	    rm -f "$context_file"
	    if [[ $status -eq 0 ]]; then
		printf '%s\n' "$summary"
		if (( ${#compact_selectors[@]} > 0 )); then
		    history_reset_filters
		    if ! history_update_tool_relationships "$history_file" hide "${compact_selectors[@]}"; then
			warn "Summary was sent, but selected history entries could not be hidden."
			return 1
		    fi
		fi
	    else
		warn "Unable to make a summary. History not compacted."
		return "$status"
	    fi
	    ;;

	prune)
	    shift
	    history_prune "$@"
	    ;;

	verify)
	    jq '.entries' "$history_file" | jq -f "$MAIA_CORE_LIB_DIR/history-verify.jq"
	    ;;

	repair)
	    exclusive_json_modify "$history_file" -f "$MAIA_CORE_LIB_DIR/history-repair.jq"
	    ;;

	search)
	    shift
	    local raw_output=0 arg keyword="" keyword_mode=0
	    local -a selectors=() keywords=()
	    history_reset_filters
	    for arg in "$@"; do
		if (( keyword_mode )); then
		    keywords+=("$arg")
		    continue
		fi
		if [[ "$arg" == "--" ]]; then
		    keyword_mode=1
		    continue
		fi
		case "$arg" in
		    --raw|--json)
                        raw_output=1
                        ;;
		    -u|--user|-a|--assistant|-t|--tool|--tools|-r|--reasoning|--not-user|--not-assistant|--not-tool|--not-tools|--not-reasoning|--sticky|--not-sticky|--hidden|--not-hidden|--visible|--retained|--not-retained)
			history_add_filter "$arg"
			;;
		    *)
			if history_is_selector "$arg"; then
                    selectors+=("$arg")
                else
                    keywords+=("$arg")
                fi
			;;
		esac
	    done
            if (( ${#keywords[@]} == 0 )); then
                die "Usage: maia history search [filters] [selectors] <keyword>"
            fi
	    keyword="${keywords[*]}"
	    if (( raw_output )); then
		get_history_entries "${selectors[@]}" | jq --arg kw "$keyword" '[.[] | select(tostring | test($kw; "i"))]' || return $?
	    else
		get_history_entries "${selectors[@]}" |
		    jq --arg kw "$keyword" '[.[] | select(tostring | test($kw; "i"))]' |
		    jq -r -f "$MAIA_CORE_LIB_DIR/history-print-summary.jq"
	    fi
	    ;;

	clear)
	    shift
	    exclusive_json_modify "$history_file" '.entries = []'  # Preserve permanent index counters
	    info "History '$history_name' cleared."
	    ;;

	wipe)
	    shift
	    [[ $# -eq 0 ]] || die "Usage: maia history wipe"
	    exclusive_json_modify "$history_file" '
	      .entries = []
	      | .next_index = {global: 0, user: 0, assistant: 0, tool: 0, reasoning: 0}
	    '
	    info "History '$history_name' wiped and permanent indexes reset."
	    ;;

	*)
	    handle_history_command show "$@"
	    ;;
    esac
}

history_show_entries() {
    local history_file="$1"
    shift
    local selector part coverage_selector coverage_expression
    local summary_found=0 selection_expression filter_expression
    local coverage_union=""
    local -a display_selectors=() parts=() coverage_parts=()

    for selector in "$@"; do
        IFS=: read -r -a parts <<< "$selector"
        local has_summary=0
        coverage_parts=()
        for part in "${parts[@]}"; do
            if [[ "$part" == "summary" ]]; then
                has_summary=1
            else
                coverage_parts+=("$part")
            fi
        done
        if (( has_summary )); then
            summary_found=1
            coverage_selector=""
            for part in "${coverage_parts[@]}"; do
                if [[ -n "$coverage_selector" ]]; then
                    coverage_selector+=":"
                fi
                coverage_selector+="$part"
            done
            if [[ -z "$coverage_selector" ]]; then
                coverage_selector=".."
            fi
            coverage_expression="$(range_defaults "$coverage_selector")" || return 1
            if [[ -n "$coverage_union" ]]; then
                coverage_union+=", "
            fi
            coverage_union+="(\$entries | ${coverage_expression})[]"
        else
            display_selectors+=("$selector")
        fi
    done

    if (( summary_found == 0 )); then
        if (( ${#display_selectors[@]} == 0 )); then
            display_selectors=(turn)
        fi
        get_history_entries "${display_selectors[@]}"
        return $?
    fi

    if (( ${#display_selectors[@]} == 0 )); then
        selection_expression='[]'
    else
        selection_expression="$(history_selection_expression "$history_file" "${display_selectors[@]}")" || return 1
    fi
    filter_expression="$(history_filter_expression)"
    local filter_eligible_expression
    if [[ "$filter_expression" == "true" ]]; then
        filter_eligible_expression='$covered'
    else
        filter_eligible_expression="[\$covered[] as \$position | \$entries[\$position] as \$entry | select(${filter_expression}) | \$position]"
    fi

    jq -L "$MAIA_CORE_LIB_DIR" "
        include \"history-show-summary\";
        . as \$envelope
        | .entries as \$entries
        | (${selection_expression}) as \$selected
        | ([${coverage_union}] | unique | sort) as \$covered
        | (${filter_eligible_expression}) as \$filter_eligible
        | history_show_summary(\$entries; \$selected; \$covered; \$filter_eligible)
    " "$history_file"
}

get_history_entries() {
    local history_file="$(resolve_history_meta)"
    local selection
    if ! selection="$(history_selection_expression "$history_file" "$@")"; then
        return 1
    fi
    jq ".entries as \$entries | (${selection}) as \$positions | [\$positions[] as \$position | \$entries[\$position]]" "$history_file"
}

