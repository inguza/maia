#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

# Append a JSON array of unindexed entries to a prepared version-1 history.
# The jq filter allocates permanent indexes while updating entries and counters
# in the same document; exclusive_json_modify serializes and commits the update.
history_append_entries() {
    local history_file="$1"
    shift
    local entries_file status=0

    entries_file="$(mktemp)" || return 1
    if ! jq -n "$@" > "$entries_file"; then
        rm -f -- "$entries_file"
        return 1
    fi

    exclusive_json_modify "$history_file" \
        --slurpfile new_entries "$entries_file" \
        -f "$MAIA_CORE_LIB_DIR/history-append-v1.jq" || status=$?

    rm -f -- "$entries_file"
    return "$status"
}
