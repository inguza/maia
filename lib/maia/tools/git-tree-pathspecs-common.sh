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

subcmd="$1"
command="git $subcmd"
shift

for arg in "$@"; do
    allowed["$arg"]=1
done

declare -a args
declare -a arguments=()
parsearguments

for argument in "${arguments[@]}"; do
    if ! is_allowed_argument "$argument"; then
        echo "[ERROR] Argument '$argument' is not allowed for '$command': $argument" >&2
	exit 2
    fi
    args+=("$argument")
done

treeish="${param[tree-ish]}"
pathspecs_json="${param[pathspecs]:-[]}"
declare -a paths=() path_check_options=(--minimum 1 --recursive --default-root .)
if [[ "$subcmd" == diff ]]; then
    parse_file_pathspecs paths filter "$pathspecs_json" "${path_check_options[@]}"
else
    parse_file_pathspecs paths strict "$pathspecs_json" "${path_check_options[@]}"
fi

declare -a reset_args=("${args[@]}")
if [[ -n "$tree-ish" ]] ; then
    reset_args+=("$tree-ish")
fi
if [[ ${#paths[@]} -gt 0 ]] ; then
    reset_args+=("--" "${paths[@]}")
fi

git "$subcmd" "${reset_args[@]}"
