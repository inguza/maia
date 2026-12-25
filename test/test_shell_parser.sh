#!/usr/bin/env bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

set -euo pipefail

source "$(dirname "$0")/common.sh"

test_start
common_setup_output_dir
# The shared output normalizer currently requires a Maia home.
setup_maia_home

readonly SHELL_COMMON="$M_ROOT/lib/maia/tools/shell-common.sh"
readonly BASE_DIR="$OUTPUT_DIR/base"
readonly EMPTY_BASE_DIR="$OUTPUT_DIR/empty-base"
mkdir -p "$BASE_DIR/x" "$EMPTY_BASE_DIR"
touch -- "$BASE_DIR/a.txt" "$BASE_DIR/b.txt" "$BASE_DIR/c.dat" \
    "$BASE_DIR/x/foo bar.csv" "$BASE_DIR/x/foo bar.txt"

# Each case gets separate expected output for raw parsing and final expansion.
run_shell_case() {
    local test_id="$1"
    local command_line="$2"
    local basepath="${3:-$BASE_DIR}"

    run_and_check "test_shell_parser_${test_id}" bash -c '
        source "$1"
        command_line="$2"
        status=0
        argument=""
        declare -a parsed=(unchanged)

        parse_command_line parsed "$command_line" || status=$?

        printf "status: %s\n" "$status"
        for argument in "${parsed[@]}"; do
            printf "  [%s]\n" "$argument"
        done
    ' _ "$SHELL_COMMON" "$command_line"

    run_and_check "test_shell_parser_${test_id}_expand" bash -c '
        source "$1"
        command_line="$2"
        basepath="$3"
        parse_status=0
        status=0
        argument=""
        declare -a parsed=(unchanged)
        declare -a expanded=(unchanged)

        parse_command_line parsed "$command_line" || parse_status=$?
        if ((parse_status != 0)); then
            printf "parse_status: %s\n" "$parse_status"
            printf "status: skipped\n"
        else
            expand_command_line expanded parsed "$basepath" || status=$?
            printf "status: %s\n" "$status"
        fi
        for argument in "${expanded[@]}"; do
            printf "  [%s]\n" "$argument"
        done
    ' _ "$SHELL_COMMON" "$command_line" "$basepath"
}

# Every parser case also verifies how expansion consumes the raw words.
run_shell_case empty_input ''
run_shell_case whitespace_only $' \t\n'
run_shell_case simple_words 'grep -n file.txt'
run_shell_case command_only 'command'
run_shell_case variable_name '$varname'
run_shell_case braced_variable '${varname}'
run_shell_case array_variable '${var[@]}'
run_shell_case quoted_variable '"$varname"'
run_shell_case single_quoted_variable "'\$varname'"
run_shell_case mixed_variable_segments "prefix\"\$varname\"'\${var[@]}'"
run_shell_case malformed_parameter_expansion '${var[@]'
run_shell_case command_substitution_with_spaces 'command "$(someothercommand with args)"'
run_shell_case mixed_quotes_and_escaped_space "grep \"foo \$a\"'\$bar' foo\\ bbar.txt"
run_shell_case adjacent_quoted_parts "pre\" middle\"'post'"
run_shell_case empty_quoted_word '""'
run_shell_case shell_operators_are_text 'x|y >z; q'
run_shell_case command_substitution_syntax 'somecommand "$("someothercommand")"'
run_shell_case unclosed_single_quote "'unfinished"
run_shell_case unclosed_double_quote '"unfinished'
run_shell_case trailing_backslash 'trailing\'

# Expansion coverage: quote/escape evaluation, unmatched patterns, extglobs,
# multiple matches, and paths containing spaces.
run_shell_case quote_removal 'some" word"'
run_shell_case quoted_glob '"*.txt"'
run_shell_case escaped_glob '\*.txt'
run_shell_case escaped_plain_character 'foo\qbar'
run_shell_case multiple_matches '*.txt'
run_shell_case extglob_matches '@(a|b).txt'
run_shell_case escaped_space_glob 'x/foo\ bar.*'
run_shell_case unmatched_glob 'missing-*.txt'
run_shell_case unmatched_escaped_space_glob 'x/foo\ bar.*' "$EMPTY_BASE_DIR"
run_shell_case invalid_basepath 'x/foo\ bar.*' "$OUTPUT_DIR/missing-base"
run_shell_case mixed_quoted_path '"x/foo bar".*'
run_shell_case single_quoted_extglob "'@(a|b).txt'"
run_shell_case empty_quoted_argument '""'

cleanup_maia_home
common_cleanup_output_dir
test_end
