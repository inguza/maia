#!/usr/bin/env bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

set -eo pipefail

source "$(dirname "$0")/common.sh"

test_start

common_setup_output_dir
setup_maia_home

# Create default workspace after MAIA home creation
echo "Working in $XMAIA_HOME"
$MAIA workspace create --path "$XMAIA_HOME" default > /dev/null 2>&1
$MAIA session create --workspace default default > /dev/null 2>&1
# Allow all tools and skills
$MAIA tool replace "command-exec:limited-exec" > /dev/null 2>&1
touch "$XMAIA_HOME/file-to-see.txt"
# Environment setup for tool running
export MAIA_SESSION=default

capture_change() {
    cat "${TEST_ROOT}/various_tools/output/test_tool_${1}.capture" | grep "Change ID:" | sed 's/Change ID:[[:space:]]//;'
}

run_tool_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_tool_${test_id}" $MAIA tool run "$@"
}

run_command_cmd() {
    local test_id="$1"
    shift 1
    run_and_check "test_command_${test_id}" $MAIA tool run command-exec "$(jq -cn --args '{command: $ARGS.positional}' -- "$@")"
}

# Helper to run a session command and check output
run_tools_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_tools_${test_id}" $MAIA tool "$@"
}

# Helper to run a session command and check output
run_approve_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_approve_${test_id}" $MAIA approve "$@"
}

# Helper to run a skill command and check output
run_change_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_change_${test_id}" $MAIA change "$@"
}

run_approve_cmd "approve_echo" --type exec replace "core-echo"
run_approve_cmd "approve_list_echo" list

run_command_cmd "echo_x" echo x
run_command_cmd "echo_d_x" echo '$(echo x)'
run_command_cmd "else_x" anything xx

run_approve_cmd "approve_all_no_write" --type exec replace "*"
run_approve_cmd "approve_list_all_no_write" list
# Does not work since it changes every single time
#run_command_cmd "date" date
run_command_cmd "date_s" date +somestring
# ls
run_command_cmd "ls" ls
# will give new date every day
#run_command_cmd "ls-l" ls '-l'
run_command_cmd "ls-s" ls '*'

echo "aaaa" > "$XMAIA_HOME/file-to-see.txt"
echo "aaab" >> "$XMAIA_HOME/file-to-see.txt"
echo "aaac" >> "$XMAIA_HOME/file-to-see.txt"
echo "aaad" >> "$XMAIA_HOME/file-to-see.txt"
echo "baaa" >> "$XMAIA_HOME/file-to-see.txt"
echo "baab" >> "$XMAIA_HOME/file-to-see.txt"
echo "baac" >> "$XMAIA_HOME/file-to-see.txt"
echo "baad" >> "$XMAIA_HOME/file-to-see.txt"
echo "caaa" >> "$XMAIA_HOME/file-to-see.txt"
echo "caab" >> "$XMAIA_HOME/file-to-see.txt"
echo "caac" >> "$XMAIA_HOME/file-to-see.txt"
echo "caad" >> "$XMAIA_HOME/file-to-see.txt"

run_command_cmd "grep-n-a-b" grep -n -A 1 -B 1 "baab" *
run_command_cmd "cat-dd-a" cat -- *

run_approve_cmd "approve_all_write" --type exec replace "*:write"
run_approve_cmd "approve_list_all_write" list
run_approve_cmd "approve_util_sed" --type exec replace "util-sed:write"
run_approve_cmd "approve_list_util_sed" list
run_approve_cmd "approve_util_patch" --type exec replace "util-patch:write"
run_approve_cmd "approve_list_util_patch" list

# Cleanup
cleanup_maia_home
common_cleanup_output_dir

test_end
