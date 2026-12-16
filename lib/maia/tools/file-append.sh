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

load_settings session

declare -A param
parseparam

declare -A allowed

session_name="$(resolve_session_name)"
ws_path="$(resolve_workspace_path)"
if [[ -z "$ws_path" ]] ; then
    die "No workspace defined."
fi
ws_changes="${ws_path}/changes/${session_name}"

path="$(printf '%b' "${param[path]}")"
declare -a checked_paths=()
expand_file_pathspecs checked_paths strict --maximum 1 "$path"
path="${checked_paths[0]}"
policy="$(approval_file_decision append "$path")"
if [[ "$policy" == deny ]]; then
    printf '[NOTICE] The requested file append is denied.\n'
    exit 0
fi
baseid="${ASSISTANT_BASEID}"
index="$(find_index "$ws_changes" "$baseid")"
id="${baseid}-${index}"
wpath="$(write_file_name "$ws_changes" "$id")"
mkdir -p "$(dirname -- "$wpath")"

if [[ -e "$path" ]]; then
    cp -- "$path" "$wpath"
else
    : > "$wpath"
fi
if [[ -v "param[content]" ]] ; then
    printf "%b" "${param[content]}" >> "$wpath"
    contentstr="content parameter"
else
    cat >> "$wpath"
    contentstr="standard input"
fi

make_patch "$ws_changes" "$id" "$path"
pfile="$ws_changes/$id-pending.patch"
if [[ -e "$pfile" && ! -s "$pfile" ]] ; then
    rm -f "$pfile" "$wpath"
    clean_meta "$ws_changes" "$baseid" "$index"
    if [[ -e "$path" ]]; then
        printf '[NOTICE] No content was appended because the %s was empty. The existing file is unchanged; no change was created.\n' "$contentstr"
    else
        printf '[NOTICE] No content was appended because the %s was empty. The target file was not created; no change was recorded. Use file-write to create an empty file.\n' "$contentstr"
    fi
else
    write_meta "$ws_changes" "$baseid" "$index" "$path"
    if [[ "$policy" == allow ]]; then
        if ! "$MAIA_BIN" change apply "$id" >/dev/null 2>&1; then
            printf '[ERROR] The requested file change could not be applied. Check the file state before retrying.\nChange ID: %s\n' "$id" >&2
            exit 1
        fi
        printf '[NOTICE] The requested change has been applied. The change has been logged.\nChange ID: %s\n' "$id"
    else
        printf '[NOTICE] The requested file change requires approval. A pending change is ready for review.\nChange ID: %s\nReview the change and decide whether to apply or skip it.\n' "$id"
        trigger_event "post-change-create" "$id"
    fi
fi

if [[ -e "$path" ]]; then
    $MAIA_BIN file add "$path" > /dev/null 2>&1 || true
fi
exit 0
