#!/bin/bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

# Split a limited-shell command line into raw words without performing expansions.
# Quote and escape syntax is retained for later processing stages.
# Usage: parse_command_line <output-array-name> <command-line>
# Returns 2 for invalid arguments, a trailing escape, or an unclosed quote.
# On failure, the output array is left unchanged.
parse_command_line() {
    if (( $# != 2 )); then
        return 2
    fi

    local output_name="$1"
    local input="$2"
    if [[ -z "$output_name" ]]; then
        return 2
    fi

    local -n output_ref="$output_name"
    local -a words=()
    local word=""
    local quote=""
    local length=${#input}
    local index
    local word_started=0

    for ((index = 0; index < length; index++)); do
        local char="${input:index:1}"

        if [[ -n "$quote" ]]; then
            word+="$char"

            if [[ "$quote" == "'" ]]; then
                if [[ "$char" == "'" ]]; then
                    quote=""
                fi
            elif [[ "$char" == $'\\' ]]; then
                if ((index + 1 < length)); then
                    local next_char="${input:index+1:1}"
                    case "$next_char" in
                        '"'|$'\\'|'$'|'`'|$'\n')
                            word+="$next_char"
                            index=$((index + 1))
                            ;;
                    esac
                fi
            elif [[ "$char" == '"' ]]; then
                quote=""
            fi
            continue
        fi

        if [[ "$char" == $'\\' ]]; then
            if ((index + 1 >= length)); then
                return 2
            fi
            local next_char="${input:index+1:1}"
            word+="$char$next_char"
            index=$((index + 1))
            word_started=1
        elif [[ "$char" == "'" || "$char" == '"' ]]; then
            word+="$char"
            quote="$char"
            word_started=1
        elif [[ "$char" == [[:space:]] ]]; then
            if ((word_started)); then
                words+=("$word")
                word=""
                word_started=0
            fi
        else
            word+="$char"
            word_started=1
        fi
    done

    if [[ -n "$quote" ]]; then
        return 2
    fi

    if ((word_started)); then
        words+=("$word")
    fi

    output_ref=("${words[@]}")
}
