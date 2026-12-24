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
setup_maia_home

readonly CHANGE_PL="$M_ROOT/lib/maia/core/change.pl"
readonly CASE_DIR="$OUTPUT_DIR/cases"
mkdir -p "$CASE_DIR"
# Create the exact source and change JSON for a case, run change.pl, then
# capture the resulting target through the standard expected-output harness.
# Case names must be unique because they identify both the case directory and
# the expected-output files created by run_and_check.
run_change_case() {
    local name="$1"
    local source="$2"
    local old="$3"
    local new="$4"
    local legacy_names="${5:-false}"
    local dir="$CASE_DIR/$name"
    mkdir -p "$dir"
    printf '%s' "$source" > "$dir/source.txt"
    if [[ "$legacy_names" == true ]]; then
        jq -cn --arg old "$old" --arg new "$new" \
            '[{existing:$old,replacement:$new}]' > "$dir/change.json"
    else
        jq -cn --arg old "$old" --arg new "$new" \
            '[{old:$old,new:$new}]' > "$dir/change.json"
    fi
    : > "$dir/fallback.txt"

    run_and_check "$name" bash -c '
        change_pl=$1
        target=$2
        change_json=$3
        fallback=$4
        root=$5
        perl "$change_pl" source.txt "$target" "$change_json" "$fallback" "$root" &&
            cat "$target"
    ' _ "$CHANGE_PL" "$dir/target.txt" "$dir/change.json" \
        "$dir/fallback.txt" "$dir"
}

# Exact matches at the beginning, middle, and end, at several sizes, with
# unique and repeated text. Repeated text documents the current first-match rule.
run_change_case exact_start_small $'alpha\nbeta\n' 'alpha' 'START'
run_change_case exact_middle_medium $'head\nmedium section to replace\ntail\n' \
    'medium section to replace' 'MIDDLE'
run_change_case exact_end_large \
    $'header\nThis is a deliberately longer final section that spans\nmore than one line and ends at the file boundary.\n' \
    $'This is a deliberately longer final section that spans\nmore than one line and ends at the file boundary.\n' \
    $'REPLACED final section\n'
run_change_case exact_repeated_first_only $'same\nbetween\nsame\n' 'same' 'replaced'
run_change_case exact_legacy_json_names $'legacy old text\n' 'legacy old text' 'legacy new text' true

# Exact Unicode and exact backslash-containing matches.
unicode_4982=$'\u4982'
run_change_case exact_unicode_utf8 $'before \u4982 after\n' "$unicode_4982" 'UNICODE'
run_change_case exact_backslash_literal 'path\to\file' 'path\to\file' 'new-path'

# Exact matching for proposal runs of 2, 4, and 8 backslashes.
make_backslashes() {
    REPLY=""
    local i
    for ((i = 0; i < $1; i++)); do
        REPLY+='\'
    done
}
for run_length in 2 4 8; do
    make_backslashes "$run_length"
    backslashes="$REPLY"
    run_change_case "exact_backslashes_$run_length" \
        "left${backslashes}right" "${backslashes}" 'X'
done

# The backslash fallback halves only recognized runs in old and replacement:
# 2 -> 1, 4 -> 2, 8 -> 4, and 16 -> 8. The source uses the collapsed form.
for run_length in 2 4 8 16; do
    make_backslashes "$run_length"
    proposed="$REPLY"
    make_backslashes "$((run_length / 2))"
    in_file="$REPLY"
    run_change_case "backslash_fallback_$run_length" \
        "left${in_file}right" "$proposed" "new${proposed}text"
done

# Backslash fallback also transforms only eligible runs in the replacement;
# unsupported runs remain as they were.
make_backslashes 2
old_two="$REPLY"
make_backslashes 4
new_four="$REPLY"
make_backslashes 2
new_two="$REPLY"
make_backslashes 1
single_backslash="$REPLY"
run_change_case backslash_old_and_new \
    "before ${single_backslash} after" "${old_two}" "new ${new_four} and ${new_two}"

# Runs not listed as eligible must not trigger the backslash fallback.
make_backslashes 3
odd_three="$REPLY"
make_backslashes 2
collapsed_two="$REPLY"
run_change_case backslash_odd_old_rejected "left${collapsed_two}right" \
    "$odd_three" 'should not replace'
make_backslashes 32
long_run="$REPLY"
make_backslashes 16
sixteen_run="$REPLY"
run_change_case backslash_too_long_rejected "left${sixteen_run}right" \
    "$long_run" 'should not replace'

# Unicode relaxed matching: each old spelling is tested against the UTF-8,
# raw big-endian bytes, single-byte form where applicable, and escape spellings.
olds_4982=( "$unicode_4982" '\x4982' 'U+4982' )
contents_4982=(
    "$unicode_4982"
    $'\x49\x82'
    '\x4982'
    '\X4982'
    'U+4982'
    'u+4982'
)
for old_index in "${!olds_4982[@]}"; do
    for content_index in "${!contents_4982[@]}"; do
        source_text="prefix ${contents_4982[$content_index]} suffix"$'\n'
        run_change_case "unicode_4982_old${old_index}_content${content_index}" \
            "$source_text" "${olds_4982[$old_index]}" 'UNICODE'
    done
done

# U+00E9 also exercises the supported one-byte raw representation.
unicode_00e9=$'\u00E9'
olds_00e9=( "$unicode_00e9" '\x00E9' 'U+00E9' )
contents_00e9=( "$unicode_00e9" $'\xC3\xA9' $'\xE9' '\x00E9' '\x00e9' '\X00E9' 'U+00E9' 'U+00e9' 'u+00E9' )
for old_index in "${!olds_00e9[@]}"; do
    for content_index in "${!contents_00e9[@]}"; do
        source_text="prefix ${contents_00e9[$content_index]} suffix"$'\n'
        run_change_case "unicode_00e9_old${old_index}_content${content_index}" \
            "$source_text" "${olds_00e9[$old_index]}" 'ACCENT'
    done
done

# Unicode matching combines with relaxed line-boundary whitespace and with
# the backslash fallback. The latter checks that both fallbacks can compose.
run_change_case unicode_relaxed_indentation \
    $'before\n    label: \xE4\xA6\x82  \n after\n' \
    "  label: ${unicode_4982}  " 'label: changed'
make_backslashes 2
unicode_backslash_old="$REPLY"
make_backslashes 1
unicode_backslash_file="$REPLY"
unicode_backslash_source=$'before\n    key'
unicode_backslash_source+="${unicode_backslash_file}: \\x4982  "
unicode_backslash_source+=$'\n after\n'
run_change_case unicode_backslash_relaxed \
    "$unicode_backslash_source" \
    "key${unicode_backslash_old}: ${unicode_4982}" \
    "new${unicode_backslash_old}: ${unicode_4982}"

# Relaxed matching must preserve line structure, accept different boundary
# indentation, and handle old text ending in a newline without inventing a
# further empty line.
run_change_case relaxed_indent_and_trailing_spaces \
    $'before\n\t  value\t  \nafter\n' '  value  ' 'changed'
run_change_case relaxed_multiple_lines \
    $'before\n\tfirst line  \n    second line\nafter\n' \
    $'first line\nsecond line' $'new first\nnew second'

# Exercise a long relaxed line with thousands of literal tokens. Different
# leading indentation prevents the exact-match path from bypassing the parser;
# the short replacement keeps the captured test output readable.
printf -v long_match '%*s' 8192 ''
long_match=${long_match// /x}
long_source=$'before\n  '
long_source+="${long_match}"
long_source+=$'\nafter\n'
long_old="    ${long_match}"
run_change_case relaxed_long_line_many_tokens \
    "$long_source" "$long_old" 'changed'

run_change_case relaxed_old_trailing_newline_not_eof \
    $'one\nnext\n' $' one \n' $'first\n'
run_change_case relaxed_old_trailing_newline_at_eof \
    'one' $' one \n' $'first\n'

# Synthetic final-newline handling: a proposed old string ending in a newline
# can match a file that originally has no final newline; cleanup restores it.
run_change_case synthetic_newline_at_eof 'END' $'END\n' $'DONE\n'

cleanup_maia_home
common_cleanup_output_dir
test_end
