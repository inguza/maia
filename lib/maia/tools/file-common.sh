#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

. "$MAIA_CORE_LIB_DIR/file-approval.sh"

# Return the higher of two access status values.
access_status()
{
    local first="$1" second="$2"
    if ((first > second)); then
        printf '%s' "$first"
    else
        printf '%s' "$second"
    fi
}

# Return:
#   0: allowed
#   1: outside the workspace
#   3: denied explicitly or because the path could not be resolved
# If multiple conditions apply, return the highest status.
validate_path()
{
    local path="$1" recursive="${2:-nonrecursive}"
    path="${path#./}"

    local basedir resolved status=0
    basedir="$(pwd -P)" || die "Fatal error."

    # Resolve existing symlinks, including symlinked parent directories of a
    # not-yet-created target, then ensure the result remains beneath the cwd.
    if resolved="$(realpath -m -- "$path" 2>/dev/null)"; then
        if [[ "$basedir" == "/" ]]; then
            case "$resolved" in
                /*)
                    path="${resolved#/}"
                    if [[ -z "$path" ]]; then
                        path="."
                    fi
                    ;;
                *)
                    printf '[ERROR] Path resolves outside the workspace: %s\n' "$path" >&2
                    status=$(access_status 1 "$status")
                    ;;
            esac
        else
            case "$resolved" in
                "$basedir")
                    path="."
                    ;;
                "$basedir"/*)
                    path="${resolved#"$basedir"/}"
                    ;;
                *)
                    printf '[ERROR] Path resolves outside the workspace: %s\n' "$path" >&2
                    status=$(access_status 1 "$status")
                    ;;
            esac
        fi
    else
        printf '[ERROR] Unable to resolve path: %s\n' "$path" >&2
        status=$(access_status 3 "$status")
    fi

    if [[ "$recursive" == recursive ]]; then
        if approval_file_path_may_reach_denied "$path"; then
            printf '[ERROR] Access to %s is denied.\n' "$path" >&2
            status=$(access_status 3 "$status")
        fi
    elif approval_file_path_is_denied "$path"; then
        printf '[ERROR] Access to %s is denied.\n' "$path" >&2
        status=$(access_status 3 "$status")
    fi
    return "$status"
}

# Expand one pathspec and check each resulting path using file-approval policy.
# Options such as --recursive, --minimum, --maximum, and --default-root are
# passed through to the shared approval helper. Nonrecursive checking is default.
expand_file_pathspec()
{
    local output_name="$1" mode="$2"
    shift 2
    local workspace_root
    workspace_root="$(resolve_workspace_root)"
    approval_file_expand_and_check_paths "$output_name" "$workspace_root" "$mode" "$@"
}

# Expand and check a list of pathspecs. Recursive checking is opt-in with
# --recursive; strict or filter handling remains the positional mode.
expand_file_pathspecs()
{
    local output_name="$1" mode="$2"
    shift 2
    local workspace_root
    workspace_root="$(resolve_workspace_root)"
    approval_file_expand_and_check_paths "$output_name" "$workspace_root" "$mode" "$@"
}

# Parse a JSON array of pathspecs, then expand and check its entries.
# Options: --recursive, --minimum <count>, --default-root <path>.
# A default root is checked only when the input array is empty; it is not
# appended to the returned paths, preserving the wrapped command's defaults.
# Usage: parse_file_pathspecs <output-array> <strict|filter> <json> [options]
parse_file_pathspecs()
{
    local output_name="$1" mode="$2" json="$3" minimum=1 maximum="" recursive=false default_root="" status
    shift 3
    while (($# > 0)); do
        case "$1" in
            --recursive)
                recursive=recursive
                shift
                ;;
            --minimum)
                minimum="$2"
                shift 2
                ;;
            --maximum)
                maximum="$2"
                shift 2
                ;;
            --default-root)
                default_root="$2"
                shift 2
                ;;
            --)
                shift
                break
                ;;
            *)
                break
                ;;
        esac
    done
    local workspace_root
    local -a input_paths=() expanded_paths=() check_options=(--minimum "$minimum")
    local -n output_paths="$output_name"
    if [[ -n "$json" ]]; then
        if ! mapfile_from_json input_paths "$json"; then
            printf '[ERROR] Pathspec JSON parse error.\n' >&2
            return 5
        fi
    fi

    if [[ -n "$maximum" ]]; then
        check_options+=(--maximum "$maximum")
    fi
    if [[ "$recursive" == true ]]; then
        check_options+=(--recursive)
    fi
    if [[ -n "$default_root" ]]; then
        check_options+=(--default-root "$default_root")
    fi
    workspace_root="$(resolve_workspace_root)"
    if approval_file_expand_and_check_paths expanded_paths "$workspace_root" "$mode" "${check_options[@]}" -- "${input_paths[@]}"; then
        output_paths+=("${expanded_paths[@]}")
        return 0
    else
        status=$?
    fi

    if ((status == 1)); then
        return 6
    fi
    return "$status"
}

find_unique_filename() {
    local n=1
    local prefix="$1"
    local ext="$2"
    while [[ -e "${prefix}${n}.$ext" ]] ; do
        ((n++))
    done
    printf '%s%s.%s' "$prefix" "$n" "$ext"
}

detect_mime() {
    local file="$1"
    local mime=""
    local hex=""

    if command -v file >/dev/null 2>&1; then
        mime=$(file --brief --mime-type -- "$file" 2>/dev/null) || mime=""
	# We do not use strip_cr here because the mime type is not that long
        mime=${mime//$'\r'/}
        mime=${mime//$'\n'/}
    fi

    if [[ -z "$mime" ]] && command -v od >/dev/null 2>&1; then
        hex=$(od -An -N12 -tx1 "$file" 2>/dev/null | tr -d ' \n') || hex=""

        if [[ "$hex" =~ ^89504e470d0a1a0a ]]; then
            mime="image/png"
        elif [[ "$hex" =~ ^ffd8ff ]]; then
            mime="image/jpeg"
        elif [[ "$hex" =~ ^474946383761 || "$hex" =~ ^474946383961 ]]; then
            mime="image/gif"
        elif [[ "$hex" =~ ^52494646........57454250 ]]; then
            mime="image/webp"
        elif [[ "$hex" =~ ^255044462d ]]; then
            mime="application/pdf"
        elif [[ "$hex" =~ ^1f8b ]]; then
            mime="application/gzip"
        else
            mime="application/octet-stream"
        fi
    fi

    [[ -n "$mime" ]] || mime="application/octet-stream"
    printf '%s' "$mime"
}

find_index() {
    local change_dir="$1"
    local baseid="$2"
    local index=1
    # Match any file with this pattern
    # TODO: This has a race condition between check and touch
    while compgen -G "$change_dir/${baseid}-${index}-*.myl" > /dev/null; do
        ((index++))
    done
    mkdir -p "$change_dir"
    touch "$change_dir/${baseid}-${index}-pending.myl"
    echo "$index"
}

write_file_name() {
    local change_dir="$1"
    local id="$2"
    printf '%s' "$change_dir/${id}-pending.file"
}

action_file_name() {
    local change_dir="$1"
    local id="$2"
    printf '%s' "$change_dir/${id}-pending.action"
}

shell_file_name() {
    local change_dir="$1"
    local id="$2"
    printf '%s' "$change_dir/${id}-pending.shell"
}

change_file_name() {
    local change_dir="$1"
    local id="$2"
    printf '%s' "$change_dir/${id}-pending.change"
}

txt_file_name() {
    local change_dir="$1"
    local id="$2"
    printf '%s' "$change_dir/${id}-pending.txt"
}

patch_file_name() {
    local change_dir="$1"
    local id="$2"
    printf '%s' "$change_dir/${id}-pending.patch"
}

make_patch() {
    local change_dir="$1"
    local id="$2"
    local fname="$3"
    local wname="$change_dir/${id}-pending.file"
    local fpatch="$change_dir/${id}-pending.patch"
    local slbl="a/$fname"
    local src="$fname"
    if [[ ! -e "$fname" ]] ; then
	slbl="/dev/null"
	src="/dev/null"
    fi
    #echo "diff -u --label $slbl --label b/$fname \"$src\" \"$wname\" 2>/dev/null > \"$fpatch\""
    diff -u --label $slbl --label b/$fname "$src" "$wname" 2>/dev/null > "$fpatch" || true
}

clean_meta() {
    local change_dir="$1"
    local baseid="$2"
    local index="$3"
    local file="$change_dir/${baseid}-${index}-pending.myl"
    if [[ -e "$file" && ! -s "$file" ]] ; then
	# If it exists and is not larger than zero (meaning zero) remove it
	rm -f "$file"
    fi
}

write_meta() {
    local change_dir="$1"
    local baseid="$2"
    local index="$3"
    local fname="$4"
    local type=""
    if [[ -e "$change_dir/${baseid}-${index}-pending.patch" ]] ; then
	type="patch"
    elif [[ -e "$change_dir/${baseid}-${index}-pending.txt" ]] ; then
	type="manual"
    elif [[ -e "$change_dir/${baseid}-${index}-pending.shell" ]] ; then
	type="shell"
    elif [[ -e "$change_dir/${baseid}-${index}-pending.action" ]] ; then
	type="action"
    elif [[ -e "$change_dir/${baseid}-${index}-pending.file" ]] ; then
	type="file"
    elif [[ -e "$change_dir/${baseid}-${index}-pending.snippet" ]] ; then
	type="snippet"
    elif [[ -e "$change_dir/${baseid}-${index}-pending.diff" ]] ; then
	type="diff"
    elif [[ -e "$change_dir/${baseid}-${index}-pending.change" ]] ; then
	type="change"
    fi
    local source="none"
    if [[ -n "${TOOL_CALL_ID}" ]] ; then
	source="${TOOL_CALL_ID}"
    fi

    # Write directly in myl format. Easy enough.
    printf 'type: %s\nfilename: %s\nsource: %s\n' \
	   "$type" "$fname" "$source" > \
       "$change_dir/${baseid}-${index}-pending.myl"
    if [[ ! -e "$change_dir/${baseid}-+-pending.myl" ]] ; then
	printf 'type: set\n' > "$change_dir/${baseid}-+-pending.myl"
    fi
}

