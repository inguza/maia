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
    grep "Change ID:" "${OUTPUT_DIR}/test_tool_${1}.capture" | sed 's/Change ID:[[:space:]]//;'
}

run_tool_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_tool_${test_id}" $MAIA tool run "$@"
}

run_command_cmd() {
    local test_id="$1"
    local command_line="$2"
    run_and_check "test_command_${test_id}" $MAIA tool run command-exec "$(jq -cn --arg command "$command_line" '{command: $command}')"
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

# Permission testing

mkdir "$XMAIA_HOME/dir-writable"
mkdir "$XMAIA_HOME/dir-writable2"
echo "EE" > "$XMAIA_HOME/dir-writable/ee.txt"
mkdir "$XMAIA_HOME/dir-propos"
mkdir "$XMAIA_HOME/dir-propos2"
echo "DD" > "$XMAIA_HOME/dir-propos/dd.txt"
mkdir "$XMAIA_HOME/dir-propose"
mkdir "$XMAIA_HOME/dir-propose2"
echo "CC" > "$XMAIA_HOME/dir-propose/cc.txt"
mkdir "$XMAIA_HOME/dir-readonly"
mkdir "$XMAIA_HOME/dir-readonly2"
echo "BB" > "$XMAIA_HOME/dir-readonly/bb.txt"
mkdir "$XMAIA_HOME/dir-denied"
mkdir "$XMAIA_HOME/dir-denied2"
echo "AA" > "$XMAIA_HOME/dir-denied/aa.txt"
mkdir "$XMAIA_HOME/dir-mixed"
echo "Den" > "$XMAIA_HOME/dir-mixed/den.txt"
echo "All" > "$XMAIA_HOME/dir-mixed/all.txt"
mkdir "$XMAIA_HOME/dir-empty"

run_approve_cmd "approve_tools_testsetup" --type exec replace \
		"*" \
		"util-uniq:write"

run_tools_cmd "approve_file_change" replace \
		"*" \
		"change-*:write" \
		"command-exec:limited-exec"

run_approve_cmd "approve_file_testsetup" replace \
		"dir-writable*:write" \
		"dir-propose*:propose" \
		"dir-readonly/*:readonly" \
		"dir-denied*/*:deny" \
		"dir-mixed/den.txt:deny"

# diff: exercise the exact-two-path repetition in the command specification
printf 'left side\n' > "$XMAIA_HOME/diff-left.txt"
printf 'right side\n' > "$XMAIA_HOME/diff-right.txt"
run_command_cmd "diff-two-files" 'diff diff-left.txt diff-right.txt'

# grep
run_command_cmd "grep-r" 'grep -R ""'
run_command_cmd "grep-r-dot" 'grep -R "" .'
run_command_cmd "grep-n-w-ee" 'grep "" dir-writable/ee.txt'
run_change_cmd "change-list-after-grep-n-w-ee" list --all
run_command_cmd "grep-n-w-ee-w" 'grep "" dir-writable/*.txt'
run_change_cmd "change-list-after-grep-n-w-ee-w" list --all
run_command_cmd "grep-n-w-ee2-w" 'grep "" dir-writable2/*'
run_change_cmd "change-list-after-grep-n-w-ee2-w" list --all
run_change_cmd "change-delete-pre-grep-div-denied-1" delete --all
run_command_cmd "grep-n-d-aa" 'grep "" dir-denied/aa.txt'
run_command_cmd "grep-n-d-aa-w" 'grep "" dir-denied/*'
run_command_cmd "grep-n-d-aa2-w" 'grep "" dir-denied2/*'
run_change_cmd "change-list-after-grep-div-denied-1" list --all
run_change_cmd "change-delete-after-grep-div-denied-1" delete --all
run_command_cmd "grep-n-d-den-w" 'grep "" dir-mixed/*'
run_change_cmd "change-list-after-grep-n-d-den-w" list --all
run_command_cmd "grep-n-d-den" 'grep "" dir-mixed/den.txt'
run_change_cmd "change-list-after-grep-n-d-den" list --all
run_command_cmd "grep-n-d-all" 'grep "" dir-mixed/all.txt'
run_command_cmd "grep-n-d-den-w-more" 'grep "" dir-mixed/* foobar .'
run_change_cmd "change-list-after-various-grep-1" list --all
run_tool_cmd "grep-stdout" core-pipe '{"pipeline":[
{"name":"core-print","arguments":{"content":"AAAA"}},
{"name":"command-exec","arguments":{"command":"grep AA"}}
]}'
run_change_cmd "change-delete-after-various-grep-1" delete --all
# ls
run_command_cmd "ls" 'ls'
run_command_cmd "ls-dot" 'ls .'
run_command_cmd "ls-w" 'ls *'
run_command_cmd "ls-writable" 'ls dir-writable'
run_command_cmd "ls-writable-w" 'ls dir-writable/*'
run_command_cmd "ls-denied" 'ls dir-denied'
run_command_cmd "ls-denied-w" 'ls dir-denied/*'
run_command_cmd "ls-propose" 'ls dir-propose'
run_command_cmd "ls-propose-w" 'ls dir-propose/*'
run_command_cmd "ls-readonly" 'ls dir-readonly'
run_command_cmd "ls-readonly-w" 'ls dir-readonly/*'
run_command_cmd "ls-mixed" 'ls dir-mixed'
run_command_cmd "ls-mixed-w" 'ls dir-mixed/*'
run_command_cmd "ls-missing" 'ls dir-xx'
run_command_cmd "ls-missing-w1" 'ls dir-xx/*'
run_command_cmd "ls-missing-w2" 'ls dir-empty/*'
run_change_cmd "ls-after-various-ls-1" delete --all
# cat
run_command_cmd "cat-readonly-w" 'cat dir-readonly/*'
run_command_cmd "cat-mixed-w" 'cat dir-mixed/*'
run_command_cmd "cat-denied-w" 'cat dir-denied/*'
run_and_check "test_command_${test_id}" $MAIA tool run command-exec "$(jq -cn --arg command "$command_line" '{command: $command}')"
run_tool_cmd "cat-stdout" core-pipe '{"pipeline":[
{"name":"core-print","arguments":{"content":"A"}},
{"name":"command-exec","arguments":{"command":"cat -"}}
]}'
run_change_cmd "cat-after-various-1" change delete --all
# find
MAIA_TEST_OUTPUT_CONDITION="hidemaiahomedir"
run_command_cmd "find" 'find'
run_command_cmd "find-mixed" 'find dir-mixed'
run_command_cmd "find-mixeds" 'find dir-mixed/'
run_command_cmd "find-mixed-w" 'find dir-mixed/*'
run_command_cmd "find-denied" 'find dir-denied'
run_command_cmd "find-denieds" 'find dir-denied/'
run_command_cmd "find-denied-w" 'find dir-denied/*'
run_change_cmd "find-after-various-1" change delete --all
# write
run_tool_cmd "file-write-1-1" "file-write" '{"path": "dir-writable/1.txt","content":"First write content 1\n"}'
run_change_cmd "change-list-after-file-write-1-1" list --all
run_command_cmd "ls-writable-after-file-write-1-1" 'ls dir-writable'

run_tool_cmd "file-change-1-2" "file-change" '{"path": "dir-writable/1.txt","changes":[{"existing":"First write content 1\n","replacement":"Rewritten content 1\n"}]}'
run_change_cmd "change-list-after-file-change-1-2" list --all
run_command_cmd "ls-writable-after-file-change-1-2" 'ls dir-writable'
#C3=$(capture_change "file-change-1-3")

run_tool_cmd "file-write-2-1" "file-write" '{"path": "dir-readonly/1.txt","content":"First write content 1\n"}'
run_change_cmd "change-list-after-file-write-2-3" list --all
run_command_cmd "ls-readonly-after-file-write-2-3" 'ls dir-readonly'

run_tool_cmd "file-write-3-1" "file-write" '{"path": "dir-denied/1.txt","content":"First write content 1\n"}'
run_change_cmd "change-list-after-file-write-3-1" list --all
run_command_cmd "ls-denied-after-file-write-3-1" 'ls dir-denied'

run_tool_cmd "file-write-4-1" "file-write" '{"path": "dir-propose/1.txt","content":"First write content 1\n"}'
run_change_cmd "change-list-after-file-write-4-1" list --all
run_command_cmd "ls-propose-after-file-write-4-1" 'ls dir-propose'
C4=$(capture_change "file-write-4-1")
run_tool_cmd "maia-change-apply-4-2" "change-apply" '{"ids": ["'$C4'"]}'
run_change_cmd "change-list-after-change-apply-4-2" list --all
run_command_cmd "ls-propose-after-file-apply-4-2" 'ls dir-propose'

run_tool_cmd "file-write-5-1" "file-write" '{"path": "1.txt","content":"First write content 1\n"}'
run_change_cmd "change-list-after-file-write-5-1" list --all
run_command_cmd "ls-propose-after-file-write-5-1" 'ls'
C5=$(capture_change "file-write-5-1")
run_tool_cmd "maia-change-apply-5-2" "change-apply" '{"ids": ["'$C5'"]}'
run_change_cmd "change-list-after-change-apply-5-2" list --all
run_command_cmd "ls-propose-after-file-write-5-2" 'ls dir-propose'
run_change_cmd "file-after-various-1" delete --all

# Commands that write data
printf 'alpha\nalpha\nbeta\n' > "$XMAIA_HOME/uniq-input.txt"
run_command_cmd "uniq-write-denied" 'uniq uniq-input.txt dir-denied/uniq-output.txt'
run_command_cmd "uniq-check-denied-write" 'ls dir-denied'
run_command_cmd "uniq-write-readonly" 'uniq uniq-input.txt dir-readonly/uniq-output.txt'
run_command_cmd "uniq-check-readonly-write" 'ls dir-readonly'
run_command_cmd "uniq-write-propose" 'uniq uniq-input.txt dir-propose/uniq-output.txt'
run_command_cmd "uniq-check-proposed-write" 'ls dir-propose'
run_command_cmd "uniq-write-normal" 'uniq uniq-input.txt dir-writable/uniq-output.txt'
run_command_cmd "uniq-check-normal-write" 'ls dir-writable'
run_command_cmd "uniq-check-normal-content" 'cat dir-writable/uniq-output.txt'
run_change_cmd "uniq-write-cleanup" delete --all

# Cleanup
cleanup_maia_home
common_cleanup_output_dir

test_end
