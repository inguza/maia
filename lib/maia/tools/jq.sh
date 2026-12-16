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

declare -a arguments=()
parsearguments

declare -a usearguments=()
JQ_DATA_FILES_SEEN=false
JQ_ALLOWED_DATA_FILES=0
JQ_DATA_FILES_FILTERED=false

expand_pattern() {
    local output_name="$1" mode="$2" pattern="$3"
    expand_file_pathspec "$output_name" "$mode" "$pattern"
}

check_arguments() {
    local filter_seen=false
    while [[ $# -gt 0 ]]; do
	local arg="$1"
	shift
	case "$arg" in
	    --slurp|-s|--stream|--tab|--sort-keys|-S|-r|--raw-output|-e|--raw-input|-R|--null-input|-n|-c|--compact-output)
		usearguments+=("$arg")
		;;
	    -f)
		usearguments+=("$arg")
		local file="$1"
                local -a expanded_filter=()
                expand_file_pathspec expanded_filter strict "$file"
		shift
                ((${#expanded_filter[@]} == 1)) || die "The jq filter file must resolve to exactly one path."
		usearguments+=("${expanded_filter[0]}")
		filter_seen=true
		;;
	    --arg|--argjson)
		usearguments+=("$arg")
		local name="$1"
		shift
		usearguments+=("$name")
		local val="$1"
		shift
		usearguments+=("$val")
		;;
	    --slurpfile|--argfile)
		usearguments+=("$arg")
		local name="$1"
		shift
		usearguments+=("$name")
		local file="$1"
                local -a expanded_data=()
                expand_file_pathspec expanded_data strict "$file"
		shift
                ((${#expanded_data[@]} == 1)) || die "The jq data file must resolve to exactly one path."
		usearguments+=("${expanded_data[0]}")
		;;
	    --args|--jsonargs)
		usearguments+=("$arg")
		usearguments+=("$@")
		break
		;;
	    *)
		if [[ "$filter_seen" == false ]] ; then
		    filter_seen=true
		    usearguments+=("$arg")
		else
		    # Treat as independent data-file inputs; exclude denied matches.
                    local -a matches=()
                    JQ_DATA_FILES_SEEN=true
                    if expand_pattern matches filter "$arg"; then
                        :
                    else
                        pathspec_status=$?
                        if ((pathspec_status == 1)); then
                            JQ_DATA_FILES_FILTERED=true
                        else
                            return "$pathspec_status"
                        fi
                    fi
                    JQ_ALLOWED_DATA_FILES=$((JQ_ALLOWED_DATA_FILES + ${#matches[@]}))
                    usearguments+=("${matches[@]}")
		fi
		;;
	esac
    done    
}

check_arguments "${arguments[@]}"

if [[ "$JQ_DATA_FILES_SEEN" == true && "$JQ_DATA_FILES_FILTERED" == true ]] && ((JQ_ALLOWED_DATA_FILES == 0)); then
    printf '[ERROR] All requested jq input files were excluded by file access policy.\n' >&2
    exit 6
fi

jq "${usearguments[@]}"
