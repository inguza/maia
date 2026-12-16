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

command="sed"

declare -A allowed
for arg in "$@"; do
    allowed["$arg"]=1
done

declare -a arguments=()
parsearguments

declare -a args
for argument in "${arguments[@]}"; do
    if ! is_allowed_argument "$argument"; then
        echo "[ERROR] Argument '$argument' is not allowed for '$command': $argument" >&2
	exit 2
    fi
    args+=("$argument")
done

declare -a paths=()
if [[ "${TOOL_NAME:-}" == util-sed-inline ]]; then
    parse_file_pathspecs paths strict "${param[filespecs]}"
else
    parse_file_pathspecs paths filter "${param[filespecs]}"
fi
script="$(printf '%b' "${param[script]}")"

# Disable glob expansion
$command --sandbox "${args[@]}" -e "$script" "${paths[@]}"
