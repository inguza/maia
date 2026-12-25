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

# Expand raw words from parse_command_line into executable argv words.
# Quotes are removed and backslash quoting is evaluated. Unquoted pathname
# patterns, including extglobs, are expanded relative to basepath. Unmatched
# patterns are kept literally. No variable or command substitutions are run.
# Usage: expand_command_line <output-array-name> <input-array-name> <basepath>
# Returns 2 for invalid arguments, a non-directory basepath, or malformed words.
# On failure, the output array is left unchanged.
_shell_glob_matches() {
    local output_name="$1"
    local basepath="$2"
    local pattern="$3"
    local -n output_ref="$output_name"
    local -a glob_matches=()
    local -a nonempty_matches=()
    local match

    mapfile -d '' -t glob_matches < <(
        cd -- "$basepath" || exit 1
        shopt -s extglob nullglob
        shopt -u failglob dotglob globstar nocaseglob
        unset GLOBIGNORE
        set +f
        IFS=''
        # Intentionally unquoted: with an empty IFS this performs pathname
        # expansion without splitting filenames that contain whitespace.
        declare -a expanded=( $pattern )
        if ((${#expanded[@]} > 0)); then
            printf '%s\0' "${expanded[@]}"
        fi
    )

    # Empty filenames are impossible; ignore empty records from the glob subprocess.
    for match in "${glob_matches[@]}"; do
        if [[ -n "$match" ]]; then
            nonempty_matches+=("$match")
        fi
    done

    output_ref=("${nonempty_matches[@]}")
}

expand_command_line() {
    if (( $# != 3 )); then
        return 2
    fi

    local output_name="$1"
    local input_name="$2"
    local basepath="$3"
    if [[ -z "$output_name" || -z "$input_name" || ! -d "$basepath" ]]; then
        return 2
    fi

    local -n output_ref="$output_name"
    local -n input_ref="$input_name"
    local -a raw_words=("${input_ref[@]}")
    local -a expanded_words=()
    local raw_word

    for raw_word in "${raw_words[@]}"; do
        local word=""
        local pattern=""
        local quote=""
        local has_glob=0
        local index
        local length=${#raw_word}

        for ((index = 0; index < length; index++)); do
            local char="${raw_word:index:1}"

            if [[ "$quote" == "'" ]]; then
                if [[ "$char" == "'" ]]; then
                    quote=""
                else
                    word+="$char"
                    case "$char" in
                        '*'|'?'|'['|']'|'('|')'|'|'|'+'|'@'|'!'|$'\\')
                            pattern+="\\$char"
                            ;;
                        *)
                            pattern+="$char"
                            ;;
                    esac
                fi
                continue
            fi

            if [[ "$quote" == '"' ]]; then
                if [[ "$char" == '"' ]]; then
                    quote=""
                elif [[ "$char" == $'\\' ]] && ((index + 1 < length)); then
                    local next_char="${raw_word:index+1:1}"
                    case "$next_char" in
                        '"'|$'\\'|'$'|'`'|$'\n')
                            if [[ "$next_char" != $'\n' ]]; then
                                word+="$next_char"
                                case "$next_char" in
                                    '*'|'?'|'['|']'|'('|')'|'|'|'+'|'@'|'!'|$'\\')
                                        pattern+="\\$next_char"
                                        ;;
                                    *)
                                        pattern+="$next_char"
                                        ;;
                                esac
                            fi
                            index=$((index + 1))
                            ;;
                        *)
                            word+="$char"
                            pattern+="\\$char"
                            ;;
                    esac
                else
                    word+="$char"
                    case "$char" in
                        '*'|'?'|'['|']'|'('|')'|'|'|'+'|'@'|'!'|$'\\')
                            pattern+="\\$char"
                            ;;
                        *)
                            pattern+="$char"
                            ;;
                    esac
                fi
                continue
            fi

            if [[ "$char" == $'\\' ]]; then
                if ((index + 1 >= length)); then
                    return 2
                fi
                local next_char="${raw_word:index+1:1}"
                if [[ "$next_char" != $'\n' ]]; then
                    word+="$next_char"
                    case "$next_char" in
                        '*'|'?'|'['|']'|'('|')'|'|'|'+'|'@'|'!'|$'\\')
                            pattern+="\\$next_char"
                            ;;
                        *)
                            pattern+="$next_char"
                            ;;
                    esac
                fi
                index=$((index + 1))
            elif [[ "$char" == "'" || "$char" == '"' ]]; then
                quote="$char"
            else
                word+="$char"
                pattern+="$char"
                case "$char" in
                    '*'|'?'|'[')
                        has_glob=1
                        ;;
                    '+'|'@'|'!')
                        if ((index + 1 < length)) && [[ "${raw_word:index+1:1}" == '(' ]]; then
                            has_glob=1
                        fi
                        ;;
                esac
            fi
        done

        if [[ -n "$quote" ]]; then
            return 2
        fi

	# has_glob is a speed optimization to avoid lookup for all strings
        if ((has_glob)); then
            local -a matches=()
            _shell_glob_matches matches "$basepath" "$pattern"
            if ((${#matches[@]} > 0)); then
                expanded_words+=("${matches[@]}")
            else
                expanded_words+=("$word")
            fi
        else
            expanded_words+=("$word")
        fi
    done

    output_ref=("${expanded_words[@]}")
}
