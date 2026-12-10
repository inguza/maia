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

declare -A param
parseparam

if [[ ! -v "param[ids]" ]]; then
    die "Missing 'ids' parameter"
fi

declare -a ids=()
if ! mapfile_from_json ids "${param[ids]}" ; then
    die "ids parse error."
fi

history_file="$(resolve_history_meta)"
ensure_history_exists "$history_file"
jq \
    --argjson ids "${param[ids]}" \
    '
    . as $history
    | $ids
    | map(
        . as $prune_id
        | ($prune_id | split("-")) as $parts
        | $history.entries[]
        | select(
            .timestamp == $parts[0]
            and .id == $parts[1]
        )
        | .backup as $backup
        | {
            role: .role,
            content: $backup.content,
            tool_calls: $backup.tool_calls
        }
    )
    ' "$history_file"
