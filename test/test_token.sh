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

test_start

common_setup_output_dir
setup_maia_home

run_token_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_token_${test_id}" $MAIA token "$@"
}

# Test help output
run_token_cmd "help" --help

# Deleting one of two home-scope tokens leaves a single inline MYL value.
# Let the standard expected-output checks verify that it remains listable.
token_file="$XMAIA_HOME/.maia/auth.myl"
printf 'tokens:\n  first:aaaaaaaaaaaaaaaaaaaaaaaa:%064d\n  second:bbbbbbbbbbbbbbbbbbbbbbbb:%064d\n' 0 0 > "$token_file"
run_token_cmd "list_multiple" list
run_token_cmd "delete_first" delete first:aaaaaaaaaaaaaaaaaaaaaaaa
run_token_cmd "list_remaining" list
run_token_cmd "delete_last" delete second:bbbbbbbbbbbbbbbbbbbbbbbb
run_token_cmd "list_empty" list

# Cleanup
cleanup_maia_home
common_cleanup_output_dir

test_end
