#!/bin/bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

. "$MAIA_CORE_LIB_DIR/common.sh"
. "$MAIA_TOOLS_LIB_DIR/common.sh"
. "$MAIA_TOOLS_LIB_DIR/file-common.sh"
. "$MAIA_TOOLS_LIB_DIR/shell-common.sh"
. "$MAIA_TOOLS_LIB_DIR/exec-common.sh"

load_settings session

declare -A param
parseparam

command_line="${param[command]-}"
declare -a command=()

session_name="$(resolve_session_name)"
ws_path="$(resolve_workspace_path)"
if [[ -z "$ws_path" ]]; then
    die "No workspace defined."
fi
ws_root="$(resolve_workspace_root)"
if ! exec_parse_and_expand_command_line command "$command_line" "$ws_root"; then
    die "Invalid command line or workspace path."
fi
if ((${#command[@]} == 0)); then
    die "The command line must not be empty."
fi

command_name="${command[0]}"
if [[ -z "$command_name" ]]; then
    die "Command name must not be empty."
fi
command_args=("${command[@]:1}")

if ! cd "$ws_root"; then
    die "Cannot change to workspace root."
fi

approval_decision=""
declare -a approved_args=()
if ! exec_approval_decision approval_decision approved_args "$command_name" "${command_args[@]}"; then
    die "The command was not run because the approval check could not be completed."
fi
case "$approval_decision" in
    allow)
        log_args=("${approved_args[@]}")
        ;;
    deny)
        printf '[ERROR] Execution denied.\n'
        exit 1
        ;;
    propose)
        log_args=("${command_args[@]}")
        ;;
esac

# Record the exact argv that will run, or the requested argv for review.
requested_command=""
printf -v quoted '%q' "$command_name"
requested_command="$quoted"
for argument in "${log_args[@]}"; do
    printf -v quoted '%q' "$argument"
    requested_command+=" $quoted"
done

ws_changes="${ws_path}/changes/${session_name}"
baseid="${ASSISTANT_BASEID}"
index="$(find_index "$ws_changes" "$baseid")"
id="${baseid}-${index}"
wpath="$(shell_file_name "$ws_changes" "$id")"
mkdir -p "$(dirname "$wpath")"
printf '%s\n' "$requested_command" > "$wpath"
write_meta "$ws_changes" "$baseid" "$index" "" "shell exec"

if [[ "$approval_decision" == allow ]] ; then
    # TODO: Implement a command we can use it to run it, print the output
    # and return the exit code properly.
    mv -- "$wpath" "$ws_changes/${id}-running.shell"
    mv -- "$ws_changes/${id}-pending.myl" "$ws_changes/${id}-running.myl"

    if "$command_name" "${approved_args[@]}"; then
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
printf '%b' "[NOTICE] The requested command requires user approval. It has not been run.\nChange ID: $id\nThe user must review and approve or skip this command before it can be run.\n"
exit 0
