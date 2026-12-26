#!/bin/bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

set -eo pipefail

. "$MAIA_CORE_LIB_DIR/common.sh"
. "$MAIA_TOOLS_LIB_DIR/common.sh"
. "$MAIA_TOOLS_LIB_DIR/file-common.sh"
. "$MAIA_TOOLS_LIB_DIR/shell-common.sh"
. "$MAIA_TOOLS_LIB_DIR/exec-common.sh"

load_settings session

# parseparam's TSV representation escapes embedded newlines. Read this one
# script field directly. Command substitution strips trailing newlines, so add
# one back; Bash variables cannot contain NUL bytes, so reject those explicitly.
if ! script="$(jq -e -j '
    if type == "object"
       and (.script | type) == "string"
       and ((.script | contains("\u0000")) | not)
    then .script
    else error("script must be a string without NUL bytes")
    end
' <&3)"; then
    die "Missing or invalid script input."
fi
script+=$'\n'

if ! bash -n <<< "$script"; then
    die "Invalid shell script syntax."
fi

session_name="$(resolve_session_name)"
ws_path="$(resolve_workspace_path)"
if [[ -z "$ws_path" ]] ; then
    die "No workspace defined."
fi
ws_root="$(resolve_workspace_root)"
if ! cd "$ws_root"; then
    die "Cannot change to workspace root."
fi

# Only auto-approve simple command lines. Shell control operators and runtime
# expansions require review because the argv approval matcher cannot assess
# their effects as part of a script.
shell_line_is_simple() {
    local line="$1"
    local quote=""
    local index=0
    local char next_char

    while ((index < ${#line})); do
        char="${line:index:1}"
        if [[ -n "$quote" ]]; then
            if [[ "$char" == "$quote" ]]; then
                quote=""
            elif [[ "$quote" == '"' && ( "$char" == '$' || "$char" == '`' ) ]]; then
                return 1
            elif [[ "$char" == $'\\' ]] && ((index + 1 < ${#line})); then
                index=$((index + 1))
            fi
        elif [[ "$char" == "'" || "$char" == '"' ]]; then
            quote="$char"
        elif [[ "$char" == $'\\' ]]; then
            if ((index + 1 >= ${#line})); then
                return 1
            fi
            index=$((index + 1))
        else
            case "$char" in
                '$'|'`'|';'|'|'|'&'|'<'|'>'|'('|')'|'#')
                    return 1
                    ;;
            esac
        fi
        index=$((index + 1))
    done

    [[ -z "$quote" ]]
}

declare -a raw_command=() command=() approved_args=()
approval_decision=""
line_count=0
denied_count=0
all_allowed=true
approved_script=""

while IFS= read -r line || [[ -n "$line" ]]; do
    # Empty/whitespace-only lines and full-line comments do not participate in
    # the approval decision.
    if [[ "$line" =~ ^[[:space:]]*$ || "$line" =~ ^[[:blank:]]*# ]]; then
        approved_script+="$line"$'\n'
        continue
    fi

    line_count=$((line_count + 1))
    if ! shell_line_is_simple "$line"; then
        all_allowed=false
        continue
    fi

    command=()
    if ! exec_parse_and_expand_command_line command "$line" "$ws_root" ||
       ((${#command[@]} == 0)); then
        all_allowed=false
        continue
    fi

    command_name="${command[0]}"
    if [[ -z "$command_name" ]]; then
        all_allowed=false
        continue
    fi
    command_args=("${command[@]:1}")

    approved_args=()
    approval_decision=""
    if ! exec_approval_decision approval_decision approved_args "$command_name" "${command_args[@]}"; then
        die "The script's approval check could not be completed."
    fi

    case "$approval_decision" in
        allow)
            printf -v quoted '%q' "$command_name"
            approved_line="$quoted"
            for argument in "${approved_args[@]}"; do
                printf -v quoted '%q' "$argument"
                approved_line+=" $quoted"
            done
            approved_script+="$approved_line"$'\n'
            ;;
        propose)
            all_allowed=false
            ;;
        deny)
            denied_count=$((denied_count + 1))
            all_allowed=false
            ;;
    esac
done <<< "$script"

if ((line_count == 0)); then
    die "The script contains no commands."
fi

if ((denied_count == line_count)); then
    printf '[ERROR] All commands in the requested script are denied. No change was created.\n'
    exit 1
fi

if [[ "$all_allowed" == true ]]; then
    script_decision=allow
    requested_script="$approved_script"
else
    script_decision=propose
    requested_script="$script"
fi

ws_changes="${ws_path}/changes/${session_name}"
baseid="${ASSISTANT_BASEID}"
index="$(find_index "$ws_changes" "$baseid")"
id="${baseid}-${index}"
wpath="$(shell_file_name "$ws_changes" "$id")"
mkdir -p "$(dirname "$wpath")"
printf '%s' "$requested_script" > "$wpath"
write_meta "$ws_changes" "$baseid" "$index" "" "shell exec"

if [[ "$script_decision" == allow ]] ; then
    mv -- "$wpath" "$ws_changes/${id}-running.shell"
    mv -- "$ws_changes/${id}-pending.myl" "$ws_changes/${id}-running.myl"

    if bash -c "$requested_script"; then
        command_status=0
        final_state=finished
    else
        command_status=$?
        final_state=failed
    fi

    printf '%s\n' "$command_status" > "$ws_changes/${id}-running.exit_status"
    mv -- "$ws_changes/${id}-running.shell" "$ws_changes/${id}-${final_state}.shell"
    mv -- "$ws_changes/${id}-running.myl" "$ws_changes/${id}-${final_state}.myl"
    mv -- "$ws_changes/${id}-running.exit_status" "$ws_changes/${id}-${final_state}.exit_status"
    exit "$command_status"
fi
printf '[NOTICE] The requested script requires approval. It has not been run.\nChange ID: %s\nThe user must review and approve or skip this script before it can be run.\n' "$id"
exit 0
