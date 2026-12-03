# Skill management
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

get_all_ordered_skill_names() {
    local type="$1"
    declare -A seen=()
    local sc
    for sc in "${SKILL_SEARCH_ORDER[@]}"; do
        local dir_list="${SKILL_DIRS[$sc]}" dir=""
        IFS=':' read -ra dirs <<< "$dir_list"
        for dir in "${dirs[@]}"; do
            [[ -d "$dir" ]] || continue
	    local d
            for d in "$dir"/*; do
                [[ -d "$d" ]] || continue
                if [[ -f "$d/SKILL.md" ]]; then
                    local skillname=$(basename "$d")
		    skillname="$(strip_cr "$skillname")"
                    if [[ -z "${seen[$skillname]}" ]]; then
                        seen["$skillname"]=1
			if [[ "$type" == "file" ]] ; then
			    echo "$skillname $d/SKILL.md"
			else
			    echo "$skillname"
			fi
                    fi
                fi
            done
        done
    done
}

list_skills() {
    local scope="$1"
    local skillset_file="$2"
    local skillset_context_file="$3"
    local skillsdata="$(get_all_ordered_skill_names "file")"

    local allowed_glob=$(make_glob_from_file "$skillset_file")
    local memorized_glob=$(make_glob_from_file "$skillset_context_file")
    
    while IFS=' ' read -r skill skillfile; do
        local marker=' '
        if [[ -n $memorized_glob && $skill == $memorized_glob ]]; then
            if [[ -n $allowed_glob && $skill == $allowed_glob ]]; then
                marker='+'
            else
                marker='E'
            fi
        elif [[ -n $allowed_glob && $skill == $allowed_glob ]]; then
            marker='*'
        fi
        if [[ "${4:-}" == "--json" ]]; then
            local description="$(read_md_field "$skillfile" description)"
            jq -cn --arg marker "$marker" --arg name "$skill" \
                --arg description "$description" --arg source "$skillfile" \
                '{marker: $marker, name: $name, description: $description, source: $source}'
        elif [[ "$marker" == '+' || "$marker" == '*' || "$marker" == 'E' ]]; then
            printf '%s %s %s\n' "$marker" "$skill" "$skillfile"
        else
            printf '  %s %s\n' "$skill" "$skillfile"
        fi
    done <<< "$skillsdata"
}

generate_skillset_gen() {
    local scope="$1"
    local skillset_file="$2"
    local skillset_gen_file="$3"

    local skillsdata="$(get_all_ordered_skill_names "file")"
    local allowed_glob="$(make_glob_from_file "$skillset_file")"

    rm -f "$skillset_gen_file"
    if [[ -e "$skillset_file" ]] ; then
	: > "$skillset_gen_file"
	while IFS=' ' read -r skill skillfile; do
            if [[ -n $allowed_glob && $skill == $allowed_glob ]]; then
		desc=$(read_md_field "$skillfile" "description")
		echo "- $skill - $desc" >> "$skillset_gen_file"
	    fi
	done <<< "$skillsdata"
    fi
}

# Generate a list of source files for enabled skills.
generate_skillset_list() {
    local skillset_file="$1"
    local list_file="$2"
    local tmpfile="${list_file}.tmp.$$"

    if [[ ! -e "$skillset_file" ]]; then
        rm -f "$list_file" "$tmpfile"
        return 0
    fi

    local skillsdata="$(get_all_ordered_skill_names "file")"
    local allowed_glob="$(make_glob_from_file "$skillset_file")"
    : > "$tmpfile"
    while IFS=' ' read -r skill skillfile; do
        [[ -n "$skill" && -n "$allowed_glob" && "$skill" == $allowed_glob ]] || continue
        printf '%s\n' "$skillfile" >> "$tmpfile"
    done <<< "$skillsdata"
    sort -u "$tmpfile" -o "$tmpfile"
    mv "$tmpfile" "$list_file"
}

generate_skillset_context_gen() {
    local scope="$1"
    local skillset_context_file="$2"
    local skillset_context_gen_file="$3"

    local skillsdata="$(get_all_ordered_skill_names "file")"
    local memory_glob=$(make_glob_from_file "$skillset_context_file")
    
    rm -f "$skillset_context_gen_file"
    if [[ -e "$skillset_context_file" ]] ; then
	: > "$skillset_context_gen_file"
	while IFS=' ' read -r skill skillfile; do
            if [[ -n $memory_glob && $skill == $memory_glob ]]; then
		desc=$(read_md_field "$skillfile" "description")
		content=$(sed -n '/^---$/,/^---$/d; s/^#/###/g; p' "$skillfile")
		{
		    echo
		    printf "## %s\n" "$skill - $desc"
                    echo "$content"
                    echo
		} >> "$skillset_context_gen_file"
	    fi
	done <<< "$skillsdata"
    fi
}

expand_allowed_skillset_context_file() {
    local scope="$1" skillset_file="$2" skillset_context_file="$3"
    local allow_glob="$(make_glob_from_file "$skillset_file")"
    local memory_glob="$(make_glob_from_file "$skillset_context_file")"
    local skills="$(get_all_ordered_skill_names "name")"
    local line skill
    local -a preserved_lines=()
    if [[ -f "$skillset_context_file" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            if line_is_comment "$line" || line_is_disabled "$line"; then
                preserved_lines+=("$line")
            fi
        done < "$skillset_context_file"
    fi
    rm -f "${skillset_context_file}"
    if [[ -e "$skillset_file" || ${#preserved_lines[@]} -gt 0 ]]; then
        touch "${skillset_context_file}"
        while IFS=' ' read -r skill ; do
            if [[ -n $allow_glob && $skill == $allow_glob && -n $memory_glob && $skill == $memory_glob ]]; then
                printf '%s\n' "$skill" >> "${skillset_context_file}"
            fi
        done <<< "$skills"
        for line in "${preserved_lines[@]}"; do
            printf '%s\n' "$line" >> "${skillset_context_file}"
        done
    fi
}

refresh_allowed_skillset_file() {
    local scope="$1" skillset_file="$2"
    local skillset_gen_file="${skillset_file%.txt}.gen"
    local skillset_list_file="${skillset_file%.txt}.list"
    if [ ! -e "$skillset_file" ] ; then
	rm -f "$skillset_gen_file" "$skillset_list_file"
    else
	generate_skillset_gen "$scope" "$skillset_file" "$skillset_gen_file"
        generate_skillset_list "$skillset_file" "$skillset_list_file"
    fi
}

refresh_allowed_skillset_context_file() {
    local scope="$1" skillset_context_file="$2"
    local skillset_context_gen_file="${skillset_context_file%.txt}.gen"
    if [ ! -e "$skillset_context_file" ] ; then
	rm -f "$skillset_context_gen_file"
    else
	generate_skillset_context_gen "$scope" "$skillset_context_file" "$skillset_context_gen_file"
    fi
}

verify_skillset_files() {
    local scope="$1"
    local skillset_file="$2"
    local skillset_context_file="$3"
    local skillset_gen_file="${skillset_file%.txt}.gen"
    local skillset_list_file="${skillset_file%.txt}.list"
    local skillset_context_gen_file="${skillset_context_file%.txt}.gen"
    local err=0
    if [[ ! -e "$skillset_file" && -e "$skillset_gen_file" ]] ; then
	warn "No skill allow definitions but skill list for scope $scope"
	err=1
    fi
    if [[ ! -e "$skillset_file" && -e "$skillset_list_file" ]] ; then
        warn "No skill allow definitions but skill source list for scope $scope"
        err=1
    fi
    if [[ ! -e "$skillset_context_file" && -e "$skillset_context_gen_file" ]] ; then
	warn "No skill memory definitions but memorized skill instructions for scope $scope"
	err=1
    fi
    if [[ -e "$skillset_file" && ! -e "$skillset_gen_file" ]] ; then
	warn "Skill allow definitions but no skill list for scope $scope"
	err=1
    fi
    if [[ -e "$skillset_file" && ! -e "$skillset_list_file" ]] ; then
        warn "Skill allow definitions but no skill source list for scope $scope"
        err=1
    fi
    if [[ -e "$skillset_context_file" && ! -e "$skillset_context_gen_file" ]] ; then
	warn "Skill memory definitions but no memorized skill instructions for scope $scope"
	err=1
    fi
    if [[ $err == 0 ]] ; then
	if [[ -e "$skillset_file" ]] ; then
	    generate_skillset_gen "$scope" "$skillset_file" "${skillset_gen_file}.tmp"
	    if ! diff "$skillset_gen_file" "${skillset_gen_file}.tmp" > /dev/null ; then
		warn "Allowed skills list for '$scope' is out of sync with the available skills."
		diff -u "$skillset_gen_file" "${skillset_gen_file}.tmp"
		err=1
	    else
		notice "Allowed skills list for scope '$scope' is up to date"
	    fi
            generate_skillset_list "$skillset_file" "${skillset_list_file}.tmp"
            if ! diff "$skillset_list_file" "${skillset_list_file}.tmp" > /dev/null ; then
                warn "Allowed skill source list for '$scope' is out of sync with the available skills."
                diff -u "$skillset_list_file" "${skillset_list_file}.tmp"
                err=1
            else
                notice "Allowed skill source list for scope '$scope' is up to date"
            fi
            rm -f "${skillset_list_file}.tmp"
	fi
	if [[ -e "$skillset_context_file" ]] ; then
	    generate_skillset_context_gen "$scope" "$skillset_context_file" "${skillset_context_gen_file}.tmp"
	    if ! diff "$skillset_context_gen_file" "${skillset_context_gen_file}.tmp" > /dev/null ; then
		warn "Memorized skill instruction for scope '$scope' is out of sync with the available skills."
		diff -u "$skillset_context_gen_file" "${skillset_context_gen_file}.tmp"
		err=1
	    else
		notice "Memorized skill instructions for scope '$scope' is up to date"
	    fi
	fi
    fi
    return $err
}

# Expand wildcards
expand_skill_wildcards() {
    local skillsdata="$(get_all_ordered_skill_names "name")"
    local glob="$(make_glob_from_var "$@")"
    
    while IFS=' ' read -r skill ; do
        if [[ -n $glob && $skill == $glob ]]; then
	    echo $skill
	fi
    done <<< "$skillsdata"
}

skill_usage() {
    cat <<EOF
USAGE

  maia skill [--scope <scope>] [--type <type>] <command> [<args>...]
     Manage skills
  maia skill --scope
     Show the scope for the current skill definitions

Manage LLM skills.

COMMANDS

  list [--json]
      List all discovered skills, marking allowed and loaded skills.

  view [--expand]
      View the allowed skills, optionally expand.

  show
      Show allowed skills and their descriptions.

  remember|add <skillname>...
      Add skill(s) to the loaded context.

  forget <skillname>...
      Remove skill(s) from the loaded context.

  append|allow [--remember] <skillname>...
      Append skill(s) to the allowed list. Wildcards supported.
      If --remember is given, also add to loaded context.

  disable
      Remove exact allowed-skill entries from the specified scope.

  change <existing-line> <new-line>
      Replace one exact entry in the selected skill list. Quote lines containing spaces.

  replace [--remember] <skillname>...
      Replace allowed skills with specified ones. Wildcards supported.
      If --remember is given, also replace loaded context.

  clear
      Clear allowed skills list.

  run <skillname> <scriptname> [args...]
      Run a skill script directly. The result is not recorded in the conversation history.

  refresh
      Refresh cached skill metadata and prompt files.

  verify
      Verify consistency of skill definitions and caches.

  delete
      Remove allowed skill list.

OPTIONS

  --scope <scope>
      Specify the scope to operate on. Valid: session, workspace, home, user, system, extra.

  --type <type>
      The types are allow (default) and memory.

  -h, --help
      Show this help message and exit.

NOTE

  <skillname> is handled as <text-or-file>:
    - a word
    - a "quoted text"
    - +command (compose, read, edit)
    - =filename (content of a file)
    - ++word (litteral +word)
    - ==word (litteral =word)
    - @snippet
  If multiple are provided they are appended as new lines (except for edit
  which opens the editor inline).

  --remember only add the skills as arguments, not skills read by read or compose.

EOF
    exit 0
}

copy_over_skill(){
    local scope="$1"
    local prompt_type="$2"
    local filepath="$3"
    copy_over "$scope" "$prompt_type" "$filepath"
    # Allow-list edits also normalize the memory file below. Seed
    # it from this scope's inheritance chain first so that adding
    # an allowed skill does not mask inherited memory entries.
    if [[ "$prompt_type" == "skillset" ]]; then
        copy_over "$scope" "skillsetcontext" "$skillset_context_file"
    fi
}

handle_skill_command() {
    [[ "$1" =~ ^-h|--help$ ]] && skill_usage
    [[ "$2" =~ ^-h|--help$ ]] && skill_usage

    local type="allow"
    local scope=""
    local scopearg=""
    local prompt_type=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                skill_usage
                ;;
	    --type)
		shift
		type="$1"
		shift
		;;
            --scope)
                shift
                scope="$1"
                shift || true
		scopearg=yes
                ;;
            *)
                break
                ;;
        esac
    done

    case "$type" in
	allow)
	    prompt_type="skillset"
	    ;;
	memory|context)
	    prompt_type="skillsetcontext"
	    ;;
	*)
	    die "Unknown skill type $type."
	    ;;
    esac

    local subcmd="${1:-}"
    shift || true

    if [[ "$scopearg" = "yes" && "$subcmd" = "run" ]] ; then
	die "Scope argument not allowed for run."
    fi

    # default scope if none given
    determine_implicit_scope "$prompt_type"
    if [[ "$scopearg" = "yes" && -z "$scope" ]] ; then
        echo "$implicit_scope"
        return
    fi

    # Special default scope handling
    if [[ -z "$scope" ]] ; then
	case "$subcmd" in
	    list)
		scope="$implicit_scope"
		;;
            refresh|verify|edit)
		if [[ -z "$scope" && "$implicit_scope" != "default" && "$implicit_scope" != "system" ]]; then
		    scope="$implicit_scope"
		fi
		;;
	    *)
		:
		;;
	esac
    fi

    if [[ -z "$scope" ]]; then
        scope="session"
    fi

    validate_scope "$scope"
    load_settings "$scope"

    local skillset_file="${SCOPE_DIR[$scope]}/skillset.txt"
    local skillset_context_file="${SCOPE_DIR[$scope]}/skillsetcontext.txt"

    local filepath=""
    
    case "$type" in
	allow)
	    filepath="$skillset_file"
	    ;;
	memory|context)
	    filepath="$skillset_context_file"
	    ;;
	*)
	    :
	    ;;
    esac

    init_skill_search_dirs "$scope"

    local remember=""
    case "$subcmd" in
	append|allow|replace)
            if [[ "$1" == "--remember" || "$1" == "--load" ]]; then
		if [[ "$prompt_type" == "skillsetcontext" ]] ; then
		    die "Options --type allow and --remember|--load are mutualy exclusive."
		fi
                shift
		remember=("$@")
            fi
	    if [[ "$subcmd" != "replace" ]] ; then
		mkdir -p "${SCOPE_DIR[$scope]}"
		copy_over_skill "$scope" "$prompt_type" "$filepath"
	    fi
	    if [[ "$subcmd" == "allow" ]] ; then
		subcmd="append"
	    fi
	    ;;
	forget|change|edit)
	    mkdir -p "${SCOPE_DIR[$scope]}"
	    copy_over_skill "$scope" "$prompt_type" "$filepath"
	    ;;
	disable|restrict)
	    mkdir -p "${SCOPE_DIR[$scope]}"
	    copy_over_skill "$scope" "$prompt_type" "$filepath"
	    ;;
	clear|clearnonotice)
            mkdir -p "${SCOPE_DIR[$scope]}"
            : > "$filepath"
	    ;;
	*)
	    :
	    ;;
    esac
    
    case "$subcmd" in
        list)
            # Display the effective inherited definitions for the requested
            # scope, not only files physically present at that scope.
            local effective_skillset_file="$(file_for_scope "$scope" "skillset.txt")"
            local effective_skillset_context_file="$(file_for_scope "$scope" "skillsetcontext.txt")"
            if [[ "${1:-}" == "--json" ]]; then
                list_skills "$scope" "$effective_skillset_file" "$effective_skillset_context_file" --json
            else
                list_skills "$scope" "$effective_skillset_file" "$effective_skillset_context_file"
            fi
            ;;
        disable)
            # Remove the exact pattern from the allowed list. This also
            # creates a local empty definition when the effective pattern was
            # inherited from another scope, thereby masking that inherited
            # definition as expected for an explicit scope operation.
            mkdir -p "${SCOPE_DIR[$scope]}"
            [[ -f "$skillset_file" ]] || : > "$skillset_file"
            local disable_tmpfile="$(mktemp)"
            while IFS= read -r current || [[ -n "$current" ]]; do
                local remove=false
                for pattern in "$@"; do
                    [[ "$current" == "$pattern" ]] && remove=true
                done
                [[ "$remove" == true ]] || printf '%s\n' "$current" >> "$disable_tmpfile"
            done < "$skillset_file"
            mv "$disable_tmpfile" "$skillset_file"
            refresh_allowed_skillset_file "$scope" "$skillset_file"
            expand_allowed_skillset_context_file "$scope" "$(file_for_scope "$scope" "skillset.txt")" "$skillset_context_file"
            deduplicate_files "$skillset_context_file"
            refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
            ;;
        restrict)
            # Restrict skills from the allowed list
            if [[ ! -s "$skillset_file" ]]; then
                # Nothing to restrict if file does not exist, or if it is empty
                return 0
            fi
            # Read current allowed skills
	    mapfile -t current_skills_globs < "$skillset_file"
	    mapfile_from_command current_skills expand_skill_wildcards "${current_skills_globs[@]}"

            # Expand wildcards for given patterns
            local matched_skills=()
            for pattern in "$@"; do
                # Convert wildcard to regex
                local regex_pattern="^${pattern//\*/.*}$"
                for skill in "${current_skills[@]}"; do
                    if [[ $skill =~ $regex_pattern ]]; then
                        matched_skills+=("$skill")
                    fi
                done
            done
            # Remove matched skills from current skills
            local new_skills=()
            for skill in "${current_skills[@]}"; do
                local skip=false
                for ms in "${matched_skills[@]}"; do
                    if [[ "$skill" == "$ms" ]]; then
                        skip=true
                        break
                    fi
                done
                if ! $skip; then
                    new_skills+=("$skill")
                fi
            done
            # Update the allowed skills file
            printf '%s\n' "${new_skills[@]}" > "$skillset_file"
            # Also clear skillset context if restrict is used
            rm -f "$skillset_context_file"
            refresh_allowed_skillset_file "$scope" "$skillset_file"
            expand_allowed_skillset_context_file "$scope" "$(file_for_scope "$scope" "skillset.txt")" "$skillset_context_file"
            refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
            ;;
        view|"")
            if [[ "$1" == "--expand" ]]; then
                mapfile_from_command allowed_patterns prompt_for_scope "$scope" "$prompt_type"
                expand_skill_wildcards "${allowed_patterns[@]}" | uniq
            else
                prompt_for_scope "$scope" "$prompt_type"
            fi
            ;;
        show)
	    echo "Allowed skills:"
	    echo "---------------"
	    prompt_for_scope "$scope" "skillset"
	    echo
	    echo "Memorized skills:"
	    echo "-----------------"
	    prompt_for_scope "$scope" "skillsetcontext"
	    echo
	    echo "Allowed skill list:"
	    echo "-------------------"
	    prompt_for_scope "$scope" "skillset" "gen"
	    echo
	    echo "Memorized skill information:"
	    echo "----------------------------"
	    prompt_for_scope "$scope" "skillsetcontext" "gen"
            ;;
	delete)
	    # Delete only the selected layer. Allow and memory are independent
	    # definitions; removing one must not erase the other.
	    handle_text_file_command "$filepath" "$subcmd" "$@"
	    deduplicate_files "$filepath"
	    if [[ "$prompt_type" == "skillset" ]]; then
		refresh_allowed_skillset_file "$scope" "$skillset_file"
		expand_allowed_skillset_context_file "$scope" "$(file_for_scope "$scope" "skillset.txt")" "$skillset_context_file"
		deduplicate_files "$skillset_context_file"
		refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
	    else
		refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
	    fi
	    ;; 
        append|allow|edit|change|replace|clear|clearnonotice)
	    # seed on first append
	    if [[ "$subcmd" == "allow" ]] ; then
		subcmd="append"
	    fi
	    handle_text_file_command "$filepath" "$subcmd" "$@"
	    deduplicate_files "$filepath"
	    if [[ "$prompt_type" == "skillset" ]] ; then
		refresh_allowed_skillset_file "$scope" "$skillset_file"
	    fi
	    expand_allowed_skillset_context_file "$scope" "$(file_for_scope "$scope" "skillset.txt")" "$skillset_context_file"
	    deduplicate_files "$skillset_context_file"
	    refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
            ;;
        run)
            if [[ $# -lt 2 ]]; then
                die "Usage: maia skill run <skillname> <scriptname> [args...]"
            fi
            skill_execute "$scope" "$@"
            ;;
        refresh)
	    deduplicate_files "$skillset_file"
	    refresh_allowed_skillset_file "$scope" "$skillset_file"
	    expand_allowed_skillset_context_file "$scope" "$(file_for_scope "$scope" "skillset.txt")" "$skillset_context_file"
	    deduplicate_files "$skillset_context_file"
	    refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
            ;;
        verify)
            verify_skillset_files "$scope" "$skillset_file" "$skillset_context_file"
            ;;
        remember|add)
            if [[ $# -lt 1 ]]; then
                die "Usage: maia skill remember|add <skillname>..."
            fi
	    remember=("$@")
	    subcmd=append
            ;;
        forget)
            if [[ $# -lt 1 ]]; then
                die "Usage: maia skill forget <skillname>..."
            fi
            # Remove both exact stored patterns and skills expanded from the
            # supplied wildcards. Exact matching also lets callers remove a
            # disabled/comment pattern which does not expand to a skill name.
            local tmpfile="$(mktemp)"
            local -a forget_patterns=("$@") forget_matches=()
            mapfile -t forget_matches < <(expand_skill_wildcards "${forget_patterns[@]}")
            local current remove pattern
            while IFS= read -r current || [[ -n "$current" ]]; do
                remove=false
                for pattern in "${forget_patterns[@]}" "${forget_matches[@]}"; do
                    [[ "$current" == "$pattern" ]] && remove=true
                done
                [[ "$remove" == true ]] || printf '%s\n' "$current" >> "$tmpfile"
            done < "$skillset_context_file"
            mv "$tmpfile" "$skillset_context_file"
            refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
            ;;
        *)
            die "Unknown skill subcommand: $subcmd"
            ;;
    esac
    if [[ -n "$remember" ]] ; then
	copy_over "$scope" "skillsetcontext" "$skillset_context_file"
	handle_text_file_command "$skillset_context_file" "$subcmd" "${remember[@]}"
	expand_allowed_skillset_context_file "$scope" "$(file_for_scope "$scope" "skillset.txt")" "$skillset_context_file"
	deduplicate_files "$skillset_context_file"
	refresh_allowed_skillset_context_file "$scope" "$skillset_context_file"
    fi
}
