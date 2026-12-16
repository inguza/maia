#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

. "$MAIA_CORE_LIB_DIR/fast.sh"

parseparam() {
    local output status=0

    if ! output=$(
        jq -r '
            to_entries[]
            | [
                .key,
                (if (.value | type) == "string"
                 then .value
                 else (.value | tojson)
                 end)
              ]
            | @tsv
        ' <&3
    ); then
        status=$?
        printf '[ERROR] Argument parsing error\n' >&2
        exit "$status"
    fi

    # It will loop at least once so we need to check against empty key
    while IFS=$'\t' read -r key value; do
	[[ -n "$key" ]] || continue
        param["$key"]="$(strip_cr "$value")"
    done <<< "$output"
}

parsearguments() {
    arguments=()

    if [[ -n "${param[arguments]:-}" ]]; then
	if ! mapfile_from_json arguments "${param[arguments]}" ; then
            printf '[ERROR] Argument parsing error\n' >&2
            exit 1
        fi
    fi
}

# Check an argument against the global associative array `allowed`.
# In addition to exact matches, accept bundles of short options when every
# individual option in the bundle is allowed (for example, -iax as -i -a -x).
is_allowed_argument() {
    local argument="$1"
    local option
    local i

    if [[ -v allowed["$argument"] ]]; then
        return 0
    fi

    # Only split single-dash bundles; long options must match exactly.
    if [[ "$argument" != -?* || "$argument" == --* ]]; then
        return 1
    fi

    for ((i = 1; i < ${#argument}; i++)); do
        option="-${argument:i:1}"
        if [[ ! -v allowed["$option"] ]]; then
            return 1
        fi
    done

    return 0
}

prune_tool_call_arguments() {
    local history_file="$(resolve_history_meta)"
    ensure_history_exists "$history_file"
    if [[ -s "$history_file" ]] ; then
	exclusive_json_modify "$history_file" \
	    --arg source "$TOOL_CALL_ID" \
	    -f "$MAIA_HOOKS_LIB_DIR/prune-tool-call-args.jq"
    fi
}


