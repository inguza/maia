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

command="grep"

declare -A allowed
for arg in "$@"; do
    allowed["$arg"]=1
done

declare -a arguments=()
parsearguments

declare -a args=(-E)
recursive=false
for argument in "${arguments[@]}"; do
    if ! is_allowed_argument "$argument"; then
        echo "[ERROR] Argument '$argument' is not allowed for '$command': $argument" >&2
	exit 2
    fi
    if [[ "$argument" =~ ^-[^-]*[Rr] ]]; then
        recursive=true
    fi
    args+=("$argument")
done

pathspecs_json="${param[pathspecs]:-[]}"
declare -a paths=() path_check_options=(--minimum 1)
if [[ "$recursive" == true ]]; then
    path_check_options+=(--recursive --default-root .)
fi
parse_file_pathspecs paths filter "$pathspecs_json" "${path_check_options[@]}"
searchpattern="$(printf '%b' "${param[searchpattern]}")"

before="${param["before-context"]:-}"
if [[ -n "$before" && "$before" =~ ^[0-9]+$ ]] ; then
    args+=(-B $before)
fi
after="${param["after-context"]:-}"
if [[ -n "$after" && "$after" =~ ^[0-9]+$ ]] ; then
    args+=(-A $after)
fi

# Disable glob expansion
$command "${args[@]}" "$searchpattern" "${paths[@]}"
