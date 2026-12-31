#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#
change_usage() {
    cat <<'EOF'
USAGE

  maia change <command> [options] [ID…]

Manage change suggestions and their application.

COMMANDS

  list|ls [list options ...]
    List change suggestions, grouped by base ID.

    List options are:
     --pending
     --applied
     --skipped
     --reverted
     --finished
     --failed
     --running
     --done
     --all
     --sub, --subs
     --all-sessions

  show [--raw] [<ID>]
    Display metadata and change suggestions.

  edit [--assign-path <path>] [<ID> [<ID>...]]
    Edit change metadata, optionally reassign path.

  apply [--dry-run] [--keep-history] [--update-history] [<ID> [<ID>...]]
    Apply changes (patch files) for a change set.

  revert [<ID> [<ID>...]]
    Revert changes (patch files) for a change set.

  run [<ID> [<ID>...]]
    Apply cahges by running the shell commands.

  do [<ID> [<ID>...]]
    Do the proposed actions.

  save <filename> <ID>

  applied [--update-history] [<ID> [<ID>...]]
    Mark a change status as applied.

  pending [--update-history] [<ID> [<ID>...]]
    Mark a change status as pending.

  skipped [--update-history] [<ID> [<ID>...]]
    Mark a change status as skipped.

  running [--update-history] [<ID> [<ID>...]]
    Mark a change status as running.

  finished [--update-history] [<ID> [<ID>...]]
    Mark a change status as finished.

  failed [--update-history] [<ID> [<ID>...]]
    Mark a change status as failed.

  delete [<ID> [<ID>...]]
    Delete change artifacts.

OPTIONS COMMON TO APPLY/APPLIED/SKIP:

  --update-history
    Rewrite history when a set becomes done or skipped.

  --keep-history
    Retain history when a set becomes done or skipped.

  --dry-run
    (apply) Do not write changes.

  --session <NAME>
    Work on session NAME

OPTIONS

  -h, --help
    Show this message.

EXAMPLES

    maia change list --pending
      List all pending changes.

    maia change apply 20250513T142512Z-abcd1234
      Apply specified change set.

    maia change edit --assign-path src/ 20250513T142512Z-abcd1234
      Edit change metadata and reassign path.

NOTES

  Changes represent suggestions for patching files and can be applied or skipped.

  When the ID argument is omitted for these commands, the last 'set' change ID is used by default.
EOF
    exit 0
}

prune_history() {
    local idbase=$1      # e.g. 20250513T142512Z-abcd1234
    local action=$2      # "done" or "skipped"

    info "Pruning history for $idbase ($action)"

    # Map action to state suffix used in filenames
    local state_suffix=""
    case "$action" in
        apply)   state_suffix="applied" ;;
        applied) state_suffix="applied" ;;
        skip)    state_suffix="skipped" ;;
        skipped) state_suffix="skipped" ;;
        pending) state_suffix="pending" ;;
        "done")    state_suffix="done" ;;
        *)       state_suffix="$action" ;;  # fallback
    esac

    # Locate root metadata file
    local root_meta="$changes_dir/$session/${idbase}-+-${state_suffix}.myl"
    if [[ ! -f "$root_meta" ]]; then
        notice "Root metadata file $root_meta not found; skipping history pruning for change $idbase"
        return
    fi

    # Resolve history file for that session
    local history_file="$(resolve_history_meta "$session")"
    if [[ ! -f "$history_file" ]]; then
        notice "History file for session '$session' does not exist; skipping pruning"
        return
    fi
    # A little odd to ensure after we have checked that it exists, it is intentional since ensure
    # may convert to newer format.
    ensure_history_exists "$history_file"

    # split idbase into timestamp and sha
    local ts="${idbase%%-*}"    # “2025-05-14T09:02:56”
    local id="${idbase#*-}"    # “1ed80fc4”

    # 1) Load the original <idbase>.txt
    local instructions_file="$changes_dir/$session/${idbase}.txt"
    if [[ ! -f "$instructions_file" ]]; then
	# We do not log since this is the normal case for file-* tools
	return
    fi
    local instructions=$(read_file "$instructions_file")

    # 2) Append the status line
    if [[ "$action" == "done" || "$action" == "applied" ]]; then
        instructions+="

The above has been considered and the history is pruned."
    else
        instructions+="

The above has been skipped and the history is pruned."
    fi

    # 3) Rewrite the history entry's content
    #    We match by timestamp+shaid prefix == idbase
    exclusive_json_modify "$history_file" \
	--arg ts "$ts" \
	--arg id "$id" \
	--arg newContent "$instructions" \
	'.entries |= map(
          if (.timestamp == $ts and .id == $id)
          then .content = $newContent
          else .
          end
        )'
}

# get_last_set_change_id
# Scans the changes directory and returns the last change ID of type 'set'
# (determined by presence of '+' in the filename) sorted lexically.
# Returns empty string if none found.
find_last_set_change_id() {
    local session="$1"
    shopt -s nullglob
    local last_id=""
    local files=( "$changes_dir"/$session/*-+-*.myl )
    if (( ${#files[@]} == 0 )); then
        echo ""
        return
    fi
    # Extract IDs by stripping directory and trailing '-+.myl'
    local ids=()
    local f
    for f in "${files[@]}"; do
        local fname=$(basename -- "$f")
        local id="${fname%-+-*.myl}"
        ids+=( "$id" )
    done
    # Sort lexically and pick last
    local -a sorted=()
    IFS=$'\n' sorted=($(sort <<<"${ids[*]}"))
    unset IFS
    last_id="${sorted[-1]}"
    echo "$last_id"
}

# Pre-check: record if any sub-entry was previously pending
pre_check() {
    local session="$1"
    local base="$2"
    local pending=false

    # Make sure unmatched globs vanish
    shopt -s nullglob

    # Look at numbered sub-entries only; the -+-*.myl file is the set metadata.
    local f
    for f in "$changes_dir/$session/${base}-"[0-9]*".myl"; do
	[[ -f "$f" ]] || continue
	if [[ "$(get_status "$f")" == "pending" ]]; then
	    pending=true
	    break
	fi
    done

    PREVIOUSLY_PENDING=$pending
}

# State commands do not execute the proposed action; they only rename artifacts.
# Each change type supports a specific set of states.
change_state_allowed_for_type() {
    local type="$1"
    local state="$2"
    case "$type" in
        patch|manual|file|snippet|diff)
            case "$state" in
                pending|applied|skipped|failed|reverted)
                    return 0
                    ;;
            esac
            ;;
        shell|action)
            case "$state" in
                pending|running|finished|failed|skipped)
                    return 0
                    ;;
            esac
            ;;
    esac
    return 1
}

# Calculate the set state from its children. Empty sets and sets whose
# children are all skipped are skipped; any unresolved or unknown child state
# leaves the set pending. Otherwise the set is done.
post_check() {
    local session="$1"
    local base="$2"
    local report_still="${3:-false}"
    local desired=done
    local has_children=false
    local all_skipped=true
    shopt -s nullglob
    local f
    for f in "$changes_dir/$session/${base}-"[0-9]*".myl"; do
        [[ -f "$f" ]] || continue
        has_children=true
        local status="$(get_status "$f")"
        if [[ "$status" != skipped ]]; then
            all_skipped=false
        fi
        case "$status" in
            applied|finished|skipped)
                :
                ;;
            *)
                desired=pending
                ;;
        esac
    done
    if [[ "$has_children" == false ]]; then
        desired=skipped
        warn "Change set $base has no sub-changes; treating it as skipped."
    elif [[ "$all_skipped" == true ]]; then
        desired=skipped
    fi

    local setmeta="$(match_single_file "$changes_dir/$session/${base}-+-" ".myl")"
    [[ -n "$setmeta" ]] || return 0
    local old="$(get_status "$setmeta")"
    if [[ "$old" != "$desired" ]]; then
        change_state_for_meta "$desired" "$setmeta"
        if [[ "$UPDATE_HISTORY" == true ]]; then
            if [[ "$desired" == done ]]; then
                prune_history "$base" done
            elif [[ "$desired" == skipped ]]; then
                prune_history "$base" skipped
            fi
        fi
    elif [[ "$report_still" == true ]]; then
        notice "$base still $desired"
    fi
}

# State requests on a set are attempted independently on each compatible child.
# The set itself is always recalculated from the resulting child states.
set_change_state() {
    local session="$1"
    local base="$2"
    local state="$3"
    local -a subs=()
    local f
    shopt -s nullglob
    subs=( "$changes_dir/$session/${base}-"[0-9]*".myl" )
    for f in "${subs[@]}"; do
        local type="$(myl_get "$f" type)"
        if change_state_allowed_for_type "$type" "$state"; then
            change_state_for_meta "$state" "$f"
        fi
    done
    post_check "$session" "$base" true
}

run_one_change() {
    local session="$1"
    local metaf="$2"
    local workspace_root="$3"
    local id="$(basename -- "${metaf%.myl}")"
    id="${id%-*}"
    local type="$(myl_get "$metaf" type)"
    if [[ "$(get_status "$metaf")" != pending ]] ; then
        notice "Skipping change '$id' since it is not 'pending'"
        return 1
    fi
    if [[ "$type" != shell && "$type" != action ]] ; then
        return 2
    fi
    local shellfile="$changes_dir/$session/$id-pending.$type"
    if [[ ! -f "$shellfile" ]] ; then
        warn "Skipping change '$id' since it is missing its command file."
        return 1
    fi
    change_state_for_meta running --quiet "$metaf"
    shellfile="$changes_dir/$session/$id-running.$type"
    local outputfile="$changes_dir/$session/$id-running.output"
    if ! cd "$workspace_root" ; then
        metaf="$(match_single_file "$changes_dir/$session/$id-running" ".myl")"
        if [[ -n "$metaf" ]] ; then
            change_state_for_meta failed "$metaf"
        fi
        return 1
    fi
    (
        if [[ -n "${MAIA_BIN:-}" ]]; then
            export PATH="$(dirname -- "$MAIA_BIN"):$PATH"
        fi
        export PS1='$ '
        export PS2='> '
        bash --noprofile --norc -i < "$shellfile" > "$outputfile" 2>&1
    )
    local exit_status=$?
    if [[ "$(tail -n 1 "$outputfile")" == '$ exit' ]] ; then
        sed -i '$d' "$outputfile"
    fi
    echo "$exit_status" > "$changes_dir/$session/$id-running.exit_status"
    if [[ "$exit_status" == 0 ]] ; then
        metaf="$(match_single_file "$changes_dir/$session/$id-running" ".myl")"
        change_state_for_meta finished "$metaf"
        return 0
    fi
    metaf="$(match_single_file "$changes_dir/$session/$id-running" ".myl")"
    change_state_for_meta failed "$metaf"
    return 1
}

change_list() {
    local session="$1"
    shift
    # 1) Parse status and session filters.
    local -a status_filters=()
    local all_states=false
    local filter_subs=false
    local session_filter="$session"
    local print_sessname=0
    while [[ "$1" =~ ^-- ]]; do
        case "$1" in
            --pending|--applied|--skipped|--finished|--failed|--running|--done)
                status_filters+=("${1#--}")
                shift
                ;;
            --all)
                all_states=true
                shift
                ;;
            --sub|--subs)
                filter_subs=true
                shift
                ;;
            --all-sessions)
                session_filter="*"
                print_sessname=1
                shift
                ;;
            *)
                die "Unknown option: $1"
                ;;
        esac
    done
    local status_filter
    if [[ "$all_states" == true ]]; then
        status_filter="*"
    elif ((${#status_filters[@]} == 0)); then
        status_filter="@(pending|running|failed)"
    else
        status_filter="@($(IFS='|'; printf '%s' "${status_filters[*]}"))"
    fi

    # 2) bail if no directory
    if [[ ! -d "$changes_dir" ]]; then
	notice "No changes found"
	return
    fi

    # 3) collect only the top-level change IDs (no "-n" suffix)
    shopt -s nullglob
    # 4) print a single header
    printf '  %-30s %-10s %-10s %s\n' "ID" "TYPE" "STATUS" "FILENAME"
    # 5) for each base, print its status and then its sub-entries
    LC_COLLATE=C
    local scdir
    for scdir in "$changes_dir"/${session_filter}; do
	local scname=$(basename $scdir)
	local scprinted=0
	# We do not need to check that $scdir is a directory, because this
	# for look will do that anyway
	shopt -s extglob
	local file
	for file in "$scdir"/*-${status_filter}.myl; do
            if [[ "$file" != *-+-*.myl ]]; then
                local child_fname="$(basename -- "$file")"
                local child_base="${child_fname%.myl}"
                local child_id="${child_base%-*}"
                local parent_id="${child_id%-[0-9]*}"
                local parent_set_file="$(match_single_file "$scdir/$parent_id-+-" ".myl")"
                if [[ -n "$parent_set_file" ]]; then
                    local parent_status="$(get_status "$parent_set_file")"
                    if [[ "$parent_status" == $status_filter ]]; then
                        continue
                    fi
                fi
            fi
	    if [[ $scprinted -eq 0 ]] ; then
		if [[ $print_sessname -eq 1 ]] ; then
		    printf '%s:\n' "$scname"
		    scprinted=1
		fi
	    fi
	    local fname="$(basename -- "$file")"
	    local base="${fname%.myl}"                # => "...-+-pending" or "...-0-pending"
	    local status="$(get_status "$file")"
	    # 3) Extract the “index” field (either "+" or a digit)
	    local tmp="${base%-*}"                     # => "...-+-" or "...-0"
	    local index="${tmp##*-}"                   # => "+" or "0"
	    # 4) Compute filebase = everything up to (and including) the index
	    local filebase="$tmp"                      # => "2025-05-17T19:10:54-81610843-+"
            #    or "…-81610843-0"
	    local type="$(myl_get "$file" 'type')"
	    local filename="$(myl_get "$file" 'filename')"
	    # 5) Compute id: drop the “-+” for a set file, keep “-0” for numbered
	    if [[ "$index" == "+" ]]; then
		# remove the trailing “-+”
		local id="${filebase%-+}"                # => "2025-05-17T19:10:54-81610843"
		printf '  %-30s %-10s %-10s %s\n' \
		    "$id" "set" "$status" ""
                local subfile
                for subfile in "$scdir/$id-"[0-9]*.myl; do
                    [[ -f "$subfile" ]] || continue
                    local subfname="$(basename -- "$subfile")"
                    local subbase="${subfname%.myl}"
                    local subid="${subbase%-*}"
                    local substatus="$(get_status "$subfile")"
                    if [[ "$filter_subs" == true && ! "$substatus" == $status_filter ]]; then
                        continue
                    fi
                    local subtype="$(myl_get "$subfile" 'type')"
                    local subfilename="$(myl_get "$subfile" 'filename')"
                    printf '   %-29s %-10s %-10s %s\n' \
                        " $subid" "$subtype" "$substatus" "$subfilename"
                done
	    else
		# keep the trailing “-0” (or any digit)
		local id="$filebase"                     # => "…-81610843-0"
		printf '   %-29s %-10s %-10s %s\n' \
		    " $id" "$type" "$status" "$filename"
	    fi
	done
    done
}

get_status() {
    local file="$1"
    local fname="$(basename -- "$file")"      # strip directory
    local base="${fname%.*}"                  # remove extension
    local status="${base##*-}"                # take text after last “-”
    echo "$status"
}

# Display change metadata together with the state encoded in its filename.
# The state is deliberately not stored in the metadata file, so include it
# explicitly when presenting a change to the user.
show_change_metadata() {
    local file="$1"
    printf "State: %s\n" "$(get_status "$file")"
    myl_pretty "$file"
}

add_file_to_session_filesets() {
    local file="$1"
    local session="$2"
    local ws_name=$(resolve_session_workspace "$session")
    local expanded_filesets=$(get_session_expanded_filesets "$session")
    local -a sess_fs=()
    read -ra sess_fs <<< "$expanded_filesets"
    local workspace_root="$(resolve_workspace_root "$ws_name")"
    local ws_root=$(resolve_workspace_path "$ws_name")
    local -a checked_files=()
    if ! approval_file_expand_and_check_paths checked_files "$workspace_root" strict "$file"; then
        warn "Fileset entry '$file' was not added because it is not permitted."
        return
    fi
    local file_path
    for file_path in "${checked_files[@]}"; do
        if [[ ! -e "$workspace_root/$file_path" ]] ; then
	    warn "File $file_path does not exist in workspace $ws_name."
	    continue
        fi
        local fsname
        for fsname in "${sess_fs[@]}"; do
	    local fs="$ws_root/${fsname}.fileset"
	    if [[ ! -e "$fs" ]] ; then
	        warn "Fileset '$fs' does not exist in worspace '$ws_name'."
	        continue
	    fi
	    if [[ ! -w "$fs" ]] ; then
	        warn "Fileset '$fs' read-only, skipping."
	        continue
	    fi
	    add_file_to_fileset_file "$file_path" "$fs"
        done
    done
}

maia_empty_file_patch_path() {
    local line=""
    if ! IFS= read -r line < "$1" && [[ -z "$line" ]]; then
        return 1
    fi
    if [[ "$line" == "MAIA-EMPTY-FILE: "* ]]; then
        printf '%s' "${line#MAIA-EMPTY-FILE: }"
        return 0
    fi
    return 1
}

apply_patch() {
    local revert=false
    if [[ "$1" == "-R" ]] ; then
	revert=true
	shift
    fi
    local workspace_root="$1"
    shift
    pushd "$workspace_root" >/dev/null || die "Cannot cd to workspace root"
    local pf
    local empty_path
    local state
    local pid
    for pf in "$@"; do
        if [[ "$revert" == true ]]; then
            state=applied
        else
            state="$(get_status "$pf")"
        fi
        pid="$(basename -- "$pf" "-$state.patch")"
        if empty_path="$(maia_empty_file_patch_path "$pf")"; then
            case "$empty_path" in
                ""|/*|~*|..|../*|*/../*|*/..)
                    die "Invalid empty-file patch target '$empty_path'."
                    ;;
            esac
            if [[ "$revert" == true ]]; then
                if [[ ! -f "$empty_path" || -L "$empty_path" || -s "$empty_path" ]]; then
                    die "Cannot revert empty-file change: '$empty_path' is missing or no longer empty."
                fi
            elif [[ -e "$empty_path" || -L "$empty_path" ]]; then
                die "Cannot apply empty-file change: '$empty_path' already exists."
            fi
            continue
        fi
        if [[ "$revert" == false ]] ; then
            patch --dry-run -p1 < "$pf" || die "Dry-run failed on $pid"
        else
            patch -R --dry-run -p1 < "$pf" || die "Dry-run failed on $pid"
        fi
    done
    if [[ "$DRY_RUN" == true ]]; then
        popd >/dev/null
        return
    fi
    for pf in "$@"; do
        if [[ "$revert" == true ]]; then
            state=applied
        else
            state="$(get_status "$pf")"
        fi
        pid="$(basename -- "$pf" "-$state.patch")"
	if [[ "$revert" == false ]] ; then
	    local metaf="$changes_dir/$session/${pid}-${state}.myl"
            if empty_path="$(maia_empty_file_patch_path "$pf")"; then
                mkdir -p -- "$(dirname -- "$empty_path")"
                : > "$empty_path"
                notice "Created empty file '$empty_path'"
            else
                patch --no-backup -p1 < "$pf" || die "Apply failed on $pid"
                notice "Applied change '$pid'"
            fi
	else
	    local metaf="$changes_dir/$session/${pid}-${state}.myl"
            if empty_path="$(maia_empty_file_patch_path "$pf")"; then
                rm -f -- "$empty_path"
                notice "Removed empty file '$empty_path'"
            else
                patch --no-backup -R -p1 < "$pf" || die "Revert failed on $pid"
                notice "Revert change '$pid'"
            fi
	fi
	# 6) Rename its artifacts
	if [[ "$AUTO_ADD" == true && "$revert" == false ]]; then
            local file_to_add=""
            if empty_path="$(maia_empty_file_patch_path "$pf")"; then
                file_to_add="$(myl_get "$metaf" 'filename')"
            elif grep -q '^--- /dev/null' "$pf"; then
                file_to_add="$(myl_get "$metaf" 'filename')"
            fi
            if [[ -n "$file_to_add" ]]; then
                add_file_to_session_filesets "$file_to_add" "$session"
                notice "Added new file '$file_to_add' to active session filesets."
            fi
        fi
	if [[ "$revert" == false ]] ; then
	    change_state_for_meta applied "$metaf"
	else
	    change_state_for_meta reverted "$metaf"
	fi
    done
    popd >/dev/null
}

change_state_for_meta() {
    local new_state=$1
    shift
    (( $# >= 1 )) || die "Usage: maia change <new-state> id [...]"

    shopt -s nullglob

    local quiet=false
    if [[ "$1" == --quiet ]]; then
        quiet=true
        shift
    fi
    trigger_event "pre-change-state-${new_state}" "$@"
    local metaf
    for metaf in "$@"; do
	[[ -f "$metaf" ]] || die "File not found: $metaf"
	# basename + strip extension → e.g. 20250517T191054-81610843-+-pending
	local fname=$(basename -- "$metaf")
	local base="${fname%.myl}"
	# old_state is the last dash-segment
	local old_state="$(get_status $metaf)"
	# id_with_index_state is everything before the last dash + state
	local id_with_index_state="${base%-*}"
	local id_with_index="${id_with_index_state%-${old_state}}"
	local id="${id_with_index%-+}"
	if [ "$old_state" = "$new_state" ] ; then
            if [[ "$quiet" == false ]]; then
                notice "$id already $new_state"
            fi
	    continue
	fi
	# now glob and rename every artifact f for this id+old_state
	local f
	for f in "$changes_dir/$session/${id_with_index_state}-${old_state}".*; do
	    [[ -f "$f" ]] || continue
	    # compute new name by swapping old_state → new_state
	    local target="${f%-${old_state}.*}-${new_state}.${f##*.}"
	    mv -- "$f" "$target"
	done
	if [[ "$quiet" == false ]]; then
            notice "$id $new_state"
	fi
    done
    trigger_event "post-change-state-${new_state}" "$@"
}

make_patch() {
    local fname="$1"          # relative filename in workspace (e.g., src/foo.c)
    local new_content_file="$2" # path to the new file content (in changes dir)
    local patch_file="$3"     # path to write the patch output

    # Build workspace file path
    local orig_file="$ws_root/$fname"

    # Determine source label for diff (must be /dev/null if file missing)
    local src_label="/dev/null"
    if [[ -f "$orig_file" ]]; then
        src_label="a/$fname"
    else
        orig_file="/dev/null"
    fi

    # Generate the patch using unified diff
    local patch_text=$(diff -u --label "$src_label" --label "b/$fname" "$orig_file" "$new_content_file" 2>/dev/null) || true

    if [[ -n "$patch_text" ]]; then
        echo "$patch_text" > "$patch_file"
        notice "Generated patch file '$patch_file'"
        return 0
    else
        # No differences, remove patch file if it exists
        rm -f "$patch_file"
        notice "No differences detected; patch file removed"
        return 1
    fi
}

showfiles() {
    local prefix="$1"
    local patch=$(match_single_file "$prefix" .patch)
    local text=$(match_single_file "$prefix" .txt)
    local snippet=$(match_single_file "$prefix" .snippet)
    local shell=$(match_single_file "$prefix" .shell)
    local action=$(match_single_file "$prefix" .action)
    if [ -n "$patch" ] ; then
	echo "Suggested patch below:"
	echo "======================"
	read_file_by_line "$patch"
    elif [ -n "$shell" ] ; then
	local shellout=$(match_single_file "$prefix" .output)
	local shellstat=$(match_single_file "$prefix" .exit_status)
	echo "Suggested commands below:"
	echo "========================="
	read_file_by_line "$shell"
	echo
	if [ -n "$shellout" ] ; then
	    echo "Command output below:"
	    echo "====================="
	    read_file_by_line "$shellout"
	    echo
	    echo "Exit status below:"
	    echo "=================="
	    if [ -n "$shellstat" ] ; then
		read_file_by_line "$shellstat"
	    fi
	    echo
	fi
    elif [ -n "$action" ] ; then
	local actionout=$(match_single_file "$prefix" .output)
	local actionstat=$(match_single_file "$prefix" .exit_status)
	echo "Proposed action below:"
	echo "======================"
	read_file_by_line "$action"
	echo
	if [ -n "$actionout" ] ; then
	    echo "Command output below:"
	    echo "====================="
	    read_file_by_line "$actionout"
	    echo
	    echo "Exit status below:"
	    echo "=================="
	    if [ -n "$actionstat" ] ; then
		read_file_by_line "$actionstat"
	    fi
	    echo
	fi
    elif [ -n "$text" ] ; then
	echo "Manual change description below:"
	echo "================================"
	read_file_by_line "$text"
	echo
    elif [ -n "$snippet" ] ; then
	echo "Suggested code snippet below:"
	echo "============================="
	read_file_by_line "$snippet"
	echo
    fi
}

handle_change_command() {
    [[ "$1" =~ ^-h|--help$ ]] && change_usage
    [[ "$2" =~ ^-h|--help$ ]] && change_usage

    local scope="session"
    load_settings "$scope"
    . "$MAIA_CORE_LIB_DIR/file-approval.sh"

    local cmd=$1
    shift
    # Determine active session and ensure it exists
    local session=$(resolve_session_name)
    ensure_session_exists "$session"
    local session_meta=$(resolve_session_meta "$session")

    local session_ws=$(resolve_session_workspace "$session")
    validate_workspace_exists "$session_ws"

    # NOT LOCAL!
    changes_dir="$(resolve_changes_path "$session_ws")"

    # Global flags
    UPDATE_HISTORY=$(get_setting prune_when_applied)
    if [ "$cmd" = "skipped" ] ; then
	UPDATE_HISTORY=$(get_setting prune_when_skipped)
    fi
    DRY_RUN=false
    AUTO_ADD=$(get_setting auto_add_new_files_on_apply)
    while [[ "$1" =~ ^-- ]]; do
	case "$1" in
	    --update-history) UPDATE_HISTORY=true;  shift;;
	    --keep-history)   UPDATE_HISTORY=false; shift;;
	    --dry-run)        DRY_RUN=true;         shift;;
	    --auto-add)       AUTO_ADD=true;        shift;;
	    --no-auto-add)    AUTO_ADD=false;       shift;;
	    --session)
		shift
		session="$1"
		shift
		;;
	    *) break;;
	esac
    done

    case "$cmd" in
	list|ls)
	    # delegate to list handler; remaining args are status flags (--pending, --applied, --skipped, --all)
	    change_list "$session" "$@"
	    ;;

	save)
	    local filename="$1"
	    if [[ -z "$filename" ]] ; then
		die "Filename must be provided."
	    fi
	    if [[ -d "$filename" ]] ; then
		die "Cannot save to a directory."
	    fi
	    shift
	    local id="$1"
	    shift
	    if [[ -n "$1" ]] ; then
		die "Can only save one change at a time."
	    fi
	    local prefix="$changes_dir/$session/$id-+-"
	    local file="$(match_single_file "$prefix" ".myl")"
	    LC_COLLATE=C
	    shopt -s nullglob
	    if [[ -n "$file" ]]; then
		# It's a set id; show the set plus its sub-IDs
		die "Cannot save a change set."
	    else
		# Not a set id, fallback to normal single file display
		prefix="$changes_dir/$session/$id"
		file=$(match_single_file "$prefix" ".myl")
		if [[ -z "$file" ]] ; then
		    die "Change '$id' not found."
		fi
		local type=$(myl_get "$file" "type")
		local tosave=$(match_single_file "$prefix" ".$type")
		if [[ -n "$tosave" ]] ; then
		    notice "Change '$id' saved to '$filename'."
		    cp "$tosave" "$filename"
		else
		    die "No data of type '$type' found for change '$id'."
		fi
	    fi
	    ;;

	show)
	    local raw=false
	    if [[ "$1" == "--raw" ]] ; then
		raw=true
		shift
	    fi
	    # Add ID if none specified
	    if (( $# < 1 )); then
		local xid=$(find_last_set_change_id "$session")
		[[ -n "$xid" ]] || die "No change ID found."
		set -- "$xid"
	    fi
	    local id="$1"
	    shift
	    local prefix="$changes_dir/$session/$id-+-"
	    local file="$(match_single_file "$prefix" ".myl")"
	    LC_COLLATE=C
	    shopt -s nullglob
	    if [[ -n "$file" ]]; then
		# It's a set id; show the set plus its sub-IDs
		if $raw; then
		    cat "$prefix"*.* 2>/dev/null || die "No files for ID $id"
		    echo
		    if [[ -e "$changes_dir/$session/$id.txt" ]] ; then
			read_file_by_line "$changes_dir/$session/$id.txt"
		    fi
		else
		    show_change_metadata "$file"
		    echo
		    showfiles "$prefix"
		    if [[ -e "$changes_dir/$session/$id.txt" ]] ; then
			echo "Assistant response text below:"
			echo "=============================="
			read_file_by_line "$changes_dir/$session/$id.txt"
		    fi
		fi

		# Now show all sub-IDs
		shopt -s nullglob
		local files=( "$changes_dir/$session/${id}-"[0-9]*".myl" )
		local subchange
		for subchange in "${files[@]}"; do
		    local subbase=$(basename "$subchange" .myl)
		    local subid="${subbase%-*}"
		    echo
		    echo "Sub-change: $subid"
		    show_change_metadata "$subchange"
		    echo
		    if [[ "$raw" == false ]]; then
			local subprefix="${changes_dir}/$session/${subbase}"
			showfiles "$subprefix"
		    fi
		done
	    else
		# Not a set id, fallback to normal single file display
		prefix="$changes_dir/$session/$id"
		file=$(match_single_file "$prefix" ".myl")
		if $raw; then
		    cat "$prefix"*.* 2>/dev/null || die "No files for ID $id"
		    echo
		    if [[ -e "$changes_dir/$session/$id.txt" ]] ; then
			read_file_by_line "$changes_dir/$session/$id.txt"
		    fi
		else
		    [[ -f "$file" ]] || die "Change '$id' not found [$file]"
		    show_change_metadata "$file"; echo
		    showfiles "$prefix"
		fi
	    fi
	    ;;

	edit)
	    # edit [--assign-path <path>] <ID> [<ID>...]
	    local assign_path=""
	    if [[ "$1" == "--assign-path" ]]; then
		shift
		assign_path="$1"
		shift
	    fi
	    # Add ID if none specified
	    if (( $# < 1 )); then
		local xid=$(find_last_set_change_id "$session")
		[[ -n "$xid" ]] || die "No change ID found."
		set -- "$xid"
	    fi

	    local id
	    for id in "$@"; do
		# 1) Try to find the “set” (index = +)
		local prefix="$changes_dir/$session/$id-+-"
		local file=$(match_single_file "$prefix" ".myl")
		# 2) Fallback to numbered if no set file
		if [[ -z "$file" ]]; then
		    prefix="$changes_dir/$session/$id-"
		    file=$(match_single_file "$prefix" ".myl")
		fi
		[[ -f "$file" ]] || die "Change '$id' not found (tried '$prefix*.myl')"

		# 3) Optionally reassign path
		if [[ -n "$assign_path" ]]; then
		    myl_update "$file" "path" "$assign_path"
		    notice "Reassigned path for $id -> $assign_path"
		fi

		# 4) Launch editor
		${EDITOR:-vi} "$file"
	    done
	    ;;

	run|"do")
	    local workspace_root="$(resolve_workspace_root "$ws_name")"
	    local id
	    for id in "$@"; do
		if [[ "$id" =~ -[0-9][0-9]?[0-9]?$ ]]; then
		    local prefix="$changes_dir/$session/$id-"
		    local metaf="$(match_single_file "$prefix" ".myl")"
		    if [[ ! -e "$metaf" ]]; then
			warn "Metadata for sub-change $id not found, skipping."
			continue
		    fi
		    local type="$(myl_get "$metaf" type)"
		    [[ "$type" == shell || "$type" == action ]] || die "Cannot run non-shell/action change '$id'."
		    if run_one_change "$session" "$metaf" "$workspace_root" || [[ "$(get_status "$metaf")" == failed ]]; then
			post_check "$session" "${id%-*}"
		    fi
		else
		    local setmeta="$(match_single_file "$changes_dir/$session/$id-+-" ".myl")"
		    if [[ -z "$setmeta" ]]; then
			warn "Change set $id not found."
			continue
		    fi
		    local -a subs=()
		    shopt -s nullglob
		    subs=( "$changes_dir/$session/${id}-"[0-9]*".myl" )
		    local child
		    for child in "${subs[@]}"; do
			local child_type="$(myl_get "$child" type)"
			local child_status="$(get_status "$child")"
			if [[ ( "$child_type" == shell || "$child_type" == action ) && "$child_status" == pending ]]; then
			    run_one_change "$session" "$child" "$workspace_root" || true
			fi
		    done
		    post_check "$session" "$id" true
		fi
	    done
	    ;;
	
	apply)
	    if (( $# < 1 )); then
		local xid=$(find_last_set_change_id "$session")
		[[ -n "$xid" ]] || die "No change ID found."
		set -- "$xid"
	    fi
	    local ws_meta="$(resolve_workspace_meta)"
	    local workspace_root="$(resolve_workspace_root "$ws_name")"
	    [[ -f "$ws_meta" ]] || die "No workspace in use. Create a workspace and set it as the session workspace first."
	    local id
	    for id in "$@"; do
		if [[ "$id" =~ -[0-9][0-9]?[0-9]?$ ]]; then
		    local prefix="$changes_dir/$session/$id-"
		    local metaf="$(match_single_file "$prefix" ".myl")"
		    if [[ ! -e "$metaf" ]]; then
			warn "Metadata for sub-change $id not found, skipping."
			continue
		    fi
		    local type="$(myl_get "$metaf" type)"
		    [[ "$type" == patch ]] || die "Cannot apply non-patch '$id'."
		    local status="$(get_status "$metaf")"
		    if [[ "$status" == pending || "$status" == reverted ]]; then
			apply_patch "$workspace_root" "$changes_dir/$session/$id-$status.patch"
			[[ "$DRY_RUN" == true ]] || post_check "$session" "${id%-*}"
		fi
		else
	    local setmeta="$(match_single_file "$changes_dir/$session/$id-+-" ".myl")"
		    if [[ -z "$setmeta" ]]; then
			warn "Change set $id not found."
			continue
		    fi
		    local -a subs=()
		    local -a patches=()
		    local child
		    shopt -s nullglob
		    subs=( "$changes_dir/$session/${id}-"[0-9]*".myl" )
		    for child in "${subs[@]}"; do
			local child_type="$(myl_get "$child" type)"
			local child_status="$(get_status "$child")"
			if [[ "$child_type" == patch && ( "$child_status" == pending || "$child_status" == reverted ) ]]; then
			    patches+=( "${child%.myl}.patch" )
			fi
		    done
		    if [[ "${#patches[@]}" -gt 0 ]]; then
			apply_patch "$workspace_root" "${patches[@]}"
		    fi
		    [[ "$DRY_RUN" == true ]] || post_check "$session" "$id" true
		fi
	    done
	    ;;

	revert)
	    if (( $# < 1 )); then
		local xid=$(find_last_set_change_id "$session")
		[[ -n "$xid" ]] || die "No change ID found."
		set -- "$xid"
	    fi
	    local workspace_root="$(resolve_workspace_root "$ws_name")"
	    local id
	    for id in "$@"; do
		if [[ "$id" =~ -[0-9][0-9]?[0-9]?$ ]]; then
		    local prefix="$changes_dir/$session/$id-"
		    local metaf="$(match_single_file "$prefix" ".myl")"
		    if [[ -z "$metaf" ]]; then
			warn "Metadata for sub-change $id not found, skipping."
			continue
		    fi
		    local type="$(myl_get "$metaf" type)"
		    [[ "$type" == patch ]] || die "Cannot revert non-patch '$id'."
		    if [[ "$(get_status "$metaf")" == applied ]]; then
			apply_patch -R "$workspace_root" "$changes_dir/$session/$id-applied.patch"
			post_check "$session" "${id%-*}"
		    fi
		else
	    local setmeta="$(match_single_file "$changes_dir/$session/$id-+-" ".myl")"
		    if [[ -z "$setmeta" ]]; then
			warn "Change set $id not found."
			continue
		    fi
		    local -a subs=()
		    local -a patches=()
		    local child
		    shopt -s nullglob
		    subs=( "$changes_dir/$session/${id}-"[0-9]*".myl" )
		    for child in "${subs[@]}"; do
			local child_type="$(myl_get "$child" type)"
			local child_status="$(get_status "$child")"
			if [[ "$child_type" == patch && "$child_status" == applied ]]; then
			    patches+=( "${child%.myl}.patch" )
			fi
		    done
		    if [[ "${#patches[@]}" -gt 0 ]]; then
			apply_patch -R "$workspace_root" "${patches[@]}"
		    fi
		    post_check "$session" "$id" true
		fi
	    done
	    ;;

	applied|skipped|pending|finished|failed|running)
	    if (( $# < 1 )); then
		local xid=$(find_last_set_change_id "$session")
		[[ -n "$xid" ]] || die "No change ID found."
		set -- "$xid"
	    fi
	    local action=$cmd
	    if [[ "$action" == revert ]]; then
		action=pending
	    fi
	    export LC_COLLATE=C
	    shopt -s nullglob
	    local id
	    for id in "$@"; do
		if [[ ! "$id" =~ -[0-9][0-9]?[0-9]?$ ]]; then
		    set_change_state "$session" "$id" "$action" || continue
		else
		    local prefix="$changes_dir/$session/${id}-"
		    local metaf="$(match_single_file "$prefix" ".myl")"
		    if [[ -z "$metaf" ]]; then
			warn "Metadata for sub-change $id not found, skipping."
			continue
		    fi
		    local type="$(myl_get "$metaf" type)"
		    if ! change_state_allowed_for_type "$type" "$action"; then
			error "Cannot mark $id as $action: state is not valid for type '$type'."
			continue
		    fi
		    change_state_for_meta "$action" "$metaf"
		    post_check "$session" "${id%-*}" "$action"
		fi
	    done
	    ;;

	delete)
	    local MATCH=""
	    # Parse options before IDs
	    while [[ $# -gt 0 && "$1" == --* ]]; do
		case "$1" in
		    --all) shift; MATCH="*-+-*.myl" ;;
		    *) break ;;
		esac
	    done
	    if [[ -n "$MATCH" ]] ; then
		local -a all_ids=()
		local f
		for f in "$changes_dir/$session"/$MATCH; do
		    [[ -f "$f" ]] || continue
		    local fname="$(basename -- "$f")"
		    local id="${fname%%-+-*}"
		    all_ids+=( "$id" )
		done
		if [[ ${#all_ids[@]} -eq 0 ]]; then
                    notice "No changes found."
                    exit 0
                fi
		# Add all found base IDs to $@
		set -- "${all_ids[@]}"
	    fi
	    # Add ID if none specified
	    if (( $# < 1 )); then
		local xid=$(find_last_set_change_id "$session")
		[[ -n "$xid" ]] || die "No change ID found."
		set -- "$xid"
	    fi
	    local id
	    for id in "$@"; do
		# Gather relevant files
		local files=("$changes_dir/$session/$id-"*.myl)
		# Delete base and sub-entry files accordingly, including .txt files
		trigger_event "pre-change-delete" "${files[@]}"
		if [[ ! "$id" =~ -[0-9][0-9]?[0-9]?$ ]]; then
		    rm -f "$changes_dir/$session/$id-"*.* 2>/dev/null
		    rm -f "$changes_dir/$session/$id.txt" 2>/dev/null
		    rm -f "$changes_dir/$session/$id"-[0-9]*.txt 2>/dev/null
		    notice "Deleted base change $id and all its sub-entries"
		else
		    rm -f "$changes_dir/$session/$id-"*.* 2>/dev/null
		    rm -f "$changes_dir/$session/$id".txt 2>/dev/null
		    notice "Deleted change $id"
		fi
		trigger_event "post-change-delete" "${files[@]}"
	    done
	    ;;

	*) change_usage ;;
    esac
}
