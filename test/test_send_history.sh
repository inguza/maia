#!/usr/bin/env bash
#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

set -euo pipefail

source "$(dirname "$0")/common.sh"

export OPENAI_API_KEY=dummy

test_start

common_setup_output_dir
setup_maia_home
setup_mock_curl
echo "$XMAIA_HOME"

# Create a fixtures directory inside OUTPUT_DIR for input JSON files
FIXTURE_DIR="$OUTPUT_DIR/fixtures"
mkdir -p "$FIXTURE_DIR"

# The assumption is that the LLM responds with \n always not \r\n

# Prepare static fixture files for assistant responses
printf '%s\n' 'Assistant response 1' > "$FIXTURE_DIR/response_1.txt"
printf '%s\n' 'Assistant response 2' > "$FIXTURE_DIR/response_2.txt"

# For response 3, include fenced file snippet as part of assistant response
printf '%s\n%s\n%s\n%s\n%s\n%s\n' \
       "First some description line." \
       "Here is some sample text with a fenced file:" \
       "\`\`\`" \
       "file.txt" \
       "This is the file content" \
       "\`\`\`" \
       > "$FIXTURE_DIR/response_3.txt"

printf '%s\n' 'Assistant response 4' > "$FIXTURE_DIR/response_4.txt"

# Encode responses to JSON once, to be used as MOCK_CURL_RESPONSE_FILE
encode_response_to_json "$FIXTURE_DIR/response_1.txt" "$FIXTURE_DIR/response_1.json"
encode_response_to_json "$FIXTURE_DIR/response_2.txt" "$FIXTURE_DIR/response_2.json"
encode_response_to_json "$FIXTURE_DIR/response_3.txt" "$FIXTURE_DIR/response_3.json"
encode_response_to_json "$FIXTURE_DIR/response_4.txt" "$FIXTURE_DIR/response_4.json"

run_send_cmd() {
    local test_id="$1"
    shift
    run_and_check "send_history_${test_id}" $MAIA send "$@"
}

run_history_cmd() {
    local test_id="$1"
    shift
    run_and_check "history_${test_id}" $MAIA history "$@"
}

run_jq_cmd() {
    local test_id="$1"
    shift
    run_and_check "jq_${test_id}" jq "$@"
}

history_file=.maia/sessions/default/history.json

# Test popping before anything
run_history_cmd "pop_2_before_anything" pop 2
run_history_cmd "top_2_before_anything" top 2

# Add 4 different entries to the history
# Each send adds a user and assistant entry, so 4 sends mean 8 entries total.

$MAIA config api_type "OPENAI_CHAT_COMPLETIONS"

# Entry 1: Some sample text (user message)
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_1.json"
run_send_cmd 1 "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

# Entry 2: Some other sample text (user message)
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_2.json"
run_send_cmd 2 "Some other sample text"
unset MOCK_CURL_RESPONSE_FILE

# Entry 3: User message is simple text; assistant response includes fenced file snippet
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_3.json"
run_send_cmd 3 "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

# Check the stored reply before any history command can normalize its line endings.
jq -e --rawfile expected "$FIXTURE_DIR/response_3.txt" \
    '.entries[-1].content == ($expected | rtrimstr("\n"))' "$history_file" >/dev/null

# Entry 4: Some further sample text (user message)
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_4.json"
run_send_cmd 4 "Some further sample text"
unset MOCK_CURL_RESPONSE_FILE

# Now run history command tests

# Show help (should exit non-zero and show usage on stderr)
set +e
run_history_cmd "help" -h
set -e

# Show all history (8 entries: user+assistant for each send)
run_history_cmd "show_all_invalid" show -
run_history_cmd "show_all-dd" show ..
run_history_cmd "show_all_2" show all
run_history_cmd "show_all_3" show ''
run_history_cmd "show_all_invalid2" -
run_history_cmd "show_all_4" ..
run_history_cmd "show_all_5" all

# GUI load test
run_history_cmd "turn_sticky_summary" turn sticky summary
run_history_cmd "turn_sticky_summary_json" --raw turn sticky summary

# Show range 0-1 (first two entries, likely user msg 1 and assistant msg 1)
run_history_cmd "show_range_0_1" show 0..1
run_history_cmd "show_range_0_1_short" 0..1

# Show range 6-7 (last two entries, user msg 4 and assistant msg 4)
run_history_cmd "show_range_6_7" show 6..7

# Show range 1- (from index 1 to end)
run_history_cmd "show_range_1_to_end" show 1..

# Show range -2 (first 3 entries: 0,1,2)
run_history_cmd "show_range_minus_2" show ..2

# Show last (last turn, index 6 and 7)
run_history_cmd "show_last" show last
run_history_cmd "show_last_2" show
run_history_cmd "show_last_3"

# Show last-2 (last 3 entries: 5,6,7)
run_history_cmd "show_last_minus_2" show last-2..
run_history_cmd "show_last_minus_2_s" last-2..

# Show user messages only - ranges as well
run_history_cmd "show_user_last_user" show --user
run_history_cmd "show_user_last_user_2" --user

run_history_cmd "show_user_filter_0_3" show --user 0..3
run_history_cmd "show_user_range_0_3" show user:0..3
run_history_cmd "show_user_last" show --user last
run_history_cmd "show_user_last_r" show user:last
run_history_cmd "show_user_last_2" show --user last-2
run_history_cmd "show_user_last_2_r" show user:last-2

run_history_cmd "show_turn" show turn
run_history_cmd "show_turn_f_user" show --user turn
run_history_cmd "show_turn_f_assistant" show --assistant turn
run_history_cmd "show_turn_f_both" show --user --assistant turn
run_history_cmd "hide_turn" hide turn
run_history_cmd "show_hidden_turn" show turn
run_history_cmd "unhide_turn" unhide turn
run_history_cmd "show_unhidden_turn" show turn

run_history_cmd "show_prompt" show prompt
run_history_cmd "hide_prompt" hide prompt
run_history_cmd "show_hidden_prompt" show prompt
run_history_cmd "unhide_prompt" unhide prompt
run_history_cmd "show_unhidden_prompt" show prompt

# Show assistant messages only - ranges as well
run_history_cmd "show_assistant_all" show --assistant
run_history_cmd "show_assistant_filter_2_5" show --assistant 2..5
run_history_cmd "show_assistant_range_1_2" show assistant:1..2
run_history_cmd "show_assistant_last" show --assistant last
run_history_cmd "show_assistant_last_r" show assistant:last
run_history_cmd "show_assistant_last_2" show --assistant last-2
run_history_cmd "show_assistant_last_2_r" show assistant:last-2

# Show with both --user and --assistant (should show in this turn)
run_history_cmd "show_both" show --user --assistant

# Pop last entry: pop removes last entry (which is assistant msg 4)
run_history_cmd "pop_1" pop

# Show full history after pop (7 entries left)
run_history_cmd "pop_1_show_all" show all

# Pop last 2 entries (removes last two entries, e.g. 6 and 5)
run_history_cmd "pop_2" pop 2

# Show last history after pop 2 (5 entries left)
run_history_cmd "pop_2_show" show

# Show last history after pop 2 (5 entries left)
run_history_cmd "pop_2_show_last-1" show last-1
run_history_cmd "pop_2_show_last" show last
run_history_cmd "pop_2_show_next" show next
run_history_cmd "pop_2_show_end" show end
run_history_cmd "pop_2_show_next-4" show next-4
run_history_cmd "pop_2_show_end-4" show end-4

# Show full history after pop 2 (5 entries left)
run_history_cmd "pop_2_show_all" show all

# Add back entries 5 adn 6 + add 2 more to enable further tests (send again)
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_3.json"
run_send_cmd "back_3" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_4.json"
run_send_cmd "back_4" "Some further sample text"
unset MOCK_CURL_RESPONSE_FILE

# Show full history before pop 2 (11 entries)
run_history_cmd "pre_top_show_all" show all

# Top first entry (removes and prints entry 0 - user msg 1)
run_history_cmd "top_1" top

# Show full history after top 1 (should have 7 entries)
run_history_cmd "top_1_show_all" show all

# Top first 2 entries (removes entries 1 and 2)
run_history_cmd "top_2" top 2

# Show full history after top 2 (should have 5 entries)
run_history_cmd "top_2_show_all" show all
# These should show nothing
run_history_cmd "top_2_show-0" show 0
run_history_cmd "top_2_show-1-2" show 1..2
run_history_cmd "top_2_show-0-2" show 0..2
# This should show one entry
run_history_cmd "top_2_show-1-3" show 1..3

run_history_cmd "wipe_to_delete" wipe
run_jq_cmd "wipe_to_delete_check" -c ".next_index" "$history_file"

# Add back entries to enable delete tests (send again)
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_1.json"
run_send_cmd "back_2_1" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_2.json"
run_send_cmd "back_2_2" "Some other sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_3.json"
run_send_cmd "back_2_3" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_4.json"
run_send_cmd "back_2_4" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

run_history_cmd "delete_pre" show all

# Delete a range (0-1)
run_history_cmd "delete_range_0_1" delete 0..1

# Show full history after delete 0-1
run_history_cmd "delete_range_0_1_show" show all

# Delete range 2-3 (delete one entry since one is already topped off)
run_history_cmd "delete_range_5_6" delete 5..6

# Show last entry after delete 2-3
run_history_cmd "delete_range_5_6_show" show all

# Delete range 6-7 (delete one entry since one is already topped off)
run_history_cmd "delete_range_6_7" delete 6..7

# Show last entry after delete 2-3
run_history_cmd "delete_range_6_7_show" show all

run_history_cmd "wipe_to_prune" wipe

# Add entries again to test prune
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_1.json"
run_send_cmd "back_3_1" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_2.json"
run_send_cmd "back_3_2" "Some other sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_3.json"
run_send_cmd "back_3_3" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_4.json"
run_send_cmd "back_3_4" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

# Prune the assistant entry at global index 5; the user entry at 4 is excluded by default role filtering.
run_history_cmd "prune_range_with_fenced" prune 4..5

# Show both global indexes afterward to verify the selected assistant entry was pruned.
run_history_cmd "prune_range_with_fenced_show" show 4..5

# Prune the assistant entry at global index 7, which has no fenced content.
run_history_cmd "prune_range_no_fenced" prune 7

# Show the entry afterward to verify it remains unchanged when pruning saves no space.
run_history_cmd "prune_range_no_fenced_show" show 7

# Search keyword in history (keyword "sample")
run_history_cmd "search_keyword_sample" search sample

run_history_cmd "wipe_to_show" wipe

# Add entries again to test prune
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_1.json"
run_send_cmd "back_4_1" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_2.json"
run_send_cmd "back_4_2" "Some other sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_3.json"
run_send_cmd "back_4_3" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_4.json"
run_send_cmd "back_4_4" "Some sample text"
unset MOCK_CURL_RESPONSE_FILE

# Test 1: Show with --raw outputs full JSON array and includes correct entries
run_history_cmd "show_raw" show --raw
run_history_cmd "show_raw_user" show --user --raw
run_history_cmd "show_raw_assistant" show --assistant --raw
run_history_cmd "show_raw_both" show --user --assistant --raw

# Test 2: Search with --raw outputs full JSON array and respects role filters
run_history_cmd "search_raw" search sample --raw
run_history_cmd "search_raw_user" search sample --user --raw
run_history_cmd "search_raw_assistant" search sample --assistant --raw
run_history_cmd "search_raw_both" search sample --user --assistant --raw

# Test 3: Search with role filters returns only matching roles
run_history_cmd "search_user_only" search sample --user
run_history_cmd "search_assistant_only" search sample --assistant
run_history_cmd "search_both_roles" search sample --user --assistant

# Test 4: Show with various range formats combined with role filters
run_history_cmd "show_range_last_2_user" show --user last-2
run_history_cmd "show_range_0_3_assistant" show --assistant 0..3
run_history_cmd "show_range_1_to_end_both" show --user --assistant 1..

# Test 5: Verify indexing and numbering consistency in show output
run_history_cmd "show_indexing_test" show 0..7

# Test 6: Verify indexing and numbering consistency in search output
run_history_cmd "search_indexing_test" search sample

# Test 7: Search with keyword not found returns empty result gracefully
run_history_cmd "search_no_match" search "nonexistentkeyword"

# Test 8: Show with invalid range input should not crash (ok to print error), same with empty range
run_history_cmd "show_invalid_range" show "invalid"

# Test 10: Search with both --user and --assistant flags behaves same as no role filter
run_history_cmd "search_both_flags" search --user --assistant sample

# Test 12: Search with keyword and no matches outputs nothing (no error)
run_history_cmd "search_keyword_no_results" search "unmatchablekeyword"

# Now test pruning

# Setup helper: add an assistant message with known content to prune
n=0
add_assistant_entry() {
    local user_msg="$1"
    local assistant_msg="$2"
    local newline=$'\n'

    # Expand literal \\n sequences so callers can pass multiline content.
    assistant_msg="${assistant_msg//\\n/$newline}"

    # Prepare dummy API response JSON with assistant message content
    local tmp_resp=$(mktemp)
    jq -n --arg content "$assistant_msg" '{
        choices: [{
            message: { role: "assistant", content: $content }
        }]
    }' > "$tmp_resp"

    export MOCK_CURL_RESPONSE_FILE="$tmp_resp"
    printf '%s' "$user_msg" | run_send_cmd "add_assistant_entry_$n" +read
    n=$(( n + 1 ))
    unset MOCK_CURL_RESPONSE_FILE
    rm -f "$tmp_resp"
}

# Test prune --reduce (default prune) removes fenced blocks but keeps placeholders
run_history_cmd "prune_reduce" prune --reduce assistant:last
run_history_cmd "prune_reduce_show" show assistant:last

# Add a fresh assistant entry with fenced code block for testing
add_assistant_entry "User message for reduce prune" "Here is code:\n\`\`\`bash\necho hello\n\`\`\`\nEnd."

run_history_cmd "prune_explicit_reduce" prune --reduce last
run_history_cmd "prune_explicit_reduce_show" show last

# Test prune --cut replaces entire content with placeholder
add_assistant_entry "User message for cut prune" "This entire message will be replaced."

run_history_cmd "prune_cut" prune --cut last
run_history_cmd "prune_cut_show" show last

# Test prune --edit opens editor (simulate editor by overriding EDITOR)
add_assistant_entry "User message for edit prune" "This message contains old text."

# Run prune --edit last entry (should replace 'old' with 'new')
export EDITOR="$TEST_ROOT/mock_editor_sed.sh"
run_history_cmd "prune_edit" prune --edit last
unset EDITOR
run_history_cmd "prune_edit_show" show last


# Test prune with range to prune multiple entries with --cut
add_assistant_entry "User message A" "Message A content"
add_assistant_entry "User message B" "Message B content"

# Prune last two assistant messages with --cut
run_history_cmd "prune_cut_multiple" prune --cut assistant:last-1..
run_history_cmd "prune_cut_multiple_show" show assistant:last-1..

# Sticky, unsticky and simliar tests

run_history_cmd "sticky_user_0" sticky 0
run_history_cmd "sticky_user_0_show" show 0
run_history_cmd "unsticky_user_0" unsticky 0
run_history_cmd "unsticky_user_0_show" show 0
run_history_cmd "retain_assistant_1" retain 1
run_history_cmd "retain_assistant_1_show" show 1
run_history_cmd "delete_retained_assistant_1" delete 1
run_history_cmd "delete_retained_assistant_1_show" show 1
run_history_cmd "hide_retained_assistant_1" hide 1
run_history_cmd "hide_retained_assistant_1_show" show 1
run_history_cmd "unretain_assistant_1" unretain 1
run_history_cmd "unretain_assistant_1_show" show 1

run_history_cmd "hide_user_0" hide 0
run_history_cmd "hide_user_0_show" show 0
run_history_cmd "unhide_user_0" unhide 0
run_history_cmd "unhide_user_0_show" show 0

printf '%s\n' 'Replacement content for entry zero.' | run_history_cmd "replace_user_0" replace 0
run_history_cmd "replace_user_0_show" show 0
run_history_cmd "restore_user_0" restore 0
run_history_cmd "restore_user_0_show" show 0

# Prune and restore the long assistant entry so --cut has a visible effect.
run_history_cmd "prune_assistant_0" prune --cut assistant:0
run_history_cmd "prune_assistant_0_show" show 1
run_history_cmd "restore_assistant_1" restore 1
run_history_cmd "restore_assistant_1_show" show 1

# Both summarize and its compact alias send a summary request and update the
# history. Show the resulting entries after each operation.
run_history_cmd "retain_0_2_before_summary" retain 0..2
add_assistant_entry "Summary setup user" "Summary setup assistant"
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_1.json"
run_history_cmd "summarize" summarize
unset MOCK_CURL_RESPONSE_FILE
run_history_cmd "summarize_show" show all

run_history_cmd "delete_user_0" unretain 0..2
export MOCK_CURL_RESPONSE_FILE="$FIXTURE_DIR/response_2.json"
run_history_cmd "compact" compact
unset MOCK_CURL_RESPONSE_FILE
run_history_cmd "compact_show" show all

run_history_cmd "verify" verify

# Add an otherwise-valid orphan tool result so repair has a concrete issue to
# fix, then inspect the history before and after repair.
jq '
  . as $history
  | .entries += [{
      role: "tool",
      index: $history.next_index.global,
      tool_index: $history.next_index.tool,
      timestamp: "20260101T000002",
      id: "repair-orphan-result",
      tool_call_id: "missing-assistant-call",
      content: "Orphan tool output"
    }]
  | .next_index.global += 1
  | .next_index.tool += 1
' "$history_file" > "$history_file.tmp"
mv "$history_file.tmp" "$history_file"
run_history_cmd "verify_orphan" verify
run_history_cmd "verify_orphan_show" show all
run_history_cmd "repair_orphan" repair
run_history_cmd "repair_orphan_show" show all

# clear empties entries but preserves counters; the next append must continue
# from the previous indexes.
run_history_cmd "clear" clear
run_history_cmd "clear_show" show all
run_jq_cmd "clear_check" -c .next_index "$history_file"
add_assistant_entry "After clear user" "After clear assistant"
run_history_cmd "clear_next_indexes_show" show all

# Clean up fixtures directory
rm -rf "$FIXTURE_DIR"

# Cleanup
cleanup_mock_curl
cleanup_maia_home
common_cleanup_output_dir

test_end
