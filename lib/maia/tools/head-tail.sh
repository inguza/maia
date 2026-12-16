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

command="$1"
shift

declare -A allowed

for arg in "$@"; do
    allowed["$arg"]=1
done

declare -a args
lines="${param[lines]:-}"
if [[ -n "$lines" && "$lines" =~ ^[0-9]+$ ]] ; then
    args+=(-n $lines)
fi

declare -a paths=()
parse_file_pathspecs paths filter "${param[filespecs]:-}"

$command "${args[@]}" "${paths[@]}"
