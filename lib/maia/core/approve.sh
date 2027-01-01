# Approval rules and CLI management.
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

. "$MAIA_CORE_LIB_DIR/approval-common.sh"

# Expand file-local defined types in a command specification before it is
# written to the runtime cache. Type declarations never reach the cache.
_APPROVE_TYPE_EXPANSION_SERIAL=0

_approve_expand_exec_types() {
    local source="$1" input="$2" type_map_name="$3" active_map_name="$4" output_name="$5"
    local -n type_map="$type_map_name" active_map="$active_map_name"
    local prefix type_name suffix nested_name nested_value key result=""

    while [[ "$input" == *'<'*'>'* ]]; do
        prefix="${input%%<*}"
        type_name="${input#*<}"
        type_name="${type_name%%>*}"
        suffix="${input:$(( ${#prefix} + ${#type_name} + 2 ))}"
        key="$source|$type_name"
        if [[ "${MAIA_DEBUG_EXEC_APPROVAL_CACHE:-}" == 1 && "$source" == */exec-gnu.txt ]]; then
            if [[ -v type_map["$key"] ]]; then
                printf '[CACHE-TRACE] type lookup source=%q name=%q found=yes definition=%q\n' "$source" "$type_name" "${type_map[$key]}" >&2
            else
                printf '[CACHE-TRACE] type lookup source=%q name=%q found=no\n' "$source" "$type_name" >&2
            fi
        fi
        if [[ -v type_map["$key"] ]]; then
            if [[ -v active_map["$key"] ]]; then
                printf '[ERROR] Recursive execution type definition: %s\n' "$type_name" >&2
                return 1
            fi
            active_map["$key"]=1
            _APPROVE_TYPE_EXPANSION_SERIAL=$((_APPROVE_TYPE_EXPANSION_SERIAL + 1))
            nested_name="_approve_type_expansion_${_APPROVE_TYPE_EXPANSION_SERIAL}"
            local "$nested_name"
            if ! _approve_expand_exec_types "$source" "${type_map[$key]}" "$type_map_name" "$active_map_name" "$nested_name"; then
                unset 'active_map[$key]'
                return 1
            fi
            unset 'active_map[$key]'
            nested_value="${!nested_name}"
            input="${prefix}{ ${nested_value} }${suffix}"
        else
            result+="${prefix}<${type_name}>"
            input="$suffix"
        fi
    done
    result+="$input"
    printf -v "$output_name" '%s' "$result"
}

approve_usage() {
    cat <<'EOF'
USAGE

  maia approve [--type <type>] [--scope <scope>] <command>
  maia approve --scope
      Show the effective scope for the selected rule type.

Manage file approvals (default), execution approvals, or execution-definition
bundles. Each type is stored independently in the selected scope.

File approval actions:
 - append    Append data to a file
 - create    Create a file
 - change    Change content in a file (also allows append)
 - delete    Delete a file
 - write     Allows create, change, and moving a file
 - propose   Create a change proposal for matching file operations
 - deny      Forbid matching file access and operations
 - readonly  Allow reads, but deny file modifications

Unmatched file operations use default_file_policy setting.
File deny rules are checked when files are added or copied into a fileset; existing fileset entries are not rechecked when a rule is added.


Exec approval actions:

 - propose   Create a exec proposel for matching command operation
 - deny      Forbid exec
 - exec	     Allow execution
 - define    Define a tool name

Unmatched exec operations use default_exec_policy setting.


COMMANDS

  view

  append|enable|allow <entry> [...]
      Add approval entries.

  list [--json]
      List defined command profiles, their concrete rules, and grant status.
      * means allowed; ! means unavailable; *! means allowed but unavailable.

  refresh
      Rebuild effective execution approvals from all definition bundles and grants.
      This operation is cross-type; --type is not required.

  verify
      Verify effective execution approvals against all definition bundles and grants.
      This operation is cross-type; --type is not required.

  replace <entry> [...]
      Replace approval definition (same as clear and append)

  disable <string> [<string> [...]]
      Remove exact approval entries from the specified scope.

  change <existing-line> <new-line>
      Replace one exact approval entry. Quote lines containing spaces.

  clear
      Clear all approval definitions in the specified scope.

  delete
      Delete approval definitions from the specified scope.

Example:
  maia approve allow 'logs/*:append'

OPTIONS

  --scope <scope>  Use session, profile, workspace, home, user, or system.
  --type <type>    Select file (default), exec (alias: exec-approval), or an exec-<name> bundle.
  -h, --help       Show this help message and exit.
EOF
    exit 0
}

# Collect the effective definition bundles for a scope. Plugin definitions are
# lowest priority, followed by scoped files from default-to-specific precedence.
# Each basename is selected independently, so adding exec-local.txt does not
# hide exec-gnu.txt; a scope-local exec-gnu.txt replaces only that bundle.
# Plugin roots use the standard <plugin>/exec/ directory convention.
_approve_collect_exec_definition_sources() {
    local target_scope="$1"
    local -n _destination="$2"
    local plugin_paths dir file name candidate_scope
    local scope_index
    local LC_ALL=C
    local -a plugin_dirs=() scope_dirs=() names=()
    local -A selected=()

    plugin_paths="$(resolve_plugin_paths exec)"
    IFS=: read -r -a plugin_dirs <<< "$plugin_paths"
    for dir in "${plugin_dirs[@]}"; do
        [[ -n "$dir" ]] || continue
        for file in "$dir"/exec-*.txt; do
            [[ -f "$file" ]] || continue
            name="$(basename -- "$file")"
            [[ "$name" == exec-approval.txt ]] && continue
            if [[ ! -v selected["$name"] ]]; then
                names+=("$name")
            fi
            selected["$name"]="$file"
        done
    done

    if [[ "$target_scope" != default ]]; then
        for ((scope_index=${#SCOPE_ORDER[@]}-1; scope_index>=0; scope_index--)); do
            candidate_scope="${SCOPE_ORDER[scope_index]}"
            [[ "$candidate_scope" == default ]] && continue
            IFS=: read -r -a scope_dirs <<< "${SCOPE_DIRS[$candidate_scope]:-}"
            for dir in "${scope_dirs[@]}"; do
                [[ -n "$dir" ]] || continue
                for file in "$dir"/exec-*.txt; do
                    [[ -f "$file" ]] || continue
                    name="$(basename -- "$file")"
                    [[ "$name" == exec-approval.txt ]] && continue
                    if [[ ! -v selected["$name"] ]]; then
                        names+=("$name")
                    fi
                    selected["$name"]="$file"
                done
            done
            [[ "$candidate_scope" == "$target_scope" ]] && break
        done
    fi

    _destination=()
    for name in "${names[@]}"; do
        _destination+=("${selected[$name]}")
    done
}

# Generate the LLM-facing description from the exact approved rules. Preserve
# the intuitive command-spec notation, but omit ensure/assume directives and
# implication expressions that are not useful as tool guidance. This is
# guidance only; the compiled rules remain authoritative.
_approve_generate_exec_description() {
    local output_file="$1" rule body token line index
    shift
    local -a approved_rules=("$@") rule_tokens=() description_tokens=()
    local -A seen_lines=()

    {
        printf '%s\n' '# Pre-approved commands and command forms. Other forms may require user approval.'
        for rule in "${approved_rules[@]}"; do
            body="${rule%:exec}"
            read -r -a rule_tokens <<< "$body"
            ((${#rule_tokens[@]} > 0)) || continue

            description_tokens=()
            index=0
            while (( index < ${#rule_tokens[@]} )); do
                token="${rule_tokens[index]}"
                case "$token" in
                    '~e'|'~a')
                        # Drop the directive and its literal token.
                        index=$((index + 2))
                        ;;
                    '=>')
                        # Drop the implication operator, optional withdrawal
                        # marker, and the implication expression.
                        index=$((index + 1))
                        if (( index < ${#rule_tokens[@]} )) && [[ "${rule_tokens[index]}" == '!' ]]; then
                            index=$((index + 1))
                        fi
                        index=$((index + 1))
                        ;;
                    *)
                        description_tokens+=("$token")
                        index=$((index + 1))
                        ;;
                esac
            done

            line="- ${description_tokens[*]}"
            if [[ ! -v seen_lines["$line"] ]]; then
                seen_lines["$line"]=1
                printf '%s\n' "$line"
            fi
        done
    } > "$output_file"
}

# Return success only when the executable named by a compiled :exec rule is
# available. Keep PATH unchanged here; unlike tools, command approvals do not
# have an additional search path to add.
_approve_exec_rule_is_executable() {
    local body="${1%:exec}" command
    local -a rule_tokens=()
    read -r -a rule_tokens <<< "$body"
    ((${#rule_tokens[@]} > 0)) || return 1
    command="${rule_tokens[0]}"
    if [[ "$command" == \{* ]]; then
        command="${rule_tokens[1]:-}"
    fi
    while [[ "$command" == *'}' ]]; do
        command="${command%?}"
    done
    [[ -n "$command" ]] && type -P "$command" >/dev/null 2>&1
}

# Compile effective execution definitions and grants into the cache consumed by
# command-exec. This management-side code is deliberately not sourced by tools.
_approve_compile_exec_cache() {
    local target_scope="$1" mode="${2:-update}"
    local approval_file scope_path cache_file description_file fingerprint tmp description_tmp
    local source rule line body spec name effect target granted_effect def_index grant_index expanded_body
    local -a source_files=() definition_sources=() definition_names=() definition_effects=() definition_rules=() definition_rule_sources=()
    local -a grants_names=() grants_effects=() candidates=() candidate_sources=() direct_rules=() direct_rule_sources=() approved_rules=()
    local -A emitted=() exec_types=() active_types=()

    _approve_collect_exec_definition_sources "$target_scope" definition_sources
    approval_file="$(file_for_scope "$target_scope" exec-approval.txt)"
    source_files=("${definition_sources[@]}" "$approval_file")
    scope_path="${SCOPE_DIR[$target_scope]:-}"
    if [[ -z "$scope_path" ]]; then
        printf '[ERROR] No cache directory is configured for approval scope: %s\n' "$target_scope" >&2
        return 1
    fi
    cache_file="$scope_path/exec-approval.rules"
    description_file="$scope_path/exec-approval.desc"

    fingerprint="$({
        printf '%s\n' 'exec-approval-cache-v4'
        for source in "${source_files[@]}"; do
            printf 'SOURCE:%s\n' "$source"
            if [[ -n "$source" && -f "$source" ]]; then
                cat -- "$source"
            fi
            printf '\nEND-SOURCE\n'
        done
    } | sha256sum)"
    fingerprint="${fingerprint%% *}"
    if [[ "$mode" == update && -f "$cache_file" && -f "$description_file" ]]; then
        IFS= read -r line < "$cache_file"
        if [[ "$line" == "# source-hash: $fingerprint" ]]; then
            return 0
        fi
    fi
    if [[ "$mode" != update && "$mode" != refresh && "$mode" != verify ]]; then
        return 2
    fi

    # Refresh rebuilds even when inputs have the same hash. Verify generates a
    # temporary expected cache and compares it without changing the live cache.
    if [[ "$mode" != verify ]]; then
        rm -f -- "$cache_file"
    fi

    # Collect file-local type definitions first so they can be referenced
    # before or after their declaration in the same source file.
    for source in "${source_files[@]}"; do
        if [[ -z "$source" || ! -f "$source" ]]; then
            continue
        fi
        while IFS= read -r line || [[ -n "$line" ]]; do
            approval_rule_parse_line "$line" line || continue
            if [[ "$line" =~ ^(.*):type[[:space:]]+([^[:space:]]+)$ ]]; then
                exec_types["$source|${BASH_REMATCH[2]}"]="${BASH_REMATCH[1]}"
            fi
        done < "$source"
    done

    # Collect definitions and grants from every effective definition bundle and
    # the effective grant/direct-rule file before resolving any references.
    for source in "${source_files[@]}"; do
        if [[ -z "$source" || ! -f "$source" ]]; then
            continue
        fi
        while IFS= read -r line || [[ -n "$line" ]]; do
            approval_rule_parse_line "$line" line || continue
            if [[ "$line" =~ ^(.*):type[[:space:]]+([^[:space:]]+)$ ]]; then
                continue
            elif [[ "$line" =~ ^(.*):define[[:space:]]+([^[:space:]]+)$ ]]; then
                body="${BASH_REMATCH[1]}"
                spec="${BASH_REMATCH[2]}"
                name="${spec%%:*}"
                if [[ "$spec" == *:* ]]; then
                    effect="${spec#*:}"
                else
                    # :define names a profile; :exec is the compiled rule
                    # action, not an effect. Unannotated profiles have no
                    # declared effect and are granted by bare profile name.
                    effect=none
                fi
                if [[ "${MAIA_DEBUG_EXEC_APPROVAL_CACHE:-}" == 1 && "$name" == util-grep ]]; then
                    printf '[CACHE-TRACE] captured source=%q rule=%q body=%q\n' "$source" "$line" "$body" >&2
                fi
                if [[ -n "$body" && -n "$name" && -n "$effect" ]]; then
                    definition_names+=("$name")
                    definition_effects+=("$effect")
                    definition_rules+=("${body}:exec")
                    definition_rule_sources+=("$source")
                fi
            elif [[ "$line" == *:exec ]]; then
                candidates+=("${line%:exec}")
                candidate_sources+=("$source")
            elif [[ "$line" == *:deny || "$line" == *:propose ]]; then
                direct_rules+=("$line")
                direct_rule_sources+=("$source")
            elif [[ "$line" =~ ^([^[:space:]:]+):([^[:space:]]+)$ ]]; then
                grants_names+=("${BASH_REMATCH[1]}")
                grants_effects+=("${BASH_REMATCH[2]}")
            elif [[ "$line" =~ ^[^[:space:]:]+$ ]]; then
                # Every bare grant, whether exact or wildcard, permits only
                # profiles with no declared effects. Effects must be granted
                # explicitly with an effect suffix.
                grants_names+=("$line")
                grants_effects+=("@no-effects")
            fi
        done < "$source"
    done

    # Named :exec entries and *:exec are grants when they refer to profiles;
    # otherwise concrete :exec rules pass through unchanged.
    for ((candidate_index=0; candidate_index<${#candidates[@]}; candidate_index++)); do
        body="${candidates[candidate_index]}"
        target="$body"
        local is_profile_ref=false
        # An exact name is a profile grant only when that profile exists.
        # Wildcard profile patterns are always grants: an unmatched pattern
        # must not become a direct command rule by accident.
        if [[ "$target" == *'*'* || "$target" == *'?'* || "$target" == *'['* ]]; then
            is_profile_ref=true
        else
            for ((def_index=0; def_index<${#definition_names[@]}; def_index++)); do
                if [[ "${definition_names[def_index]}" == "$target" ]]; then
                    is_profile_ref=true
                    break
                fi
            done
        fi
        if [[ "$is_profile_ref" == true ]]; then
            grants_names+=("$target")
            grants_effects+=(exec)
        else
            direct_rules+=("${body}:exec")
            direct_rule_sources+=("${candidate_sources[candidate_index]}")
        fi
    done

    # Expand defined types in every concrete rule. Replacements are grouped so
    # their alternatives and operators retain the type's implicit group scope.
    for ((def_index=0; def_index<${#direct_rules[@]}; def_index++)); do
        rule="${direct_rules[def_index]}"
        body="${rule%:*}"
        if ! _approve_expand_exec_types "${direct_rule_sources[def_index]:-}" "$body" exec_types active_types expanded_body; then
            return 1
        fi
        direct_rules[def_index]="${expanded_body}:${rule##*:}"
    done
    for ((def_index=0; def_index<${#definition_rules[@]}; def_index++)); do
        rule="${definition_rules[def_index]}"
        body="${rule%:exec}"
        if ! _approve_expand_exec_types "${definition_rule_sources[def_index]}" "$body" exec_types active_types expanded_body; then
            return 1
        fi
        definition_rules[def_index]="${expanded_body}:exec"
        if [[ "${MAIA_DEBUG_EXEC_APPROVAL_CACHE:-}" == 1 && "${definition_names[def_index]}" == util-grep ]]; then
            printf '[CACHE-TRACE] expanded source=%q input=%q output=%q\n' "${definition_rule_sources[def_index]}" "$body" "$expanded_body" >&2
        fi
    done

    tmp="$(mktemp "$scope_path/.exec-approval.XXXXXX")" || return 1
    description_tmp="$(mktemp "$scope_path/.exec-approval-desc.XXXXXX")" || { rm -f -- "$tmp"; return 1; }
    {
        printf '# source-hash: %s\n' "$fingerprint"
        for rule in "${direct_rules[@]}"; do
            if [[ "$rule" == *:exec ]] && ! _approve_exec_rule_is_executable "$rule"; then
                continue
            fi
            if [[ ! -v emitted["$rule"] ]]; then
                printf '%s\n' "$rule"
                emitted["$rule"]=1
            fi
            if [[ "$rule" == *:exec ]]; then
                approved_rules+=("$rule")
            fi
        done
        for ((def_index=0; def_index<${#definition_names[@]}; def_index++)); do
            for ((grant_index=0; grant_index<${#grants_names[@]}; grant_index++)); do
                target="${grants_names[grant_index]}"
                granted_effect="${grants_effects[grant_index]}"
                if [[ "${definition_names[def_index]}" == $target ]]; then
                    local effect_allowed=false
                if [[ "$granted_effect" == "@no-effects" ]]; then
                        [[ "${definition_effects[def_index]}" == none ]] && effect_allowed=true
                    elif approval_effect_allows exec "$granted_effect" "${definition_effects[def_index]}"; then
                        effect_allowed=true
                    fi
                    if [[ "$effect_allowed" == true ]]; then
                        rule="${definition_rules[def_index]}"
                        _approve_exec_rule_is_executable "$rule" || continue
                        if [[ "${MAIA_DEBUG_EXEC_APPROVAL_CACHE:-}" == 1 && "${definition_names[def_index]}" == util-grep ]]; then
                            printf '[CACHE-TRACE] emitting rule=%q\n' "$rule" >&2
                        fi
                        approved_rules+=("$rule")
                        if [[ ! -v emitted["$rule"] ]]; then
                            printf '%s\n' "$rule"
                            emitted["$rule"]=1
                        fi
                        break
                    fi
                fi
            done
        done
    } > "$tmp" || { rm -f -- "$tmp" "$description_tmp"; return 1; }
    if ! _approve_generate_exec_description "$description_tmp" "${approved_rules[@]}"; then
        rm -f -- "$tmp" "$description_tmp"
        return 1
    fi
    if ! chmod 600 "$tmp" "$description_tmp"; then
        rm -f -- "$tmp" "$description_tmp"
        return 1
    fi
    if [[ "$mode" == verify ]]; then
        if [[ -f "$cache_file" && -f "$description_file" ]] && cmp -s -- "$tmp" "$cache_file" && cmp -s -- "$description_tmp" "$description_file"; then
            rm -f -- "$tmp" "$description_tmp"
            notice "Execution approval cache and description are up to date."
            return 0
        fi
        warn "Execution approval cache or description is out of date. Run 'maia approve --type exec refresh'."
        if [[ -f "$cache_file" ]]; then
            diff -u -- "$cache_file" "$tmp" || true
        else
            printf 'Execution approval cache is missing: %s\n' "$cache_file"
        fi
        if [[ -f "$description_file" ]]; then
            diff -u -- "$description_file" "$description_tmp" || true
        else
            printf 'Execution approval description is missing: %s\n' "$description_file"
        fi
        rm -f -- "$tmp" "$description_tmp"
        return 1
    fi
    # Install the description first and the fingerprinted cache last. The cache
    # therefore never claims to be current unless its matching description was
    # successfully written too.
    if ! mv -f -- "$description_tmp" "$description_file"; then
        rm -f -- "$tmp" "$description_tmp"
        return 1
    fi
    if ! mv -f -- "$tmp" "$cache_file"; then
        rm -f -- "$tmp"
        return 1
    fi
    if [[ "$mode" == refresh ]]; then
        notice "Refreshed execution approval cache."
    fi
}

# List command profiles from both effective execution files and show whether
# their declared effects are granted. Definitions and grants are independent
# of the --type edit target.
_approve_list_exec_definitions() {
    local scope="$1" format="${2:-text}" source line body spec name effect target granted_effect
    local def_index grant_index candidate is_profile_ref allowed available rule output_key
    local tmp
    local -a sources=() definition_sources=() definition_names=() definition_effects=() definition_rules=() definition_files=()
    local -a grant_names=() grant_effects=() candidates=()
    local -A seen_definitions=() seen_output=()
    _approve_collect_exec_definition_sources "$scope" definition_sources
    sources=("${definition_sources[@]}" "$(file_for_scope "$scope" exec-approval.txt)")
    tmp="$(mktemp)" || die "Unable to create temporary file."

    for source in "${sources[@]}"; do
        if [[ -z "$source" || ! -f "$source" ]]; then
            continue
        fi
        while IFS= read -r line || [[ -n "$line" ]]; do
            approval_rule_parse_line "$line" line || continue
            if [[ "$line" =~ ^(.*):define[[:space:]]+([^[:space:]]+)$ ]]; then
                body="${BASH_REMATCH[1]}"
                spec="${BASH_REMATCH[2]}"
                name="${spec%%:*}"
                effect=none
                if [[ "$spec" == *:* ]]; then
                    effect="${spec#*:}"
                fi
                if [[ -n "$body" && -n "$name" && -n "$effect" ]]; then
                    output_key="$name|$effect|$body"
                    if [[ ! -v seen_definitions["$output_key"] ]]; then
                        seen_definitions["$output_key"]=1
                        definition_names+=("$name")
                        definition_effects+=("$effect")
                        definition_rules+=("${body}:exec")
                        definition_files+=("$source")
                    fi
                fi
            elif [[ "$line" == *:exec ]]; then
                candidates+=("${line%:exec}")
            elif [[ "$line" == *:deny || "$line" == *:propose ]]; then
                : # Policy rules are not profile grants.
            elif [[ "$line" =~ ^([^[:space:]:]+):([^[:space:]]+)$ ]]; then
                grant_names+=("${BASH_REMATCH[1]}")
                grant_effects+=("${BASH_REMATCH[2]}")
            elif [[ "$line" =~ ^[^[:space:]:]+$ ]]; then
                # Bare grants do not implicitly authorize declared effects.
                grant_names+=("$line")
                grant_effects+=("@no-effects")
            fi
        done < "$source"
    done

    # Named profile :exec entries are grants; concrete command :exec rules are
    # execution rules, not profile definitions, so they are not shown here.
    for candidate in "${candidates[@]}"; do
        is_profile_ref=false
        if [[ "$candidate" == *'*'* || "$candidate" == *'?'* || "$candidate" == *'['* ]]; then
            is_profile_ref=true
        else
            for name in "${definition_names[@]}"; do
                if [[ "$name" == "$candidate" ]]; then
                    is_profile_ref=true
                    break
                fi
            done
        fi
        if [[ "$is_profile_ref" == true ]]; then
            grant_names+=("$candidate")
            grant_effects+=(exec)
        fi
    done

    for ((def_index=0; def_index<${#definition_names[@]}; def_index++)); do
        name="${definition_names[def_index]}"
        effect="${definition_effects[def_index]}"
        rule="${definition_rules[def_index]}"
        allowed=false
        for ((grant_index=0; grant_index<${#grant_names[@]}; grant_index++)); do
            target="${grant_names[grant_index]}"
            granted_effect="${grant_effects[grant_index]}"
            if [[ "$name" == $target ]]; then
                if [[ "$granted_effect" == @no-effects ]]; then
                    [[ "$effect" == none ]] && allowed=true
                elif approval_effect_allows exec "$granted_effect" "$effect"; then
                    allowed=true
                fi
                [[ "$allowed" == true ]] && break
            fi
        done
        source="${definition_files[def_index]}"
        output_key="$name|$effect|$source"
        available=false
        _approve_exec_rule_is_executable "$rule" && available=true
        jq -cn --arg name "$name" --arg effect "$effect" --arg file "$source" \
            --argjson allowed "$allowed" --argjson available "$available" \
            '{name:$name,effect:$effect,file:$file,allowed:$allowed,available:$available}' >> "$tmp"
    done

    if [[ "$format" == json ]]; then
        jq -s 'group_by([.name,.effect,.file]) | map({name:.[0].name,effect:(if .[0].effect == "none" then "-" else .[0].effect end),file:.[0].file,allowed:any(.[];.allowed),available:all(.[];.available)})' "$tmp"
    else
        printf '   %-32s %-16s (%s)\n' 'Name' 'Effects' 'File'
        printf '%s\n' '------------------------------------------------------------------------------------'
        if [[ -s "$tmp" ]]; then
            jq -s 'group_by([.name,.effect,.file]) | .[] | {name:.[0].name,effect:(if .[0].effect == "none" then "-" else .[0].effect end),file:.[0].file,allowed:any(.[];.allowed),available:all(.[];.available)}' "$tmp" |
                jq -r '[ (if .available then (if .allowed then "* " else "  " end) else (if .allowed then "*!" else "! " end) end), .name, .effect, ("(" + .file + ")") ] | @tsv' |
                while IFS=$'\t' read -r marker name effect file; do
                    printf '%s %-32s %-16s %s\n' "$marker" "$name" "$effect" "$file"
                done
        fi
    fi
    rm -f -- "$tmp"
}

_approve_determine_exec_scope() {
    local candidate_scope dir file
    local -a scope_dirs=()
    for candidate_scope in "${SCOPE_ORDER[@]}"; do
        [[ "$candidate_scope" == default ]] && break
        IFS=: read -r -a scope_dirs <<< "${SCOPE_DIRS[$candidate_scope]:-}"
        for dir in "${scope_dirs[@]}"; do
            [[ -n "$dir" ]] || continue
            for file in "$dir"/exec-*.txt; do
                if [[ -f "$file" ]]; then
                    printf '%s\n' "$candidate_scope"
                    return 0
                fi
            done
        done
    done
    printf 'default\n'
}

handle_approve_command() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || "${2:-}" == "-h" || "${2:-}" == "--help" ]]; then
        approve_usage
    fi

    # Consume global flags before determining the command and selected rule type.
    local scope=""
    local scopearg=""
    local approval_type="file"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                approve_usage
                ;;
            --scope)
                scopearg=yes
                if (($# >= 2)) && [[ "$2" != -* ]]; then
                    scope="$2"
                    shift 2
                else
                    scope=""
                    shift
                fi
                ;;
            --type)
                if (($# < 2)); then
                    die "Missing value for --type."
                fi
                approval_type="$2"
                shift 2
                ;;
            *)
                break
                ;;
        esac
    done

    # Resolve the selected type to the backing file and prompt type.
    local approval_filename=""
    local prompt_type="approval"
    case "$approval_type" in
        file)
            approval_filename="file-approval.txt"
            ;;
        exec)
            approval_filename="exec-approval.txt"
            ;;
        exec-*)
            [[ "$approval_type" =~ ^exec-[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "Invalid execution approval type: $approval_type. Expected exec-<name>."
            approval_filename="${approval_type}.txt"
            ;;
        *)
            die "Unknown approval type: $approval_type (expected file, exec, or exec-<name>)."
            ;;
    esac

    local subcmd="${1:-view}"
    shift || true

    # Determine the default scope for the selected rule type. Listing and cache
    # maintenance operate on execution rules across types, so resolve their
    # scope from the execution rule files instead.
    determine_implicit_scope "${approval_filename%.txt}"
    case "$subcmd" in
        list|refresh|verify)
            implicit_scope="$(_approve_determine_exec_scope)"
            ;;
    esac
    if [[ "$scopearg" == "yes" && -z "$scope" ]]; then
        printf '%s\n' "$implicit_scope"
        return
    fi

    # Special default scope handling, matching the management commands' rules.
    if [[ -z "$scope" ]]; then
        case "$subcmd" in
            list)
                if [[ "$implicit_scope" == default ]]; then
                    scope="session"
                else
                    scope="$implicit_scope"
                fi
                ;;
            refresh|verify)
                scope="session"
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
    case "$subcmd" in
        view|list|refresh|verify)
            ;;
        *)
            [[ "$scope" != default ]] || die "The default scope cannot store approval rules."
            ;;
    esac
    load_settings "$scope"

    local filepath="${SCOPE_DIR[$scope]}/${approval_filename}"

    # Materialize inherited definitions before editing, or create an empty
    # local definition when there is nothing to inherit.
    case "$subcmd" in
        append|enable|allow)
            mkdir -p "${SCOPE_DIR[$scope]}"
            if [[ ! -f "$filepath" ]]; then
                local inherited_file
                inherited_file="$(file_for_scope "$scope" "$approval_filename")"
                if [[ -n "$inherited_file" && "$inherited_file" != "$filepath" && -f "$inherited_file" ]]; then
                    cp -- "$inherited_file" "$filepath"
                elif [[ "$approval_type" == file ]]; then
                    prompt_for_scope default "$prompt_type" > "$filepath"
                else
                    : > "$filepath"
                fi
            fi
            subcmd="append"
            ;;
        disable|change|edit)
            mkdir -p "${SCOPE_DIR[$scope]}"
            if [[ ! -f "$filepath" ]]; then
                local inherited_file
                inherited_file="$(file_for_scope "$scope" "$approval_filename")"
                if [[ -n "$inherited_file" && "$inherited_file" != "$filepath" && -f "$inherited_file" ]]; then
                    cp -- "$inherited_file" "$filepath"
                elif [[ "$approval_type" == file ]]; then
                    prompt_for_scope default "$prompt_type" > "$filepath"
                else
                    : > "$filepath"
                fi
            fi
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
            local list_format=text
            if [[ "${1:-}" == --json ]]; then
                list_format=json
                shift
            fi
            if (($# > 0)); then
                die "Usage: maia approve [--scope <scope>] list [--json]"
            fi
            _approve_list_exec_definitions "$scope" "$list_format"
            ;;
        refresh)
            # Cross-type maintenance rebuilds the combined execution rules.
            _approve_compile_exec_cache "$scope" refresh || die "Unable to compile execution approval rules."
            ;;
        verify)
            # Verify the combined execution rules, regardless of --type.
            _approve_compile_exec_cache "$scope" verify || die "Unable to compile execution approval rules."
            ;;
        view|"")
            local effective_file
            effective_file="$(file_for_scope "$scope" "$approval_filename")"
            if [[ -n "$effective_file" && -f "$effective_file" ]]; then
                read_file_by_line "$effective_file"
            elif [[ "$approval_type" == file ]]; then
                prompt_for_scope default "$prompt_type"
            fi
            ;;
        append|edit|change|replace|delete|clear|clearnonotice)
            mkdir -p "${SCOPE_DIR[$scope]}"
            handle_text_file_command "$filepath" "$subcmd" "$@"
            deduplicate_files "$filepath"
            if [[ "$approval_type" == exec || "$approval_type" == exec-* ]]; then
                _approve_compile_exec_cache "$scope" update || die "Unable to compile execution approval rules."
            fi
            ;;
        disable)
            local tmpfile entry line remove
            tmpfile="$(mktemp)"
            while IFS= read -r line || [[ -n "$line" ]]; do
                remove=false
                for entry in "$@"; do
                    if [[ "$line" == "$entry" ]]; then
                        remove=true
                        break
                    fi
                done
                [[ "$remove" == true ]] || printf '%s\n' "$line" >> "$tmpfile"
            done < "$filepath"
            mv "$tmpfile" "$filepath"
            if [[ "$approval_type" == exec || "$approval_type" == exec-* ]]; then
                _approve_compile_exec_cache "$scope" update || die "Unable to compile execution approval rules."
            fi
            ;;
        *)
            die "Unknown approve subcommand: $subcmd"
            ;;
    esac
}
