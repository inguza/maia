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
# Setting up the maia home is unnecessary, but the current test harness require
# it so we keep it here. Can be removed when the test harness dependency is removed.
setup_maia_home

run_parser_case() {
    local test_id="$1"
    local command_line="$2"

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
    ' _ "$M_ROOT/lib/maia/tools/shell-common.sh" "$command_line"
}

run_parser_case empty_input ''
run_parser_case whitespace_only $' \t\n'
run_parser_case simple_words 'grep -n file.txt'
run_parser_case command_only 'command'
run_parser_case variable_name '$varname'
run_parser_case braced_variable '${varname}'
run_parser_case array_variable '${var[@]}'
run_parser_case quoted_variable '"$varname"'
run_parser_case single_quoted_variable "'\$varname'"
run_parser_case mixed_variable_segments "prefix\"\$varname\"'\${var[@]}'"
run_parser_case malformed_parameter_expansion '${var[@]'
run_parser_case command_substitution_with_spaces 'command "$(someothercommand with args)"'
run_parser_case mixed_quotes_and_escaped_space "grep \"foo \$a\"'\$bar' foo\\ bbar.txt"
run_parser_case adjacent_quoted_parts "pre\" middle\"'post'"
run_parser_case empty_quoted_word '""'
run_parser_case shell_operators_are_text 'x|y >z; q'
run_parser_case command_substitution_syntax 'somecommand "$("someothercommand")"'
run_parser_case unclosed_single_quote "'unfinished"
run_parser_case unclosed_double_quote '"unfinished'
run_parser_case trailing_backslash 'trailing\'

cleanup_maia_home
common_cleanup_output_dir
test_end
