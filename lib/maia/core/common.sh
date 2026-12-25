#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

. "$MAIA_CORE_LIB_DIR/fast.sh"

# The built-in fallback system prompt
DEFAULT_SYSTEM_PROMPT_TXT="You are a helpful, knowledgeable assistant operating through MAIA, an AI assistant application that may provide additional context and tools. The user will primarily read the assistant response, but can sometimes see tool calls and its output.\n"
DEFAULT_TOOLS_PROMPT_TXT="# Tools\n\n- Multiple tool calls are run in parallel. Tool calls do not receive the results of other tool calls.\n"
DEFAILT_TOOL_INSTR_PROMPT_TXT=""
DEFAULT_TOOLSET_PROMPT_TXT=""
DEFAULT_COMMAND_PROMPT_TXT="# Pre-approved commands and options; option arguments may be supplied. Other forms may require user approval.\n\n"
DEFAULT_EXEC_APPROVAL_PROMPT_DESC=""
DEFAULT_SUMMARIZE_PROMPT_TXT="Create an updated cumulative summary of the conversation. It may already contain a summary of earlier history; use that as the starting point, then incorporate the later messages. Preserve important facts, decisions, preferences, constraints, and unresolved questions. Return only the updated summary. Let the summary start with the heading '#Cumulative summary' followed by the text 'This is a cumulative summary of the previous conversation history.'."
DEFAULT_SKILLS_PROMPT_TXT="# Available skills\n\n"
DEFAULT_SKILLSCONTEXT_PROMPT_TXT="# Skills\n\n"
DEFAULT_SKILLSET_PROMPT_TXT=""
DEFAULT_SKILLSETCONTEXT_PROMPT_TXT=""
DEFAULT_SKILLSET_PROMPT_GEN=""
DEFAULT_SKILLSETCONTEXT_PROMPT_GEN=""
DEFAULT_INSTRUCTIONS_PROMPT_TXT="# Available instructions\n\n"
DEFAULT_INSTRUCTIONSCONTEXT_PROMPT_TXT="# Instructions\n\n"
DEFAULT_EXPLORED_PROMPT_TXT="# Explored paths\n\n"
DEFAULT_TASKS_PROMPT_TXT="# Available tasks\n\n"
DEFAULT_TASKSCONTEXT_PROMPT_TXT="# Tasks\n\n"
# TODO: Get rid of this and instead expand from the default tools prompt
DEFAULT_TOOLSET_PROMPT_JSON="[]"

# Constants related to tools
TOOLS_DIRNAME="tools"
TOOLSET_DEF_EXT=".td"

# Default configuration values
declare -A DEFAULT_SETTINGS=(
    [api_type]="AUTODETECT"
    [api_base_url]="https://api.openai.com"
    [model]="gpt-6-luna"
    [max_output_tokens]=32000
    [max_input_tokens]=64000
    [token_accuracy]=auto
    # Model related parameters
    [temperature]=null
    [top_p]=null
    [max_tool_calls]=null
    # Reasoning related
    [reasoning_effort]=''
    [reasoning_mode]=''
    [reasoning_summary]=''
    [reasoning_context]='current_turn'
    # Logging control
    [http_logging]=false
    [term_loglevel]=NOTICE
    # Interaction controls
    [tool_iteration_limit]=20
    [file_handling_mode]=DEFAULT
    [default_filter]=''
    [send_hook]=''
    [tool_loop_prevent]="file-write file-change file-rm"
    [auto_add_new_files_on_apply]=true
    [prune_mode]=reduce
    [prune_when_applied]=true
    [prune_when_skipped]=true
    # Additional functionality
    [additional_tool_paths]=""
    [additional_skill_paths]=""
    [additional_instruction_paths]=""
    # Some defaults
    [default_profile]=''
    [default_workspace]='__SESSION_WORKSPACE__'
    [default_session_filesets]='__SESSION_NAME__'
    [default_session_extra_send_filesets]=''
    # Policy control
    [default_file_policy]="propose"
    [default_exec_policy]="propose"
    # Tool control
    [mcp_servers]=''
    [max_tool_output]=32768
    [default_allowed_tool_effects]='limited-write'
    [allowed_profiles]='*'
    [agent_session_prefix]='__SESSION_NAME__%'
    [agent_session_allowed]='*'
    [default_agent_tool_allow]="*"
    [default_agent_tool_restrict]="session-*"
    [default_agent_skill_allow]="*"
    [default_agent_skill_restrict]="session"
    [default_agent_skill_remember]="*"
    [default_agent_skill_forget]=""
    [default_agent_instruction_remember]="*"
    [default_agent_instruction_forget]=""
)
SETTINGS_KEYS=( "${!DEFAULT_SETTINGS[@]}" )
readonly SETTINGS_KEYS

# Only the names, no values here. Values are in libconfig dir
declare -A DEFAULT_POLICY=(
    [allow_external_workspaces]=''
    [allow_external_workspace_paths]=''
)
POLICY_KEYS=( "${!DEFAULT_POLICY[@]}" )
readonly POLICY_KEYS

declare -A DEFAULT_COST=(
    [input_gpt_6_sol]=2
    [output_gpt_6_sol]=10
    [input_gpt_6_luna]=0.1
    [output_gpt_6_luna]=0.5
    #
    [input_gpt_5_6_terra]=2.0
    [output_gpt_5_6_terra]=12.0
    [input_gpt_5_6_luna]=0.2
    [output_gpt_5_6_luna]=1.2
    #
    [input_gpt_5_4]=2.5
    [output_gpt_5_4]=15
    [input_gpt_5_4_mini]=0.75
    [output_gpt_5_4_mini]=4.5
    [input_gpt_5_4_nano]=0.2
    [output_gpt_5_4_nano]=1.25
    #
    [input_gpt_4_1]=2
    [output_gpt_4_1]=8
    [input_gpt_4_1_mini]=0.4
    [output_gpt_4_1_mini]=1.6
    [input_gpt_4_1_nano]=0.1
    [output_gpt_4_1_nano]=0.4
)
COST_KEYS=( "${!DEFAULT_COST[@]}" )
readonly COST_KEYS

# Credential keys use the lowercase configuration naming convention. Values
# are exported using the environment variable names expected by API consumers.
CREDENTIAL_KEYS=(
    openai_api_key
    aws_access_key_id
    aws_secret_access_key
    aws_session_token
    maia_curl_extra_headers
)
readonly CREDENTIAL_KEYS
declare -A CREDENTIAL_ENV_VARS=(
    [openai_api_key]=OPENAI_API_KEY
    [aws_access_key_id]=AWS_ACCESS_KEY_ID
    [aws_secret_access_key]=AWS_SECRET_ACCESS_KEY
    [aws_session_token]=AWS_SESSION_TOKEN
    [maia_curl_extra_headers]=MAIA_CURL_EXTRA_HEADERS
)
readonly CREDENTIAL_ENV_VARS
declare -A SETTINGS=()

# Map log levels to numeric priorities
declare -A LOG_PRIORITIES=(
    [DEBUG]=0
    [EXTRA]=1
    [INFO]=2
    [NOTICE]=3
    [WARN]=4
    [ERROR]=5
)

# Scope handling
declare -A SCOPE_DIR
declare -A SCOPE_DIRS
declare -a SCOPE_ORDER=(session profile workspace home user system libconfig default)
# Strict subset of SCOPE_ORDER. The GUI uses a different mechanism to find those paths
declare -a POLICY_ORDER=(system home libconfig default)
declare -a TOOL_SEARCH_ORDER=(install system user home workspace profile session plugins extra)
declare -A TOOL_DIRS
declare -a SKILL_SEARCH_ORDER=(install system user home workspace profile session plugins extra)
declare -A SKILL_DIRS
declare -a INSTRUCTION_SEARCH_ORDER=(install system user home workspace profile session plugins extra)
declare -A INSTRUCTION_DIRS
declare -a TASK_SEARCH_ORDER=(workspace profile session)
declare -A TASK_DIR
declare -a PROFILE_SEARCH_ORDER=(install system user home workspace session plugins extra)
declare -A PROFILE_DIRS

resolve_plugin_paths() {
    local type="$1"
    local toscan="${MAIA_PLUGIN_PATH:-}"
    if [[ -z "$toscan" ]] ; then
        toscan="/etc/maia:${MAIA_PLUGINS_LIB_DIR:-}"
    fi
    local dirs=()
    local path dir

    IFS=: read -ra paths <<< "$toscan"
    for path in "${paths[@]}" ; do
        [[ -d "$path" ]] || continue
        for dir in "$path"/*/ ; do
	    dir="${dir%/}/$type"
            [[ -d "$dir" ]] || continue
            dirs+=("${dir}")
        done
    done

    local IFS=:
    printf '%s' "${dirs[*]}"
}

# Initialize the map of all known scopes to their directories.
# Populates the global associative array SCOPE_DIR with keys:
#   history, project, home, user, system
# Usage: call init_scope_dirs; then access "${SCOPE_DIR[$scope]}"
init_scope_dirs() {
    local data_dir="$(resolve_home_dir)"

    local user_dir="$HOME/.maia"
    SCOPE_DIR=(
	[session]="$(resolve_session_path)"
	[workspace]="$(resolve_workspace_path)"
	[home]="$data_dir"
	[user]="$user_dir"
	[system]="/etc/maia"
	[libconfig]="$MAIA_CONFIG_DIR"
    )
    SCOPE_DIRS=(
	[session]="${SCOPE_DIR[session]}"
	[workspace]="${SCOPE_DIR[workspace]}"
	[home]="${SCOPE_DIR[home]}"
	[user]="${SCOPE_DIR[user]}"
	[system]="${SCOPE_DIR[system]}"
	[libconfig]="${SCOPE_DIR[libconfig]}"
    )
    # Must be done last
    init_profile_search_dirs
    SCOPE_DIR[profile]="$(resolve_profile_path "path")"
    SCOPE_DIRS[profile]="$(resolve_profile_path "paths")"
}

validate_scope() {
    local scope="$1"
    if [[ "$scope" == "default" ]] ; then
	return
    fi
    if [[ ! -v SCOPE_DIR[$scope] ]]; then
	die "Unknown scope: $scope. Valid scopes: ${SCOPE_ORDER[@]}"
    elif [[ -z "${SCOPE_DIR[$scope]}" ]]; then
        die "Scope '$scope' is valid but not available."
    fi
}

# Initialize the map of all known tool paths
# Only call when needed since the jq lookup is a little slow

init_profile_search_dirs() {
    [[ ${PROFILE_SEARCH_DIRS_INITIALIZED:-} ]] && return
    local wsroot="$(resolve_workspace_root)"
    PROFILE_DIRS=(
	[session]="${SCOPE_DIR[session]}/profiles"
	[workspace]="$wsroot/.maia/profiles:${SCOPE_DIR[workspace]}/profiles"
	[home]="${SCOPE_DIR[home]}/profiles"
	[user]="${SCOPE_DIR[user]}/profiles"
	[system]="${SCOPE_DIR[system]}/profiles"
	[install]="${MAIA_PROFILES_LIB_DIR}"
	[plugins]="$(resolve_plugin_paths "profiles")"
	[extra]="$(get_setting additional_profile_paths)"
    )
    PROFILE_SEARCH_DIRS_INITIALIZED=1
}

init_tool_search_dirs() {
    local scope="$1"
    init_profile_search_dirs
    local wsroot="$(resolve_workspace_root)"
    local pscopepaths="$(resolve_profile_path "scope+tools")"
    local pscope="${pscopepaths%%|*}"
    local ppaths="${pscopepaths#*|}"
    TOOL_DIRS=(
	[session]="${SCOPE_DIR[session]}/tools"
	[profile]="$ppaths"
	[workspace]="$wsroot/.maia/tools:${SCOPE_DIR[workspace]}/tools"
	[home]="${SCOPE_DIR[home]}/tools"
	[user]="${SCOPE_DIR[user]}/tools"
	[system]="${SCOPE_DIR[system]}/tools"
	[install]="${MAIA_TOOLS_LIB_DIR}"
	[plugins]="$(resolve_plugin_paths "tools")"
	[extra]="$(get_setting additional_tool_paths)"
    )
    case "$scope" in
	profile)
	    case "$pscope" in
		session)
		    :
		    ;;
		workspace)
		    TOOL_DIRS[session]=""
		    ;;
		*)
		    TOOL_DIRS[workspace]=""
		    TOOL_DIRS[session]=""
		    ;;
	    esac
	    ;;
	workspace)
	    TOOL_DIRS[profile]=""
	    TOOL_DIRS[session]=""
	    ;;
	home|user|system|install|plugins|extra)
	    TOOL_DIRS[workspace]=""
	    TOOL_DIRS[profile]=""
	    TOOL_DIRS[session]=""
	    ;;
	*) # session and ""
	    :
	    ;;
    esac
}

init_skill_search_dirs() {
    local scope="$1"
    init_profile_search_dirs
    local wsroot="$(resolve_workspace_root)"
    local pscopepaths="$(resolve_profile_path "scope+skills")"
    local pscope="${pscopepaths%%|*}"
    local ppaths="${pscopepaths#*|}"
    SKILL_DIRS=(
	[session]="${SCOPE_DIR[session]}/skills"
	[profile]="$ppaths"
	[workspace]="${SCOPE_DIR[workspace]}/skills:$wsroot/skills:$wsroot/.maia/skills"
	[home]="${SCOPE_DIR[home]}/skills"
	[user]="${SCOPE_DIR[user]}/skills"
	[system]="${SCOPE_DIR[system]}/skills"
	[install]="${MAIA_SKILLS_LIB_DIR}"
	[plugins]="$(resolve_plugin_paths "skills")"
	[extra]="$(get_setting additional_skill_paths)"
    )
    case "$scope" in
	profile)
	    case "$pscope" in
		session)
		    :
		    ;;
		workspace)
		    SKILL_DIRS[session]=""
		    ;;
		*)
		    SKILL_DIRS[workspace]=""
		    SKILL_DIRS[session]=""
		    ;;
	    esac
	    ;;
	workspace)
	    SKILL_DIRS[profile]=""
	    SKILL_DIRS[session]=""
	    ;;
	home|user|system|install|plugins|extra)
	    SKILL_DIRS[workspace]=""
	    SKILL_DIRS[profile]=""
	    SKILL_DIRS[session]=""
	    ;;
	*) # session and ""
	    :
	    ;;
    esac
}

init_instruction_search_dirs() {
    init_profile_search_dirs
    local wsroot="$(resolve_workspace_root)"
    INSTRUCTION_DIRS=(
	[session]="${SCOPE_DIR[session]}/instructions"
	[profile]="$(resolve_profile_path "instructions")"
	[workspace]="${SCOPE_DIR[workspace]}/instructions:$wsroot/instructions:$wsroot/.maia/instructions"
	[home]="${SCOPE_DIR[home]}/instructions"
	[user]="${SCOPE_DIR[user]}/instructions"
	[system]="${SCOPE_DIR[system]}/instructions"
	[install]="${MAIA_INSTRUCTIONS_LIB_DIR}"
	[plugins]="$(resolve_plugin_paths "instructions")"
	[extra]="$(get_setting additional_instruction_paths)"
    )
}

init_task_search_dirs() {
    init_profile_search_dirs
    local wsroot="$(resolve_workspace_root)"
    TASK_DIR=(
	[session]="${SCOPE_DIR[session]}/tasks"
	[profile]="$(resolve_profile_path "tasks")"
	[workspace]="${SCOPE_DIR[workspace]}/tasks"
    )
}

# Determine terminal log level from config

# Internal: compare two levels
_should_log() {
    local lvl=$1
    local thr=${TERM_LOGLEVEL}
    local lvl_n=${LOG_PRIORITIES[$lvl]}
    local thr_n=${LOG_PRIORITIES[$thr]}
    # show if lvl_n >= thr_n (i.e. severity >= threshold)
    set +e # Necessary workaround for some installations
    (( lvl_n >= thr_n ))
}

# Log helpers
debug()  { _should_log DEBUG  && echo "[DEBUG] $*" >&2; }
info()   { _should_log INFO  && echo "[INFO] $*" >&2; }
extra()  { _should_log EXTRA  && echo "[EXTRA] $*" >&2; }
notice() { _should_log NOTICE && echo "[NOTICE] $*" >&2; }
warn()   { _should_log WARN   && echo "[WARN] $*" >&2; }
error()  { _should_log ERROR  && echo "[ERROR] $*" >&2; }
die()    { set -e ; error "$*"; exit 1; }

# First-letter uppercase check function
is_first_letter_upper() {
    [[ "$1" =~ ^[A-Z@] ]]
}

# resolve_home_dir from fast.sh

# resolve_home_paths from fast.sh

get_setting() {
    local param="$1"
    local var=""
    if [[ -v SETTINGS["$param"] ]]; then
        var="${SETTINGS[$param]}"
    fi
    printf '%s' "$var"
    return 0
}

get_cost() {
    local param="$1"
    local default="$2"
    local var
    if [[ ! -v COST["$param"] ]] ; then
	var="$default"
    else
	var="${COST[$param]}"
    fi
    printf '%s' "$var"
    return 0
}

# determine_implicit_scope — sets $implicit_scope to the first scope
# (in SCOPE_ORDER) whose ${type}.txt exists, or “default” otherwise.
determine_implicit_scope() {
    local type="$1"
    local ext="txt"
    if [[ -n "${2:-}" ]] ; then
	ext="$2"
    fi

    # look in order, but stop before “default” since it has no directory
    for s in "${SCOPE_ORDER[@]}"; do
	[[ "$s" == "default" ]] && break
	if [[ -f "${SCOPE_DIR[$s]}/${type}.${ext}" ]]; then
	    implicit_scope="$s"
	    return
	fi
    done

    # nothing found on disk use built-in default
    implicit_scope="default"
}

#
# Generic handle functions
#

#
# Generic “list” handler for named scopes (workspace, session, etc.)
#
# $1 = resource key (“workspace” or “session”)
handle_x_list() {
    local x="$1"
    local base="$(resolve_x_base "$x")"
    # Determine the active name
    local active="$(resolve_${x}_name)"
    # Loop over subdirectories in base
    for d in "$base"/*/; do
        [[ -d "$d" ]] || continue
        local name="$(basename "$d")"
	local meta_file="$(resolve_${x}_meta "$name")"
	local statstr=""
	if [[ -n "$meta_file" && ! -f "$meta_file" ]]; then
	    statstr=" (defunct)"
	fi
        # Mark the active one
        if [[ "$name" == "$active" ]]; then
            printf "* %s%s\n" "$name" "$statstr"
        else
            printf "  %s%s\n" "$name" "$statstr"
        fi
    done
}

#
# Generic “delete” handler for named scopes (workspace, session, etc.)
#
# $1 = resource key (“workspace” or “session”)
# $2 = name of the instance to delete
handle_x_delete() {
    local x="$1";    shift
    local name="$1"; shift
    [[ -n "$name" ]] || die "${x^} name required"
    # Don’t delete the active one
    local active
    # Remove the directory
    local dir
    dir="$(resolve_x_path "$x" "$name")"
    if [[ ! -d "$dir" ]] ; then
	warn "${x^} '$name' does not exist"
    else
	rm -rf "$dir"
	notice "Deleted $x '$name'"
    fi
}

#
# Generic “edit” handler for named scopes (workspace, session, etc.)
#
# $1 = resource key (“workspace” or “session”)
# $2 = type of file to edit ("workspace", "session", "history")
# $3 = optional instance name
handle_x_edit() {
    local x="$1";    shift
    local type="$1"; shift
    local name="$1"
    # If no name, use the active one
    if [[ -z "$name" ]]; then
        name="$(resolve_"$x"_name)"
    fi
    # Locate the metadata file
    local meta="$(resolve_x_meta "$x" "$type" "$name")"
    [[ -f "$meta" ]] || die "${x^} '$name' does not exist"
    # Launch the editor
    "${EDITOR:-vi}" "$meta"
}

#
# Generic helper functions
#
# resolve_x_base from fast.sh

# resolve_x_path from fast.sh

# resolve_x_meta from fast.sh

# Shared storage helpers for groups of named resources.
# Group files are stored under $MAIA_HOME/groups/<type>/<name>.txt.
resolve_group_directory() {
    local type="$1"
    [[ "$type" =~ ^[A-Za-z0-9_-]+$ ]] || die "Invalid group resource type '$type'."
    printf '%s/groups/%s' "$(resolve_home_dir)" "$type"
}

validate_group_name() {
    local name="$1"
    [[ -n "$name" ]] || die "Group name is required."
    [[ "$name" =~ ^[A-Za-z0-9_.%+-]+$ ]] || die "Invalid group name '$name'."
    [[ "$name" != "." && "$name" != ".." ]] || die "Invalid group name '$name'."
}

resolve_group_file() {
    local type="$1"
    local name="$2"
    validate_group_name "$name"
    printf '%s/%s.txt' "$(resolve_group_directory "$type")" "$name"
}

# Replace a session name in all session-group files. Prepare each update in a
# temporary file first, then commit the staged changes; roll back committed
# files if a later commit fails.
rename_session_in_groups() {
    local old_name="$1"
    local new_name="$2"
    local dir="$(resolve_group_directory session)"
    [[ -d "$dir" ]] || return 0
    [[ -n "$old_name" && -n "$new_name" && "$old_name" != "$new_name" ]] || {
        error "Invalid session group rename: old and new names must be distinct and non-empty."
        return 1
    }

    local -a files=() staged=() backups=()
    local file tmp backup grep_status
    local preparation_failed=false
    for file in "$dir"/*.txt; do
        [[ -f "$file" ]] || continue
        if grep -Fxq -- "$old_name" "$file"; then
            :
        else
            grep_status=$?
            if ((grep_status == 1)); then
                continue
            fi
            error "Unable to read session group '$file'."
            preparation_failed=true
            break
        fi

        tmp="$(mktemp "${file}.rename.XXXXXX")" || {
            error "Unable to stage session group update in '$file'."
            preparation_failed=true
            break
        }
        if ! cp -p -- "$file" "$tmp"; then
            rm -f -- "$tmp"
            error "Unable to stage session group update in '$file'."
            preparation_failed=true
            break
        fi
        # The shared change operation expects one matching line; normalize
        # existing duplicate entries before invoking it, then deduplicate again
        # in case the new name was already present.
        if ! deduplicate_files "$tmp" ||
            ! (handle_text_file_command "$tmp" change "$old_name" "$new_name") ||
            ! deduplicate_files "$tmp"; then
            rm -f -- "$tmp"
            error "Unable to update session group '$file'."
            preparation_failed=true
            break
        fi
        backup="$(mktemp "${file}.backup.XXXXXX")" || {
            rm -f -- "$tmp"
            error "Unable to prepare rollback for session group '$file'."
            preparation_failed=true
            break
        }
        if ! cp -p -- "$file" "$backup"; then
            rm -f -- "$tmp" "$backup"
            error "Unable to prepare rollback for session group '$file'."
            preparation_failed=true
            break
        fi
        files+=("$file")
        staged+=("$tmp")
        backups+=("$backup")
    done

    if [[ "$preparation_failed" == true ]]; then
        for tmp in "${staged[@]}" "${backups[@]}"; do
            [[ -n "$tmp" ]] && rm -f -- "$tmp"
        done
        return 1
    fi

    local committed=0 i
    for ((i = 0; i < ${#files[@]}; i++)); do
        if ! mv -f -- "${staged[i]}" "${files[i]}"; then
            error "Unable to commit session group update in '${files[i]}'; rolling back prior updates."
            local rollback_failed=false
            local j
            for ((j = committed - 1; j >= 0; j--)); do
                if ! mv -f -- "${backups[j]}" "${files[j]}"; then
                    rollback_failed=true
                    error "Unable to restore session group '${files[j]}'."
                fi
            done
            for ((j = i; j < ${#files[@]}; j++)); do
                rm -f -- "${staged[j]}" "${backups[j]}"
            done
            [[ "$rollback_failed" == false ]] || error "Some session group files may need manual recovery."
            return 1
        fi
        ((committed += 1))
    done

    for backup in "${backups[@]}"; do
        rm -f -- "$backup"
    done
    return 0
}

#
# Shell handling
#

resolve_shell_path() {
    local name="$1"
    if [[ -z "$name" ]]; then
	name="$(resolve_shell_name)"
    fi
    resolve_x_path "shell" "$name"
}

resolve_shell_name() {
    local name="$1"
    if [[ -z "$name" ]]; then
	name="$MAIA_SHELL"
    fi
    if [[ -z "$name" ]]; then
	name="default"
    fi
    echo "$name"
}

resolve_shell_base() { resolve_x_base "shell" ; }

#
# Workspace handling
#

# resolve_workspace_base from fast.sh
# read_session_workspace_raw from fast.sh
# resolve_workspace_name from fast.sh
# resolve_workspace_path from fast.sh
# resolve_workspace_meta from fast.sh

resolve_changes_path() { echo "$(resolve_workspace_path "$1")/changes"; }
# resolve_workspace_root from fast.sh

resolve_workspace_filesets() {
    local ws_name=$1
    local ws_meta="$(resolve_workspace_meta "$ws_name")"
    if [[ -f "$ws_meta" ]] ; then
	notice "DEBUG get '$ws_meta'"
	myl_get "$ws_meta" 'filesets'
    fi
    notice "DEBUG else"
}

# Write workspace.myl with the given path and defaults array
# Arguments:
#   $1 = workspace directory (full path to the workspace folder)
#   $2 = filesystem path for the "path" field
#   $3 = JSON array (as a string) for default_session_filesets
write_workspace_meta() {
    local ws_dir="$1"
    local fs_path="$2"
    local filesets_json="$3"
    local meta="$ws_dir/workspace.myl"

    myl_update "$meta" path "$fs_path"
    myl_update "$meta" filesets "$filesets_json"
}

resolve_logs_dir() {
    echo "$(resolve_session_path)/logs"
}
# resolve_session_base from fast.sh
# resolve_session_name from fast.sh
# If you pass a name, it uses that; otherwise it uses the active session.
# resolve_session_path from fast.sh
# Accepts an optional name, else uses the active session.
# resolve_session_meta from fast.sh
resolve_history_meta() { resolve_x_meta "session" "history" "$1" ; }
# Resolve the workspace name from a session's metadata
resolve_session_workspace() {
    local sess_name="$1"
    local sess_ws_raw="$(read_session_workspace_raw "$sess_name")"
    if [[ -z "$sess_ws_raw" ]]; then
	return
    fi
    echo "$sess_ws_raw"
}

resolve_session_profile() {
    local sess_name="$1"
    local sess_profile_raw="$(read_session_profile_raw "$sess_name")"
    if [[ -z "$sess_profile_raw" ]]; then
	return
    fi
    echo "$sess_profile_raw"
}

#
# Fileset handling
#

resolve_workspace_filesets() {
    local meta="$(resolve_workspace_meta "$1")"
    echo "$(myl_get "$meta" 'filesets')"
}
resolve_workspace_default_session_filesets() {
    local ws_name="$1"
    local ws_meta="$(resolve_workspace_meta "$ws_name")"
    echo "$(myl_get "$ws_meta" 'default_session_filesets')"
}
# Echoes a newline-separated list of basenames (no “.fileset”) for all existing .fileset files.
# consume as: mapfile_from_command EXISTING_FS resolve_all_workspace_filesets "$ws_name"
resolve_all_workspace_filesets() {
    local ws_name="$(resolve_workspace_name "$1")"
    local ws_dir="$(resolve_workspace_path "$ws_name")"
    if [[ -n "$ws_dir" ]]; then
	if [[ ! -d "$ws_dir" ]] ; then
	    die "Workspace directory $ws_dir does not exist."
	fi
	find "$ws_dir" -maxdepth 1 -type f -name '*.fileset' \
	    | sed -e 's|.*/||;s/\.fileset$//;'
    fi
}

# Parse a numeric file line-range selector (N, N-M, N-, or -M).
# A start of 0 means the first line; an end of 0 means end of file.
# Sets FILE_RANGE_START and FILE_RANGE_END; an empty end means unbounded.
parse_file_line_range() {
    local raw="$1"
    local start end
    if [[ "$raw" =~ ^-([0-9]+)$ ]]; then
        start=1
        end=$((10#${BASH_REMATCH[1]}))
        FILE_RANGE_START=$start
        if (( end == 0 )); then
            FILE_RANGE_END=""
        else
            FILE_RANGE_END=$end
        fi
        return 0
    elif [[ "$raw" =~ ^([0-9]+)$ ]]; then
        start=$((10#${BASH_REMATCH[1]}))
        (( start == 0 )) && start=1
        FILE_RANGE_START=$start
        FILE_RANGE_END=$start
        return 0
    elif [[ "$raw" =~ ^([0-9]+)-([0-9]*)$ ]]; then
        start=$((10#${BASH_REMATCH[1]}))
        (( start == 0 )) && start=1
        FILE_RANGE_START=$start
        if [[ -n "${BASH_REMATCH[2]}" ]]; then
            end=$((10#${BASH_REMATCH[2]}))
            if (( end == 0 )); then
                FILE_RANGE_END=""
            else
                FILE_RANGE_END=$end
            fi
        else
            FILE_RANGE_END=""
        fi
        [[ -z "$FILE_RANGE_END" || $FILE_RANGE_END -ge $FILE_RANGE_START ]] || return 1
        return 0
    fi
    return 1
}

# Canonicalize line selectors when remembering files: ranges covering the
# whole file have no selector; a start of 0 becomes 1 and an end of 0 is open.
normalize_file_line_spec() {
    local spec="$1"
    local filepart="${spec%%|*}"
    local filter=""
    [[ "$spec" == *'|'* ]] && filter="|${spec#*|}"
    [[ "$filepart" == *:* ]] || { printf '%s' "$spec"; return; }

    local filepath="${filepart%%:*}"
    local selector="${filepart#*:}"
    if parse_file_line_range "$selector"; then
        local normalized
        if [[ "$selector" == *-* ]]; then
            normalized="$FILE_RANGE_START-"
            [[ -n "$FILE_RANGE_END" ]] && normalized+="$FILE_RANGE_END"
            if [[ "$normalized" == "1-" ]]; then
                printf '%s%s' "$filepath" "$filter"
            else
                printf '%s:%s%s' "$filepath" "$normalized" "$filter"
            fi
        else
            printf '%s:%s%s' "$filepath" "$FILE_RANGE_START" "$filter"
        fi
    else
        printf '%s' "$spec"
    fi
}

add_file_to_fileset_file() {
    local rel_path="$1"
    local fs="$2"
    local fs_basename=$(basename "$fs" .fileset)
    rel_path="$(normalize_file_line_spec "$rel_path")"
    if [[ -z "$rel_path" ]]; then
	warn "Will not add an empty filename to fileset '$fs_basename'."
	return
    fi
    ensure_file_exists "$fs"

    # Compare only local file paths and line selectors for the same file and
    # filter. Other selectors (such as function names) retain exact-match
    # behavior, and entries with different |filters are deliberately separate.
    local incoming_filepart="${rel_path%%|*}"
    local incoming_filter=""
    [[ "$rel_path" == *'|'* ]] && incoming_filter="${rel_path#*|}"
    local incoming_file="${incoming_filepart%%:*}"
    local incoming_range=""
    local incoming_full=false
    [[ "$incoming_filepart" == *:* ]] && incoming_range="${incoming_filepart#*:}"
    local incoming_start="" incoming_end=""
    local comparable=false
    if [[ -z "$incoming_range" && "$incoming_filepart" != *:* ]]; then
        incoming_full=true
    elif [[ -n "$incoming_range" ]] && parse_file_line_range "$incoming_range"; then
        incoming_start=$FILE_RANGE_START
        incoming_end=$FILE_RANGE_END
        comparable=true
    fi

    # A bounded range starting at line 1 that reaches the physical end of the
    # file is the same selection as an unqualified path. Paths in filesets are
    # relative to the workspace root, not necessarily the caller's CWD.
    local workspace_root="$(resolve_workspace_root)" file_line_count=""
    if [[ "$comparable" == true && "$incoming_start" == 1 && -n "$incoming_end" && -n "$workspace_root" && -f "$workspace_root/$incoming_file" ]]; then
        file_line_count="$(awk 'END { print NR + 0 }' "$workspace_root/$incoming_file")"
        if (( incoming_end >= file_line_count )); then
            incoming_full=true
            comparable=false
            rel_path="${incoming_file}${incoming_filter:+|$incoming_filter}"
        fi
    fi

    local line existing_filepart existing_filter existing_file existing_range
    local existing_start existing_end

    # A bare path denotes the whole file. Keep one such entry and remove
    # redundant numeric line ranges for the same path and filter. Do not touch
    # non-numeric selectors or entries with a different filter.
    if [[ "$incoming_full" == true ]]; then
        local has_full=false removed_ranges=0 kept_full=false tmp
        tmp="$(mktemp)"
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            if line_is_comment "$line"; then
                printf '%s\n' "$line" >> "$tmp"
                continue
            fi
            # Keep disabled entries for the file-specific add logic to handle.
            # This shared helper only compacts enabled file selections.
            local existing_value="$line"
            existing_filepart="${existing_value%%|*}"
            existing_filter=""
            [[ "$existing_value" == *'|'* ]] && existing_filter="${existing_value#*|}"
            existing_file="${existing_filepart%%:*}"
            if [[ "$existing_file" == "$incoming_file" && "$existing_filter" == "$incoming_filter" ]]; then
                if [[ "$existing_filepart" == "$incoming_file" ]]; then
                    has_full=true
                    if [[ "$kept_full" == false ]]; then
                        printf '%s\n' "$rel_path" >> "$tmp"
                        kept_full=true
                    fi
                    continue
                elif [[ "$existing_filepart" == *:* ]]; then
                    existing_range="${existing_filepart#*:}"
                    if parse_file_line_range "$existing_range"; then
                        ((removed_ranges += 1))
                        continue
                    fi
                fi
            fi
            printf '%s\n' "$line" >> "$tmp"
        done < "$fs"
        if [[ "$kept_full" == false ]]; then
            printf '%s\n' "$rel_path" >> "$tmp"
        fi
        if [[ "$has_full" == true || $removed_ranges -gt 0 ]]; then
            mv "$tmp" "$fs"
            if [[ "$has_full" == true ]]; then
                notice "'$rel_path' already covers the selection in fileset '$fs_basename'"
            else
                info "Added whole-file entry '$rel_path' and removed redundant ranges from fileset '$fs_basename'"
            fi
        else
            mv "$tmp" "$fs"
            info "'$rel_path' appended to fileset '$fs_basename'"
        fi
        return
    fi

    # For a numeric range, an existing whole-file entry subsumes it. Also
    # compact any stale numeric ranges beside that whole-file entry.
    if [[ "$comparable" == true ]]; then
        local has_full=false
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            existing_filepart="${line%%|*}"
            existing_filter=""
            [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
            if [[ "${existing_filepart%%:*}" == "$incoming_file" && "$existing_filter" == "$incoming_filter" && "$existing_filepart" == "$incoming_file" ]]; then
                has_full=true
                break
            fi
        done < "$fs"
        if [[ "$has_full" == true ]]; then
            local removed_ranges=0 kept_full=false tmp
            tmp="$(mktemp)"
            while IFS= read -r line || [[ -n "$line" ]]; do
                line="$(strip_cr "$line")"
                existing_filepart="${line%%|*}"
                existing_filter=""
                [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
                existing_file="${existing_filepart%%:*}"
                if [[ "$existing_file" == "$incoming_file" && "$existing_filter" == "$incoming_filter" ]]; then
                    if [[ "$existing_filepart" == "$incoming_file" ]]; then
                        if [[ "$kept_full" == false ]]; then
                            printf '%s\n' "${incoming_file}${incoming_filter:+|$incoming_filter}" >> "$tmp"
                            kept_full=true
                        fi
                        continue
                    elif [[ "$existing_filepart" == *:* ]]; then
                        existing_range="${existing_filepart#*:}"
                        if parse_file_line_range "$existing_range"; then
                            ((removed_ranges += 1))
                            continue
                        fi
                    fi
                fi
                printf '%s\n' "$line" >> "$tmp"
            done < "$fs"
            if (( removed_ranges > 0 )); then
                mv "$tmp" "$fs"
            else
                rm -f "$tmp"
            fi
            notice "Whole-file entry for '$incoming_file' already covers '$rel_path' in fileset '$fs_basename'"
            return
        fi
    fi

    # Non-numeric selectors retain exact-match behavior.
    if [[ "$comparable" != true ]]; then
        if grep -Fxq "$rel_path" "$fs"; then
            notice "'$rel_path' already in fileset '$fs_basename'"
            return
        fi
        echo "$rel_path" >> "$fs"
        info "'$rel_path' appended to fileset '$fs_basename'"
        return
    fi

    local overlaps=0 absorbed=0 first_overlap="" merged_start="$incoming_start" merged_end="$incoming_end"
    local -A merged_lines=()
    # Merge overlapping or directly adjacent inclusive ranges. Re-scan after
    # every expansion so a newly joined range can connect to another entry.
    local changed=true
    while [[ "$changed" == true ]]; do
        changed=false
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            [[ -z "$line" || -v merged_lines["$line"] ]] && continue
            existing_filepart="${line%%|*}"
            existing_filter=""
            [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
            existing_file="${existing_filepart%%:*}"
            [[ "$existing_file" == "$incoming_file" && "$existing_filter" == "$incoming_filter" ]] || continue
            [[ "$existing_filepart" == *:* ]] || continue
            existing_range="${existing_filepart#*:}"
            parse_file_line_range "$existing_range" || continue
            existing_start=$FILE_RANGE_START
            existing_end=$FILE_RANGE_END

            # Adjacent inclusive ranges have no gap: 1-4 joins 5-8.
            if [[ -n "$existing_end" ]] && (( existing_end + 1 < merged_start )); then
                continue
            fi
            if [[ -n "$merged_end" ]] && (( merged_end + 1 < existing_start )); then
                continue
            fi

            merged_lines["$line"]=1
            ((overlaps += 1))
            ((absorbed += 1))
            [[ -n "$first_overlap" ]] || first_overlap="$line"
            if (( existing_start < merged_start )); then
                merged_start=$existing_start
            fi
            if [[ -z "$existing_end" || -z "$merged_end" ]]; then
                merged_end=""
            elif (( existing_end > merged_end )); then
                merged_end=$existing_end
            fi
            changed=true
        done < "$fs"
    done

    if (( overlaps > 0 )); then
        local merged_spec
        if [[ "$merged_start" == 1 && -z "$merged_end" ]]; then
            merged_spec="${incoming_file}${incoming_filter:+|$incoming_filter}"
        else
            merged_spec="${incoming_file}:${merged_start}-${merged_end}"
            [[ -n "$incoming_filter" ]] && merged_spec+="|$incoming_filter"
            if [[ "$merged_start" == 1 && -n "$merged_end" && -n "$file_line_count" ]] && (( merged_end >= file_line_count )); then
                merged_spec="${incoming_file}${incoming_filter:+|$incoming_filter}"
            fi
        fi

        # If the existing canonical entry already covers this range, avoid a
        # needless rewrite; otherwise replace all absorbed entries by the union.
        if (( absorbed == 1 )) && [[ "$merged_spec" == "$first_overlap" ]]; then
            notice "Range '$rel_path' is already covered in fileset '$fs_basename'"
            return
        fi

        local tmp="$(mktemp)" inserted=false
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="$(strip_cr "$line")"
            if [[ -v merged_lines["$line"] ]]; then
                if [[ "$inserted" == false ]]; then
                    printf '%s\n' "$merged_spec" >> "$tmp"
                    inserted=true
                fi
            elif [[ "$merged_spec" != *:* && "$line" != "${incoming_file}${incoming_filter:+|$incoming_filter}" ]]; then
                # A union that reaches the end of the file is a whole-file
                # entry; discard all same-filter numeric ranges, even ranges
                # beyond EOF that could not contribute to the union.
                existing_filepart="${line%%|*}"
                existing_filter=""
                [[ "$line" == *'|'* ]] && existing_filter="${line#*|}"
                if [[ "${existing_filepart%%:*}" == "$incoming_file" && "$existing_filter" == "$incoming_filter" && "$existing_filepart" == *:* ]]; then
                    existing_range="${existing_filepart#*:}"
                    if parse_file_line_range "$existing_range"; then
                        continue
                    fi
                fi
                printf '%s\n' "$line" >> "$tmp"
            else
                printf '%s\n' "$line" >> "$tmp"
            fi
        done < "$fs"
        mv "$tmp" "$fs"
        info "Merged range to '$merged_spec' in fileset '$fs_basename'"
        return
    fi

    echo "$rel_path" >> "$fs"
    info "'$rel_path' appended to fileset '$fs_basename'"
}

validate_workspace_exists() {
    local ws_name="$1"
    if [[ -z "$ws_name" ]]; then
        die "No workspace defined. Create one with 'maia workspace create <name>' and set it as the default workspace or assign it to the session."
    fi
    local ws_dir="$(resolve_workspace_path "$ws_name")"
    if [[ ! -d "$ws_dir" ]]; then
        die "Workspace '$ws_name' does not exist. Create it with 'maia workspace create $ws_name' first."
    fi
}

resolve_profile_path() {
    local type="$1"
    local name="${2:-}"
    if [[ -z "$name" ]] ; then
	name="$(resolve_profile_name)"
    fi
    local this="${name%%\%*}"
    for sc in "${PROFILE_SEARCH_ORDER[@]}"; do
        local dir_list="${PROFILE_DIRS[$sc]}" dir=""
        IFS=':' read -ra dirs <<< "$dir_list"
        for dir in "${dirs[@]}"; do
            [[ -d "$dir" ]] || continue
	    local d
            for d in "$dir"/*; do
                [[ -d "$d" ]] || continue
                if [[ -f "$d/profile.myl" ]]; then
                    local profilename=$(basename "$d")
		    profilename="$(strip_cr "$profilename")"
		    if [[ "$this" == "$profilename" ]] ; then
			# We have found the profile directory base
			local output_type="$type"
			local output_prefix=""
			if [[ "$type" == scope+* ]]; then
			    output_type="${type#scope+}"
			    output_prefix="$sc|"
			elif [[ "$type" == scope ]]; then
			    printf '%s' "$sc"
			    return 0
			fi
			case "$output_type" in
			    path)
				printf '%s' "$output_prefix"
				local path="$(dirname $d)/$name"
				path="${path//%/\/profiles\/}"
				printf '%s' "$path"
				;;
			    paths)
				printf '%s' "$output_prefix"
				local paths=
				local path="$(dirname $d)"
				IFS='%' read -ra parts <<< "$name"
				for part in "${parts[@]}"; do
				    path+="/${part}"
				    if [[ -f "$path/profile.myl" ]] ; then
					paths+="${paths:+:}$path"
				    fi
				    path+="/profiles"
				done
				printf '%s' "$paths"
				;;
			    tools|skills|instructions)
				printf '%s' "$output_prefix"
				local paths=
			    local path="$(dirname "$d")"
				IFS='%' read -ra parts <<< "$name"
				for part in "${parts[@]}"; do
				    path+="/${part}"
				    if [[ -d "$path/$type" ]] ; then
					paths+="${paths:+:}$path/$type"
				    fi
				    path+="/profiles"
				done
				printf '%s' "$paths"
				;;
			    *)
				:
				;;
			esac
			return 0
		    fi
		fi
	    done
	done
    done
    return 0
}

profile_allowed_raw() {
    local profile=$1
    shift
    for pattern in "$@" ; do
        [[ "$profile" == $pattern ]] && return 0
    done
    return 1
}

profile_allowed() {
    local profile=$1
    local pattern
    local -a patterns

    read -ra patterns <<< "$(get_setting allowed_profiles)"
    profile_allowed_raw "$profile" "${patterns[@]}"
    return $?
}

validate_profile_exists() {
    local profile_name="$1"
    local profile_dir="$(resolve_profile_path "path" "$profile_name")"
    if [[ ! -d "$profile_dir" ]]; then
	if [[ -n "$profile_name" ]] ; then
            die "Profile '$profile_name' does not exist. Create it with 'maia profile create $profile_name' first."
	else
            warn "No profile defined. Create a profile with 'maia profile create <name>' first and uset or or set <name> to be the default-profile in the configuration."
	fi
    fi
}

# update_session <name> <bootstrap?> <workspace> <profile> <filesets_json>
# - name: session name
# - bootstrap?: "true" to initialize dir+files, "false" to assume exists
# - workspace: workspace name to set
# - profile: profile name to set
# - filesets_json: JSON array string of filesets
update_session() {
    local name="$1"
    shift
    local bootstrap="$1"
    shift
    local ws="$1"
    shift
    local profile="$1"
    shift
    local filesets="$1"
    shift
    local extra_send_filesets="$1"
    shift || extra_send_filesets="[]"

    local dir="$(resolve_session_path)"

    if [[ "$bootstrap" == "true" ]] ; then
        notice "Bootstrapped session '$name'"
	if [[ ! -d "$dir" ]]; then
            mkdir -p "$dir"
            : > "$dir/history.json"
            : > "$dir/outbox.txt"
	fi
    fi
    local meta="$(resolve_session_meta "$name")"
    printf 'workspace: %s\nprofile: %s\nfilesets: %s\nextra_send_filesets: %s\n' \
	   "$ws" "$profile" "$filesets" "$extra_send_filesets" > "$meta"
}

#
# Ensure that the named session exists.
# If no name is passed, uses the active session name.
# If that name is "default" and the session directory is missing, bootstraps it.
# Otherwise, does nothing.
# $1 = optional session name
ensure_session_exists() {
    local name="$(resolve_session_name "$1")"
    if [[ "$name" == "_EMPTY_" ]] ; then
	return
    fi
    local dir="$(resolve_session_path)"
    # If it already exists, nothing to do
    local meta="$(resolve_session_meta "$name")"
    [[ -f "$meta" ]] && return
    # Only auto-create the default session
    if [[ "$name" == "default" ]]; then
	local workspace="$(resolve_session_workspace "$name")"
	local profile="$(resolve_session_profile "$name")"
	if [[ -n "$workspace" ]]; then
	    validate_workspace_exists "$workspace"
	else
	    # Default
	    workspace="$(get_setting default_workspace)"
	    if [[ "$workspace" == "__SESSION_WORKSPACE__" ]] ; then
		local workspace="$(resolve_workspace_name)"
	    fi
	    if [[ "$workspace" == "__SESSION_WORKSPACE__" ]] ; then
		workspace=""
	    fi
	fi
	if [[ -n "$profile" ]] ; then
	    validate_profile_exists "$profile"
	fi
	local filesets_json="$(get_setting default_session_filesets)"
	update_session "default" "true" "$workspace" "$profile" "$filesets_json"
	trigger_event "post-session-create" "default"
    fi
    # For non-default sessions, we now do nothing (no error)
}

# Check history array and migrate if needed.
history_compatibility() {
    local history_file="$1" type version temp

    local version="$(jq -r '.version // empty' "$history_file" 2>/dev/null)"
    if [[ "$version" == 1 ]]; then
	# Ok case
        :
    elif [[ "$version" =~ ^[0-9]+$ ]] && (( version > 1 )); then
        die "History '$history_file' has unsupported version '$version'. Upgrade the software."
    elif [[ -z "$version" ]]; then
        if ! type="$(jq -r 'type' "$history_file" 2>/dev/null)"; then
            die "History '$history_file' is malformed; leaving it untouched."
        fi

        if [[ "$type" == array ]]; then
            acquire_lock "${history_file}.lock" ""

            # Another process may have completed migration while we waited.
            version="$(jq -r '.version // empty' "$history_file" 2>/dev/null)"
            if [[ "$version" == 1 ]]; then
		# Ok case
		:
            elif [[ "$version" =~ ^[0-9]+$ ]] && (( version > 1 )); then
                release_lock "${history_file}.lock"
                die "History '$history_file' has unsupported version '$version'. Upgrade the software."
            else
		if ! type="$(jq -r 'type' "$history_file" 2>/dev/null)"; then
                    release_lock "${history_file}.lock"
                    die "History '$history_file' is malformed; leaving it untouched."
		fi
		if [[ "$type" != array ]]; then
                    release_lock "${history_file}.lock"
                    die "History '$history_file' changed format while waiting for the migration lock; leaving it untouched."
		fi
		# Convert
		temp="$(mktemp "${history_file}.tmp.XXXXXX")"
		if ! jq -f "$MAIA_CORE_LIB_DIR/history-migrate-v1.jq" "$history_file" > "$temp"; then
                    rm -f -- "$temp"
                    release_lock "${history_file}.lock"
                    die "Unable to migrate history '$history_file'; leaving it untouched."
		fi
		if ! mv -f -- "$temp" "$history_file"; then
                    rm -f -- "$temp"
                    release_lock "${history_file}.lock"
                    die "Unable to save migrated history '$history_file'; leaving it untouched."
		fi
		info "Migrated history to version 1: $history_file"
	    fi
	    release_lock "${history_file}.lock"
        else
            die "History '$history_file' has an unrecognized format; leaving it untouched."
        fi
    else
        die "History '$history_file' has an unrecognized format; leaving it untouched."
    fi

    # Remove this deep validation once the version-1 migration has been tested.
    if ! jq -e -f "$MAIA_CORE_LIB_DIR/history-validate-v1.jq" "$history_file" >/dev/null 2>&1; then
        die "History '$history_file' has an invalid version-1 structure or counters; leaving it untouched."
    fi
}

# Ensure an active history file exists in the current format. The _EMPTY_
# pseudo-session intentionally has no history file and is unrelated to format
# compatibility.
ensure_history_exists() {
    local history_file="$1"
    if [[ "$history_file" == *_EMPTY_* ]]; then
        return 0
    fi

    if [[ ! -s "$history_file" ]]; then
	info "Create empty history in $history_file"
        if ! printf '%s\n' '{"version":1,"next_index":{"global":0,"user":0,"assistant":0,"tool":0,"reasoning":0},"entries":[]}' > "$history_file"; then
            die "Unable to initialize history '$history_file'."
        fi
    else
	history_compatibility "$history_file"
    fi
}

ensure_file_exists() {
    local fsf="$1"
    local fs=$(basename $fsf)
    if [ ! -e "$fsf" ] ; then
	info "Auto-create $fs"
	touch "$fsf"
    fi
}

ensure_filesets_exists() {
    local sess_name="$1"
    local workspace="$2"
    local filesets="$3"
    local ws_dir="$(resolve_workspace_path "$workspace")"

    # Expand filesets_json to replace markers like __SESSION_NAME__
    local expanded=$(expand_filesets "$sess_name" "$workspace" "$filesets")
    # Iterate over each fileset in the expanded JSON array and ensure the file exists
    local fs
    for fs in $expanded; do
        ensure_file_exists "$ws_dir/${fs}.fileset"
    done
}

# expand_filesets <workspace_dir> <filesets_json>
# Returns expanded JSON array string with "__WORKSPACE_FILESETS__" replaced by workspace filesets plus any additional entries.
expand_filesets() {
    local sess_name="$(resolve_session_name "$1")"
    local ws_name="$(resolve_workspace_name "$2")"
    local input="$3"
    input="${input/__SESSION_NAME__/${sess_name}}"
    # Get workspace filesets as JSON array string
    local ws_filesets="$(resolve_workspace_filesets "$ws_name")"
    input="${input/__WORKSPACE_FILESETS__/${ws_filesets}}"
    echo "$input"
}

#
# File content extraction
#
get_session_expanded_filesets() {
    local name="$1"
    local session_meta=$(resolve_session_meta "$name")
    if [[ -e "$session_meta" ]] ; then
	local ws_name=$(resolve_session_workspace "$name")
	local ws_meta="$(resolve_workspace_meta "$ws_name")"
	local sess_fs_raw="$(myl_get "$session_meta" 'filesets')"
	local ef="$(expand_filesets "$name" "$ws_name" "$sess_fs_raw")"
	echo "$ef"
    fi
}

get_session_expanded_extra_send_filesets() {
    local name="$1"
    local session_meta=$(resolve_session_meta "$name")
    if [[ -e "$session_meta" ]] ; then
	local ws_name=$(resolve_session_workspace "$name")
	local ws_meta="$(resolve_workspace_meta "$ws_name")"
	local e_s_sess_fs_raw="$(myl_get "$session_meta" 'extra_send_filesets')"
	local esef="$(expand_filesets "$name" "$ws_name" "$e_s_sess_fs_raw")"
	echo "$esef"
    fi
}

apply_default_filter_to_spec() {
    local spec="$1" default_filter="$2"
    # If spec contains | or :, return as is
    if [[ "$spec" == *'|'* || "$spec" == *':'* ]]; then
        echo "$spec"
        return
    fi
    # Load default_filter from config
    if [[ -n "${default_filter}" && "${default_filter}" =~ [^[:space:]] ]]; then
        echo "${spec}|${default_filter}"
    else
        echo "$spec"
    fi
}

session_task_extract() {
    local task_file="$(file_for_scope "session" "taskset.txt")"
    local tmplist="$(mktemp)"
    local tmpmem="$(mktemp)"
    generate_taskset_gen "$task_file" "$tmplist" "$tmpmem"
    echo "# Available tasks"
    if [[ ! -s "$tmplist" ]] ; then
	echo ""
	echo "No available tasks."
	echo ""
    else
	read_file "$tmplist"
    fi
    rm -f "$tmplist"
    echo "# Tasks"
    if [[ ! -s "$tmpmem" ]] ; then
	echo ""
	echo "No tasks."
	echo ""
    else
	read_file "$tmpmem"
    fi
    rm -f "$tmpmem"
}

session_instruction_extract() {
    local allow_file="$(file_for_scope "session" "instructionset.txt")"
    local memory_file="$(file_for_scope "session" "instructionsetcontext.txt")"
    local tmplist="$(mktemp)"
    local tmpmem="$(mktemp)"
    generate_instructionset_gen "session" "$allow_file" "$memory_file" "$tmplist" "$tmpmem"
    echo "# Available instructions"
    if [[ ! -s "$tmplist" ]] ; then
	echo ""
	echo "No available instructions."
	echo ""
    else
	read_file "$tmplist"
    fi
    rm -f "$tmplist"
    echo "# Instructions"
    if [[ ! -s "$tmpmem" ]] ; then
	echo ""
	echo "No instructions."
	echo ""	
    else
	read_file "$tmpmem"
    fi
    rm -f "$tmpmem"
}

session_content_extract() {
    local action="content"
    if [[ "$1" == "--list" ]] ; then
	action="list"
	shift
    elif [[ "$1" == "--listraw" ]] ; then
	action="listraw"
	shift
    fi

    local session="$1"
    shift
    ensure_session_exists "$session"

    # Extract workspace data
    local ws_name=$(resolve_session_workspace "$session")
    # Extract array of fileset names from session meta
    local filesets=$(get_session_expanded_filesets "$session")
    local extra_send_filesets=$(get_session_expanded_extra_send_filesets "$session")
    fileset_content_extract "$action" "$ws_name" $filesets $extra_send_filesets
}

# action workspacename fileset1 fileset2...
fileset_content_extract() {
    local action="$1"
    local ws_name="$2"
    shift 2
    local -a filesets=( "$@" )
    local workspace_root="$(resolve_workspace_root "$ws_name")"
    local ws_root=$(resolve_workspace_path "$ws_name")
    local fs
    local -a fs=( "${filesets[@]}" )
    # Loop over filesets in order
    local -a specs=()
    local -a mcpspecs=()
    local -A seen=()
    local sendset
    local default_filter="$(get_setting default_filter)"
    # MCP support
    local serverscfg="$(get_setting mcp_servers)"
    local -a servers
    IFS="," read -ra servers <<< "$serverscfg"
    declare -A services
    for server in "${servers[@]}" ; do
	local name="${server%%=*}"
	local endpoint="${server#*=}"
	services["$name"]="$endpoint"
    done
    for sendset in "${fs[@]}"; do
	# Resolve path to fileset data file
	local fs_file="$ws_root/${sendset}.fileset"
        [[ -f "$fs_file" ]] || continue
	# Read each line (file spec) in fileset file
	local spec
	while IFS= read -r spec || [[ -n "$spec" ]]; do
	    # Git Bash workaround
	    spec="$(strip_cr "$spec")"
	    # Skip empty lines and comments
	    [[ -z "$spec" || -n "${seen[$spec]}" ]] && continue
            line_is_comment "$spec" && continue
            line_is_disabled "$spec" && continue
	    if [[ "$action" != "list" ]] ; then
		spec=$(apply_default_filter_to_spec "$spec" "$default_filter")
	    fi
	    specs+=("$spec")
	    local name="${spec%%#*}"
	    local endpoint="${services[$name]}"
	    if [[ "$spec" == *'#'* && -n "$endpoint" ]] ; then
		mcpspecs+=("$spec")
	    fi
	    seen[$spec]=1
	done < "$fs_file"
    done

    case "$action" in
	listraw)
	    if [[ -z "$workspace_root" ]]; then
		return
	    fi
	    local spec
	    for spec in "${specs[@]}" ; do
		printf '%s\n' "$spec"
	    done
	    ;;
	list)
	    if [[ -z "$workspace_root" ]]; then
		echo "(no workspace root)"
		return
	    fi
	    echo "$workspace_root:"
	    local spec
	    for spec in "${specs[@]}" ; do
		printf '    %s\n' "$spec"
	    done
	    ;;
	content)
	    if (( ${#mcpspecs[@]} > 0 )); then
		for spec in "${mcpspecs[@]}" ; do
		    local name="${spec%%#*}"
		    local endpoint="${services[$name]}"
		    local uri_and_filter="${spec#*#}"
		    # The complete spec is the cache identity, but a trailing |filter is
		    # applied locally after the resource has been downloaded. Only the
		    # resource URI is sent to the MCP server.
		    local uri="${uri_and_filter}"
		    if [[ "$uri" == *'|'* ]]; then
			uri="${uri%%|*}"
		    fi
		    local cacheid="$(printf '%s' "$spec" | sha256sum | cut -c1-16)"
		    local sessionpath="$(resolve_session_path)"
		    local cache="$sessionpath/cache/$cacheid.mcp"
		    if [[ -d "$sessionpath" ]] ; then
			if [[ ! -e "$sessionpath/cache" ]] ; then
			    mkdir "$sessionpath/cache"
			fi
		    fi
		    if [[ ! -e "$cache" ]] ; then
			info "Caching content of $spec."
			local tmpf="$(mktemp)"
			mcp_content "$spec" "$name" "$endpoint" "$uri" > "$tmpf"
			local status=$?
			if [[ $status -eq 0 ]] ; then
			    mv "$tmpf" "$cache"
			else
			    rm -f "$tmpf"
			    error "Unable to retrieve content."
			fi
		    fi
		done
	    fi
	    # Output workspace root and file specs
	    if (( ${#specs[@]} > 0 )); then
		"$MAIA_CORE_LIB_DIR/extract.pl" --workspace "$workspace_root" --mcpcache "$sessionpath/cache" "${specs[@]}"
	    fi
	    ;;
	*)
	    ;;
    esac
}

#
# Common handling
#

# Ensure a command exists
require_command() {
    if ! command -v "$1" >/dev/null 2>&1; then
	echo "Error: Required command '$1' not found. Please install it." >&2
	exit 1
    fi
}

########################################
# CLI Command Recognition
########################################

is_known_command() {
    case "$1" in
	session|group|workspace|parse|u|user|system|history|h|project|p|fileset|fs|file|f|config|send|s|count|interactive|i|chat|change|c|approve)
	    return 0 ;;
	*)
	    return 1 ;;
    esac
}

edit_file() {
    ${MAIA_EDITOR:-${EDITOR:-vi}} "$1"
}

# Opens the editor for user input and returns the content as a string.
# Returns empty string if the user saved empty content or aborted.
read_text_from_editor() {
    local tmpfile
    tmpfile=$(mktemp "${TMPDIR:-/tmp}/maia-compose-XXXXXX.txt")
    # Pre-fill with an optional template or empty
    : > "$tmpfile"

    edit_file "$tmpfile"
    if [[ ! -s "$tmpfile" ]]; then
        # Empty file, treat as abort
        rm -f "$tmpfile"
        return 1
    fi
    local content=$(read_file "$tmpfile")
    rm -f "$tmpfile"
    printf '%s' "$content"
}

# Resolve snippet file path for given scope and snippet name
# Usage: snippet_file_path <scope> <name>
snippet_file_path() {
    local scope="$1"
    local name="$2"
    if [[ -z "${SCOPE_DIR[$scope]}" ]]; then
	return
    fi
    echo "${SCOPE_DIR[$scope]}/snippets/${name}.txt"
}

# Find the snippet file and scope for a given snippet name and optional scope
# Usage: find_snippet_scope_and_path <name> [<scope>]
# Returns 0 and echoes "<scope>|<filepath>" if found, else returns 1
find_snippet_scope_and_path() {
    local name="$1"
    local scope="$2"
    if [[ -n "$scope" ]]; then
        local file=$(snippet_file_path "$scope" "$name")
        if [[ -f "$file" ]]; then
            echo "$scope|$file"
            return 0
        else
            return 1
        fi
    fi
    for s in "${SCOPE_ORDER[@]}"; do
	[[ "$s" == "default" ]] && continue
        local file=$(snippet_file_path "$s" "$name")
	if [[ $file && -f "$file" ]]; then
            echo "$s|$file"
            return 0
        fi
    done
    return 1
}

# Exported function to check if a given name corresponds to a snippet,
# and if so, output the snippet content.
# Usage: expand_snippet_name <name>
# Returns 0 and echoes snippet content if found; returns 1 otherwise.
expand_snippet_name() {
    local name="$1"
    local found
    if found=$(find_snippet_scope_and_path "$name"); then
        local file="${found#*|}"
        read_file "$file"
        return 0
    fi
    return 1
}

deduplicate_files() {
    local file line
    local -A seen

    for file in "$@"; do
        if [[ -e "$file" ]]; then
            seen=()
            mapfile_from_command lines read_file "$file"

            for line in "${lines[@]}"; do
                [[ "$line" =~ ^[[:space:]]*$ ]] && continue
                [[ -v seen["$line"] ]] && continue
                seen["$line"]=1
                printf '%s\n' "$line"
            done > "${file}.tmp"

            read_file "${file}.tmp" > "$file"
            rm -f "${file}.tmp"
        fi
    done
}

match_single_file() {
    shopt -s nullglob
    local prefix="$1"
    local affix="$2"
    export LC_COLLATE=C
    local files=( "${prefix}"*"${affix}" )
    local file=${files[0]}
    echo $file
}

copy_over() {
    local implicit_scope="$1"
    local prompt_type="$2"
    local filepath="$3"
    if [[ ! -f "$filepath" ]]; then
	local msg=$(prompt_for_scope "$implicit_scope" "$prompt_type")
	if [[ -z "$msg" ]] ; then
	    touch "$filepath"
	else
	    echo "$msg" > "$filepath"
	fi
    fi
}

# Shared file command handler (used by maia user and maia system)
handle_text_file_command() {
    local file="$1"
    shift || true
    local subcmd="${1:-}"
    case "$subcmd" in
        show)
            shift || true
            [[ -f "$file" ]] && read_file_by_line "$file"
            ;;
	edit)
	    shift || true
            if [[ ! -e "$file" ]] ; then
		notice "Creating a new file to edit."
	    fi
	    edit_file "$file"
	    ;;
        append)
            shift || true
            # Loop over args, detect read or compose or edit
            while [[ $# -gt 0 ]]; do
		case "$1" in
		    +read)
			shift
			read_file >> "$file"
			;;
		    +compose)
			shift
			local content
			if content=$(read_text_from_editor); then
			    echo "$content" >> "$file"
			else
			    notice "Compose aborted (empty content)."
			fi
			;;
		    +shell*)
			read -r command xname <<< "$1"
			shift
			local name="$(resolve_shell_name "$xname")"
			local path="$(resolve_shell_path "$name")"
			local shell_output="$path/output"
			local exit_status="$path/exit_status"
			if [[ ! -e "$shell_output" ]] ; then
			    die "No shell output for shell '$name'"
			fi
			echo '# Shell output' >> "$file"
			echo '' >> "$file"
			echo '```text' >> "$file"
			read_file_by_line "$shell_output" >> "$file"
			echo '```' >> "$file"
			if [[ -e "$exit_status" ]] ; then
			    echo "Exit status: ""$(read_file "$exit_status")" >> "$file"
			else
			    echo "The process is still running." >> "$file"
			fi
			echo "" >> "$file"
			;;
		    +run*)
			shopt -s extglob
			local session=$(resolve_session_name)
			local session_meta=$(resolve_session_meta "$session")
			local session_ws=$(resolve_session_workspace "$session")
			local changes_dir="$(resolve_changes_path "$session_ws")"
			local command id
			read -r command id <<< "$1"
			shift
			if [[ -z "$id" ]] ; then
			   local latest="$(ls -t "$changes_dir/$session"/*-"@(finished|failed)".exit_status 2>/dev/null | head -n1)"
			   if [[ -n "$latest" ]] ; then
			       id="${latest##*/}"
			       id="${id%-@(finished|failed).exit_status}"
			   fi
			fi
			if [[ -z "$id" ]] ; then
			    die "No run identity found."
			fi
			local prefix="$changes_dir/$session/$id"
			local shell_output=$(match_single_file "$prefix" .output)
			local exit_status=$(match_single_file "$prefix" .exit_status)
			echo "# Shell execution" >> "$file"
			echo "" >> "$file"
			echo '```text' >> "$file"
			read_file_by_line "$shell_output" >> "$file"
			echo '```' >> "$file"
			echo "Exit status: ""$(read_file "$exit_status")" >> "$file"
			echo "" >> "$file"
			;;
		    +edit)
			shift
			edit_file "$file"
			;;
                    ++*)
                        echo "${1#+}" >> "$file"
                        shift
                        ;;
                    ==*)
                        echo "${1#=}" >> "$file"
                        shift
                        ;;
                    @@*)
                        echo "${1#@}" >> "$file"
                        shift
                        ;;
		    =*)
			# todo strip = from the file
                        local efile="${1#=}"
			if [[ -f "$efile" ]]; then
                            read_file_by_line "$efile" >> "$file"
			else
			    warn "File '$efile' do not exist."
			fi
			shift
			;;
		    *' '*)
                        echo "$1" >> "$file"
			shift
			;;
		    @*)
			local snippet_name="${1#@}"
			shift
			if expanded=$(expand_snippet_name "$snippet_name"); then
			    echo "$expanded" >> "$file"
			else
			    die "Snippet '$snippet_name' not found for explicit @ expansion."
			fi
			;;
		    *)
                        echo "$1" >> "$file"
			shift
			;;
		esac
            done
            ;;
        change)
            shift || true
            [[ $# -eq 2 ]] || die "Usage: change <existing-line> <new-line>"
            local old_line="$1" new_line="$2"
            [[ -n "$old_line" && -n "$new_line" && "$old_line" != *$'\n'* && "$new_line" != *$'\n'* ]] ||
                die "The old and new values for change must each be a non-empty single line."
            [[ -f "$file" ]] || die "Cannot change a line in '$file': file does not exist."
            local tmpfile
            tmpfile="$(mktemp "${file}.tmp.XXXXXX")" || die "Unable to create a temporary file for '$file'."
            local found=0 line
            while IFS= read -r line || [[ -n "$line" ]]; do
                if [[ "$line" == "$old_line" ]]; then
                    found=$((found + 1))
                    printf '%s\n' "$new_line" >> "$tmpfile"
                else
                    printf '%s\n' "$line" >> "$tmpfile"
                fi
            done < "$file"
            if (( found == 0 )); then
                rm -f "$tmpfile"
                die "Line not found in '$file': $old_line"
            elif (( found > 1 )); then
                rm -f "$tmpfile"
                die "Line occurs more than once in '$file'; refusing to change an ambiguous entry: $old_line"
            fi
            mv "$tmpfile" "$file"
            ;;
        replace)
            shift || true
            handle_text_file_command "$file" clearnonotice
            handle_text_file_command "$file" append "$@"
            ;;
	clearnonotice)
            shift || true
	    : > "$file"
	    ;;
        clear)
            shift || true
            if [[ ! -e "$file" ]] ; then
		notice "Nothing to clear"
	    else
		: > "$file"
	    fi
            ;;
        delete)
            shift || true
	    rm -f "$file"
            ;;
        *)
            die "Unrecognized command '$subcmd'"
            ;;
    esac
}

prompt_for_scope() {
    local target="$1" type="$2" ext="txt"
    if [[ -n "${3:-}" ]] ; then
	ext=$3
    fi
    local f="$(file_for_scope "$target" "${type}.${ext}")"
    if [[ -n "$f" ]]; then
	# Git Bash workaround to use sed instead of cat
	read_file "$f"
    else
	local T="${type^^}"
	T="${T//-/_}"
	local E="${ext^^}"
	local var="DEFAULT_${T}_PROMPT_${E}"
	printf '%b' "${!var}"
    fi
}

all_command_exec() {
    local pattern="$1"
    local search_path="$2"

    IFS=: read -ra dirs <<< "$search_path"

    for d in "${dirs[@]}"; do
        for path in "$d"/$pattern; do
            [[ -x "$path" ]] || continue
            printf '%s\n' "$path"
        done
    done
}

command_exec_dir() {
    local tool_cmd="$1"
    local tool_search_path="$2"
    # Find full path to executable without relying on PATH for security reasons
    local tool_exec="${tool_cmd%% *}"
    local command_exec_dir=""
    IFS=: read -ra dirs <<< "$tool_search_path"
    for d in "${dirs[@]}"; do
	if [[ -x "$d/$tool_exec" ]]; then
	    command_exec_dir="$d"
	    break
	fi
    done
    printf "%s" "$command_exec_dir"
}

# IMPORTANT! init_tool_search_dirs must be called before a call to this
build_tool_search_path() {
    local paths=""
    local sep=""
    for scope in "${TOOL_SEARCH_ORDER[@]}"; do
	paths+="${sep}${TOOL_DIRS[$scope]}"
	sep=":"
    done
    echo "${paths}"
}

build_skill_search_path() {
    init_skill_search_dirs
    local paths=()
    local sep=""
    for scope in "${SKILL_SEARCH_ORDER[@]}"; do
	paths+="${sep}${SKILL_DIRS[$scope]}"
	sep=":"
    done
    echo "${paths}"
}

## Config handling

# file_for_scope — starting at $1, walk through SCOPE_ORDER and return
# the first existing <scope>/$2, or an empty string if none found.
file_for_scope() {
    local target="$1"
    local filename="$2"
    local found=false
    for s in "${SCOPE_ORDER[@]}"; do
	# once we hit the target, start checking
	if [[ "$s" == "$target" ]]; then
	    found=true
	fi
	[[ $found != true ]] && continue

	# skip the pseudo-scope “default”
	[[ "$s" == "default" ]] && break
	local -a dirs
	IFS=: read -ra dirs <<< "${SCOPE_DIRS[$s]}"
	for ((i=${#dirs[@]}-1; i>=0; i--)); do
	    local f="${dirs[i]}/$filename"
	    if [[ -f "$f" ]]; then
		echo "$f"
		return 0
	    fi
	done
    done

    # nothing found
    echo ""
    return 1
}

files_in_scope() {
    local target="$1"
    local filename="$2"
    local dir
    [[ "$target" == "default" ]] && return
    IFS=: read -ra dirs <<< "${SCOPE_DIRS[$target]}"
    for dir in "${dirs[@]}"; do
	local f="$dir/$filename"
	if [[ -f "$f" ]]; then
	    echo "$f"
	fi
    done
}

# Load a layered MYL configuration file into a named associative array.
# Arguments: target scope, filename, destination array, optional defaults array.
load_scoped_myl() {
    local target_scope="$1" filename="$2"
    local -n _dst="$3"
    local defaults="${4:-}"
    local -n order="${5:-SCOPE_ORDER}"
    local idx s file
    if [[ -n "$defaults" ]]; then
        copya "$defaults" _dst
    else
        _dst=()
    fi
    for (( idx=${#order[@]}-1; idx>=0; idx-- )); do
        s=${order[idx]}
        [[ "$s" == default ]] && continue
        local -a files=()
        mapfile_from_command files files_in_scope "$s" "$filename"
        for file in "${files[@]}"; do
            myl_load "$file" _dst
        done
        [[ "$s" == "$target_scope" ]] && break
    done
}

load_settings() {
    load_scoped_myl "$1" settings.myl SETTINGS DEFAULT_SETTINGS
    export TERM_LOGLEVEL="$(get_setting 'term_loglevel')"
    PROFILE_SEARCH_DIRS_INITIALIZED=""
    init_scope_dirs
}

load_cost() {
    load_scoped_myl "$1" cost.myl COST DEFAULT_COST
}

# Load credentials separately, mapping lowercase config keys to conventional
# environment variable names. Configured values intentionally override values
# inherited from the environment.
load_credentials() {
    local -A stored=()
    local key env_name
    load_scoped_myl session credentials.myl stored
    for key in "${CREDENTIAL_KEYS[@]}"; do
        env_name="${CREDENTIAL_ENV_VARS[$key]}"
        if [[ -v stored["$key"] ]]; then
            # The credentials file is MAIA's explicit configuration source and
            # intentionally takes precedence over inherited environment values.
            printf -v "$env_name" '%s' "${stored[$key]}"
            export "$env_name"
        fi
    done
}

# Helper to convert environment variable MAIA_CURL_EXTRA_HEADERS into curl -H arguments.
# Supports multiple headers separated by newlines.
# Sets the variables in a named variable from first argument
curl_extra_headers() {
    local hdrs="$MAIA_CURL_EXTRA_HEADERS"
    local -n args="$1"
    if [[ -n "$hdrs" ]]; then
        # Split on newlines, add each as -H "header"
        while IFS= read -r line || [[ -n "$line" ]] ; do
	    line="$(strip_cr "$line")"
            if [[ -n "$line" ]]; then
                args+=( -H "$line" )
            fi
        done <<< "$hdrs"
    fi
}

line_is_comment() {
    [[ "$1" =~ ^[[:space:]]*# ]]
}

line_is_disabled() {
    [[ "$1" =~ ^![[:space:]]+ ]]
}

line_entry_value() {
    local value="$(strip_cr "$1")"
    if line_is_disabled "$value"; then
        value="${value#!}"
        value="${value#${value%%[![:space:]]*}}"
    fi
    printf '%s' "$value"
}

make_glob_from_file() {
    local patternfile="$1" result=''
    if [[ ! -e "$patternfile" ]] ; then
	return
    fi
    while IFS= read -r pattern || [[ -n "$pattern" ]]; do
	pattern="$(strip_cr "$pattern")"
        [[ -z $pattern ]] && continue
        line_is_comment "$pattern" && continue
        line_is_disabled "$pattern" && continue
        [[ -z $pattern ]] && continue
        [[ -n $result ]] && result+='|'
        result+="$pattern"
    done < "$patternfile"
    [[ -n $result ]] && printf '@(%s)' "$result"
}

make_glob_from_var() {
    local pattern='' result=''
    for pattern in "$@" ; do
	[[ -z $pattern ]] && continue
        [[ -n $result ]] && result+='|'
        result+="$pattern"
    done
    [[ -n $result ]] && printf '@(%s)' "$result"
}

read_md_fields() {
    local md="$1"
    shift
    if [[ $# -eq 0 ]]; then
        die "Software error: field missing."
    fi
    if [[ ! -f "$md" ]]; then
        return
    fi

    awk -v fields="$*" '
        BEGIN {
            n = split(fields, wanted, " ")
            inheader = 0
        }
        /^---[[:space:]]*$/ {
            if (!inheader) {
                inheader = 1
            } else {
                exit
            }
            next
        }
        inheader {
            for (i = 1; i <= n; i++) {
                if ($0 ~ "^" wanted[i] ":[ \t]*") {
                    value = $0
                    sub("^[^:]*:[ \t]*", "", value)
                    result[i] = value
                    break
                }
            }
        }
        END {
            for (i = 1; i <= n; i++)
                print result[i]
        }
    ' "$md"
}

read_md_field() {
    local md="$1"
    local field="$2"
    if [[ -z "$field" ]] ; then
	die "Software error: field missing."
    fi
    if [[ ! -f "$md" ]]; then
        return
    fi
    awk '
    BEGIN {desc="" ; inheader=0}
    /^---/ {if (inheader==0) {inheader=1; next} else {inheader=0; exit}}
    inheader && /^'"$field"':[ \t]*(.*)[ \t]*\.?[ \t]*/ {desc=substr($0, index($0,$2))}
    END {print desc}
    ' "$md"
}

# Limitation, do not handle arguments with a newline
expand_glob_files() {
    local patterns=("$@")
    local expanded=()
    local matches=()
    local pat
    shopt -s nullglob
    for pat in "${patterns[@]}"; do
        if [[ "$pat" == *[\*\?\[]* ]]; then
            matches=( $pat )
            if (( ${#matches[@]} > 0 )); then
                expanded+=( "${matches[@]}" )
            else
                expanded+=( "$pat" )
            fi
        else
            expanded+=( "$pat" )
        fi
    done
    shopt -u nullglob

    # Return expanded list on stdout
    printf '%s\n' "${expanded[@]}"
}

# Skill execution

skill_execute() {
    local scope="$1"
    local skill="$2"
    local script="$3"
    shift 3
    local -a args=()
    if ! mapfile_from_command args expand_glob_files "$@" ; then
	error "Expansion of $@ failed."
    else
	skill_execute_no_glob_expansion "$scope" "$skill" "$script" "${args[@]}"
    fi
}

skill_execute_no_glob_expansion() {
    local scope="$1"
    local skill="$2"
    local scriptname="$3"
    shift 3
    local status=1
    local ws_root="$(resolve_workspace_root)"
    # If there is no workspace defined, fallback to current directory
    if [[ -z "$ws_root" ]] ; then
	ws_root="."
    fi
    local -a skillset
    if ! mapfile_from_command skillset prompt_for_scope "$scope" "skillset" ; then
	error "Skillset parse error."
	return 3
    fi
    local allowed_glob=$(make_glob_from_var "${skillset[@]}")
    if [[ -n $allowed_glob && $skill == $allowed_glob ]]; then
        local skill_search_path=$(build_skill_search_path)
	local skill_exec_dir="$(command_exec_dir "$skill/$scriptname" "$skill_search_path")"
	if [[ -z "$skill_exec_dir" ]]; then
	    error "Unable to spawn skill script '$scriptname'. Script not found in skill '$skill'."
	    status=2
	else
	    (
		export PATH="$skill_search_path:$PATH"
		cd "$ws_root"
		echo '' | "$skill_exec_dir/$skill/$scriptname" "$@" 2>&1
	    )
	    status=$?
	    if (( status != 0 )); then
		warn "Skill '$skill/$scriptname' failed (status $status)."
	    fi
	fi
    else
	error "Unable to spawn skill script '$scriptname' since skill '$skill' is not allowed."
	status=1
    fi
    return $status
}

### General safe json modification

json_modify() {
    local file="$1"
    shift
    # We always keep the actual file present in case something tries to
    # read it.
    local tmpfile="${file}.tmp.$$"
    if jq "$@" "$file" > "$tmpfile"; then
        mv "$tmpfile" "$file"
        result=0
    else
        rm -f "$tmpfile"
        result=1
    fi
    return $result
}

exclusive_json_modify() {
    local file="$1"
    shift
    acquire_lock "${file}.lock" ""

    local result
    json_modify "$file" "$@"
    result=$?

    release_lock "${file}.lock"
    return $result
}

### Expiring marker handling
# Remove a marker only if it still contains the value observed by the caller.
# This avoids deleting a newer marker that replaced it in the meantime.
expiring_marker_remove_if_matches() {
    local marker_file="$1" expected_value="$2"
    local current_value
    if ! current_value="$(cat "$marker_file" 2>/dev/null)"; then
        return 1
    fi
    if [[ "$current_value" != "$expected_value" ]]; then
        return 1
    fi
    rm -f -- "$marker_file"
}

# Remove an expiring marker if its numeric expiry has passed.
# Remove only the expired marker observed, preserving any concurrent replacement.
expiring_marker_remove_if_expired() {
    local marker_file="$1"
    local current_expiry now
    if ! current_expiry="$(cat "$marker_file" 2>/dev/null)"; then
        return 1
    fi
    if [[ ! "$current_expiry" =~ ^[0-9]+$ ]]; then
        return 1
    fi
    now="$(date +%s)"
    if (( now < current_expiry )); then
        return 1
    fi
    expiring_marker_remove_if_matches "$marker_file" "$current_expiry"
}

### Lock handling
session_lock_file() {
    local session_dir=$(resolve_session_path)
    echo "$session_dir/lock"
}

release_lock() {
    rm -f "$1"
}

acquire_lock() {
    local lockfile="$1"
    local lockmessage="${2:-Waiting for lock...}"

    while :; do
	local pid=$$
        local now=$(date +%s)
	# pid and start time of the process is stored so we can use that as identifier of the lock owner
	# the process start time does not change during the lifetime of that pid
	local lockdata="lpid: $pid\nlexpiry: $((now + 3600))"
	if [ -e /proc/version ]; then
	    lockdata="$lockdata\nlstart: $(awk '{print $22}' "/proc/$$/stat" 2>/dev/null)"
	fi

        # Atomic acquisition in a subshell
	if ( set -o noclobber; printf '%b\n' "$lockdata" > "$lockfile" ) 2>/dev/null; then
	    return 0
        fi
	# Lock not aquired, see if we can recover or just timeout
        # Lock exists. Read its information.
        if [[ -r "$lockfile" ]]; then
            local -A lock_fields=()
            myl_load "$lockfile" lock_fields 2>/dev/null || true
            local lpid="${lock_fields[lpid]:-}" lexpiry="${lock_fields[lexpiry]:-}" lstart="${lock_fields[lstart]:-}" cstart="-1"
	    if [ -e /proc/version ] ; then
		cstart="$(awk '{print $22}' "/proc/$lpid/stat" 2>/dev/null)"
	    fi

            # Hard expiration: lock is stale regardless of owner.
            if [[ -n "$lexpiry" && "$now" -ge "$lexpiry" ]] ; then
                release_lock "$lockfile"
		continue
	    elif [[ "$cstart" != "-1" && -n "$lstart" &&
			( -z "$cstart" || $cstart -ne $lstart ) ]] ; then
		# If start time of owning pid and start time in lock file is set then check if
		# the owning pid is simply gone (cstart empty) or the start time has changed
		# in such case the process has restarted and can no longer own the lock
                release_lock "$lockfile"
		continue
            fi
        fi

	if [[ -n "$lockmessage" ]] ; then
	   notice "$lockmessage"
	fi
	lockmessage=""
	# Try again
        sleep 1
    done
}
###

### Tool handling
pid_starttime() {
    local pid="$1"
    awk '{print $22}' "/proc/$pid/stat"
}

cleanup_tools()
{
    local file
    if [[ -d "$tool_tmp_dir" ]] ; then
	for file in "$tool_tmp_dir"/*.json; do
            [ -f "$file" ] || continue
            local pid="$(jq -r '.pid // empty' "$file" | read_file)"
            [ -n "$pid" ] && kill "$pid" 2>/dev/null
	done
    fi
}

limit_tool_output() {
    local output_file="$1"
    local tool_call_id="$2"
    local max_tool_output="$3"

    if (( $(wc -c < "$output_file") > max_tool_output )); then
        local log_dir=$(resolve_logs_dir)
        mkdir -p "$log_dir"
        cp "$output_file" "$log_dir/${tool_call_id}.output"

	head -c "$max_tool_output" "$output_file" > "$output_file.limited"
	mv "$output_file.limited" "$output_file"

        printf '...\n... output truncated (maximum size: %d bytes) ...\n' \
            "$max_tool_output" >> "$output_file"
    fi
}

# Tool command, will not produce any output on its own
tool_cmd() {
    local tool_tmp_dir="$1"
    local id="$2"
    local tool_exec_dir="$3"
    local tool_cmd="$4"
    local func_args="$5"

    # If there is no workspace defined, fallback to current directory
    local ws_root="$(resolve_workspace_root)"
    if [[ -z "$ws_root" ]] ; then
	ws_root="."
    fi
    
    # Do the actual tool call (log to files?)
    local args_file="$tool_tmp_dir/$id.args"
    printf '%s\n' "$func_args" > "$args_file"
    # Make sure to quite since we execute with bash -c
    bash -c "cd $(printf '%q' $ws_root); echo '' | $(printf '%q' "$tool_exec_dir")/$tool_cmd 3<$(printf '%q' "$args_file")" > "$tool_tmp_dir/$id.output" 2>&1
    status=$?
    printf '%s\n' "$status" > "$tool_tmp_dir/$id.finished"
    trigger_event "post-job-finish" "$id"
}

tool_fork()
{
    # TODO implement alternative logging depending on who calls it.
    local tool_tmp_dir="$1"
    local id="$2"
    local func_name="$3"
    local func_args="$4"
    local enabled_tools_json="$5"
    local extraprint="$6"
    local status=0
    local tool_cmd=$(jq -r --arg name "$func_name" '.[] | select(.name == $name) | .command' <<<"$enabled_tools_json")
    if [[ -z "$tool_cmd" ]]; then
	error "Unable to spawn tool for $id$extraprint: $func_name($func_args). Tool '$func_name' not found."
	status=1
    else
	local tool_search_path=$(build_tool_search_path)

	# Find full path to executable without relying on PATH for security reasons
	local tool_exec="${tool_cmd%% *}"
	local tool_exec_dir="$(command_exec_dir "${tool_cmd}" "$tool_search_path")"
	
	if [[ -z "$tool_exec_dir" ]]; then
	    error "Unable to spawn tool for $id$extraprint: $func_name($func_args). Executable '$tool_exec' for tool '$func_name' not found in tool search path."
	    status=2
	else
	    # Call the tool in the background. It is important to redirect stdin, stdout and stderr to null so it
	    # is really forked off. Without that bash may wait for it to complete.
	    (
		export PATH="$tool_search_path:$PATH"
		export TOOL_CALL_ID="$id"
		tool_cmd "$tool_tmp_dir" "$id" "$tool_exec_dir" "$tool_cmd" "$func_args"
	    )  </dev/null >/dev/null 2>&1 &
	    local jpid=$!
	    unset TOOL_CALL_ID
	    local starttime="$(pid_starttime "$jpid")"
	    jq -n \
	       --argjson pid "$jpid" \
	       --arg starttime "$starttime" \
	       --arg tool "$func_name" \
	       --arg callid "$id" \
	       --argjson arguments "$func_args" '{
	             pid: $pid,
		     starttime: $starttime,
		     tool: $tool,
		     arguments: $arguments,
		     toolcallid: $callid
		    }' > "$tool_tmp_dir/$id.json"
	fi
    fi
    return $status
}

# MCP
mcp_request_stdio() {
    local name="$1"
    local mcpname="$2"
    local endpoint="$3"
    local commandline="${endpoint#*:}"
    local command
    read -r -a command <<< "$commandline"
    coproc "${command[@]}"
    local mcp_pid=$COPROC_PID
    local mcp_send=${COPROC[1]}
    local mcp_recv=${COPROC[0]}
    local mcp_pid=$COPROC_PID

    if ! [[ "$mcp_pid" =~ ^[0-9]+$ && "$mcp_send" =~ ^[0-9]+$ && "$mcp_recv" =~ ^[0-9]+$ ]]; then
	die "Failed to start MCP server."
    fi
    # Send initialize
    printf '%s\n' \
	   '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"maia","version":"1.0"}}}' \
	   >&${mcp_send}
    # Read initialize response
    if ! IFS= read -r response <&${mcp_recv} ; then
        die "'$mcpname' MCP server returned an empty initialization response."
    fi

    # Tell server initialization is complete
    printf '%s\n' \
	   '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' \
	   >&${mcp_send}

    # Ask for tools. Empty stdin is valid; let the MCP server decide whether
    # an empty request is acceptable.
    IFS= read -r request || :
    printf '%s\n' "$request" >&${mcp_send}
    if ! IFS= read -r response <&${mcp_recv}; then
	die "'$mcpname' MCP server closed the connection without responding"
    fi

    if [[ -z "$response" ]]; then
	die "'$mcpname' MCP server for '$name' returned an empty response"
    fi

    # TODO: Handle CRLF
    printf '%s\n' "$response"

    kill "$mcp_pid" 2>/dev/null
}

mcp_request_http() {
    local name="$1"
    local mcpname="$2"
    local url="$3"

    local headers=$(mktemp) || die "Failed to create temporary file."
    trap 'rm -f "$headers"' EXIT

    # Send initialize
    local uppername="${mcpname^^}"
    local token_var="${uppername}_TOKEN"
    local token="${!token_var}"
    local response
    response=$(
        curl -sS -L \
             -D "$headers" \
             -X POST "$url" \
             -H 'Content-Type: application/json' \
             -H 'Accept: application/json, text/event-stream' \
	     -H "Authorization: Bearer $token" \
             --data \
             '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"maia","version":"1.0"}}}'
            ) || die "MCP initialization error."
    if [[ -z "$response" ]]; then
	rm -f "${headers}"
        die "'$mcpname' MCP server returned an empty initialization response."
    fi
    local http_status=$(
	sed -n 's/^HTTP\/[^ ]* \([0-9][0-9][0-9]\).*/\1/p' "$headers" |
            tail -n 1
	  )
    if [[ "$http_status" != 2* ]]; then
	rm -f "$headers"
	die "'$mcpname' MCP server returned HTTP status $http_status: $response"
    fi
    #cat $headers >&2
    local session_id=$(
        sed -n 's/^[Mm][Cc][Pp]-[Ss][Ee][Ss][Ss][Ii][Oo][Nn]-[Ii][Dd]:[[:space:]]*//p' "$headers" | \
            head -n 1
          )
    session_id="$(strip_cr "$session_id")"
    rm -f "${headers}"
    if [[ -z "$session_id" ]]; then
        die "'$mcpname' MCP server did not return a session ID."
    fi

    # Tell server initialization is complete
    curl -sS -L \
         -X POST "$url" \
         -H 'Content-Type: application/json' \
         -H 'Accept: application/json, text/event-stream' \
	 -H "Authorization: Bearer $token" \
         -H "Mcp-Session-Id: $session_id" \
         --data \
         '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' \
         >/dev/null ||
        die "MCP initialization notification failed."

    # Ask for tools / execute the actual request. Empty stdin is valid; let
    # the MCP server decide whether an empty request is acceptable.
    IFS= read -r request || :

    response=$(
        curl -sS -L \
	     -D "$headers" \
             -X POST "$url" \
             -H 'Content-Type: application/json' \
             -H 'Accept: application/json, text/event-stream' \
	     -H "Authorization: Bearer $token" \
             -H "Mcp-Session-Id: $session_id" \
             --data "$request"
            ) || die "'$mcpname' MCP request failed for '$name'."

    if [[ -z "$response" ]]; then
	rm -f "${headers}"
        die "'$mcpname' MCP server returned an empty response."
    fi
    # TODO: Handle CRLF

    local content_type=$(
	sed -n 's/^[Cc]ontent-[Tt]ype:[[:space:]]*//p' "$headers" |
	    tail -n 1
	  )
    content_type="$(strip_cr "$content_type")"
    rm -f "${headers}"

    case "${content_type%%;*}" in
	application/json)
            # response is already JSON
	    printf '%s\n' "$response"
        ;;
	text/event-stream)
            # parse SSE
	    printf '%s\n' "$response" |
		awk '
		   /^data:/ {
		     sub(/^data:[[:space:]]*/, "")
		     data = data $0
		     next
		   }
		   /^$/ {
		     if (data != "") {
		       print data
		       data = ""
		     }
		   }
		   END {
		     if (data != "") {
		       print data
		     }
		   }
		 '
            ;;
	*)
            die "Unsupported MCP response from '$mcpname' for '$name' Content-Type: $content_type"
            ;;
    esac
}

mcp_request() {
    local name="$1"
    local mcpname="$2"
    local endpoint="$3"
    local eptype="${endpoint%%:*}"
    case "$eptype" in
	stdio)
	    # Inherits stdin and stdout
	    mcp_request_stdio "$name" "$mcpname" "$endpoint"
	    ;;
	https)
	    # Inherits stdin and stdout
	    mcp_request_http "$name" "$mcpname" "$endpoint"	    
	    ;;
	*)
	    :
	    die "Endpoint type '$eptype' not implemented."
	    ;;
    esac
}

mcp_content() {
    local name="$1"
    local mcpname="$2"
    local endpoint="$3"
    local uri="$4"
    jq -c -n \
       --arg uri "$uri" \
    '{
        jsonrpc: "2.0",
        id: 1,
        method: "resources/read",
        params: {
            uri: $uri
        }
    }' \
	| mcp_request "$name" "$mcpname" "$endpoint" \
	| jq -r '
            .result.contents[]
            | select(.text != null)
            | .text
	    '
}

### Task handling
get_all_ordered_task_names() {
    local type="$1"
    declare -A seen=()
    local sc
    for sc in "${TASK_SEARCH_ORDER[@]}"; do
        local dir_list="${TASK_DIR[$sc]}" dir=""
	local dirs
        IFS=':' read -ra dirs <<< "$dir_list"
        for dir in "${dirs[@]}"; do
            [[ -d "$dir" ]] || continue
            local d
            for d in "$dir"/private-*.myl "$dir"/shared-*.myl; do
                [[ -f "$d" ]] || continue
                local task="$(myl_get "$d" "task")"
                [[ -n "$task" && ! -v seen["$task"] ]] || continue
                seen["$task"]=1
                if [[ "$type" == "file" ]]; then
                    echo "$task $d"
                else
                    echo "$task"
                fi
            done
        done
    done
}

### Instruction handling
get_all_ordered_instruction_names() {
    local type="$1"
    declare -A seen=()
    local sc
    for sc in "${INSTRUCTION_SEARCH_ORDER[@]}"; do
        local dir_list="${INSTRUCTION_DIRS[$sc]}" dir=""
        IFS=':' read -ra dirs <<< "$dir_list"
        for dir in "${dirs[@]}"; do
            [[ -d "$dir" ]] || continue
	    local d
            for d in "$dir"/*; do
                [[ -d "$d" ]] || continue
                if [[ -f "$d/INSTRUCTION.md" ]]; then
                    local instructionname=$(basename "$d")
		    instructionname="$(strip_cr "$instructionname")"
                    if [[ -z "${seen[$instructionname]}" ]]; then
                        seen["$instructionname"]=1
			if [[ "$type" == "file" ]] ; then
			    echo "$instructionname $d/INSTRUCTION.md"
			else
			    echo "$instructionname"
			fi
                    fi
                fi
            done
        done
    done
}

md_content_convert() {
    local name="$1"
    local desc="$2"
    local file="$3"
    local extralevel="$4"
    echo
    printf "##${extralevel} %s\n" "$name - $desc"
    sed -n '/^---$/,/^---$/d; s/^#/###'"${extralevel}"'/g; p' "$instructionfile"
    echo
}

pattern_found_in_list() {
    local pattern="$1"
    shift
    local item
    for item in "$@" ; do
	[[ $item == $pattern ]] && return 0
    done
    return 1
}

patterns_match_list() {
    local mode="$1"
    local patterns="$2"
    shift 2
    local pattern
    local -a patterns_array positive_patterns negative_patterns
    read -r -a patterns_array <<< "$patterns"

    for pattern in "${patterns_array[@]}"; do
        if [[ "$pattern" == !* ]]; then
            pattern="${pattern#!}"
            [[ -n "$pattern" ]] && negative_patterns+=("$pattern")
        else
            positive_patterns+=("$pattern")
        fi
    done

    # A negative pattern is an exclusion: no value may match it.
    for pattern in "${negative_patterns[@]}"; do
        if pattern_found_in_list "$pattern" "$@"; then
            return 1
        fi
    done

    # With only exclusions, the condition passes if none matched.
    ((${#positive_patterns[@]} > 0)) || return 0

    if [[ "$mode" == any ]]; then
        for pattern in "${positive_patterns[@]}"; do
            pattern_found_in_list "$pattern" "$@" && return 0
        done
        return 1
    fi

    for pattern in "${positive_patterns[@]}"; do
        pattern_found_in_list "$pattern" "$@" || return 1
    done
    return 0
}

any_patterns_found_in_list() {
    local patterns="$1"
    shift
    patterns_match_list any "$patterns" "$@"
}

all_patterns_found_in_list() {
    local patterns="$1"
    shift
    patterns_match_list all "$patterns" "$@"
}

generate_path_instructions_header() {
    # Important globally declared
    if [[ -n "${path_instructions_header}" ]] ; then
	echo ""
	echo "${path_instructions_header}"
	echo ""
	path_instructions_header=""
    fi
}

generate_instructionset_gen() {
    local scope="$1"
    local instructionset_file="$2"
    local instructionset_context_file="$3"
    local avail_file="$4"
    local loaded_file="$5"
    local no_tools="${6:-false}"
    local model="${7:-}"

    local ws_root="$(resolve_workspace_root)"
    local sessionname="$(resolve_session_name)"
    local instructionsdata="$(get_all_ordered_instruction_names "file")"
    local allowed_glob="$(make_glob_from_file "$instructionset_file")"
    local memory_glob="$(make_glob_from_file "$instructionset_context_file")"
    local -a tools
    if [[ "$no_tools" != true ]] ; then
	local enabled_tools_json=$(prompt_for_scope "session" "toolset" "json")
	mapfile_from_command tools jq -r '.[].name' <<< "$enabled_tools_json"
    fi

    # file -> true
    local -A loaded_instructions
    local -a files
    if [[ -n "$ws_root" ]]; then
	local filespecs
	mapfile_from_command filespecs session_content_extract --listraw "$sessionname"
	local file
	for file in "${filespecs[@]}" ; do
	    [[ -z "$file" ]] && continue
	    file="${file%%[:|]*}"
	    files+=("$file")
	done
    fi

    rm -f "$loaded_file" "$avail_file"
    : > "$loaded_file"
    : > "$avail_file"
    while IFS=' ' read -r instruction instructionfile; do
	# In case of empty data
	[[ -n "$instruction" ]] || continue

	local fields
	mapfile_from_command fields read_md_fields "$instructionfile" description any-path any-tool all-path all-tool autoload loadable any-model all-model
	local desc="${fields[0]}"
	local any_path="${fields[1]}"
	local any_tool="${fields[2]}"
	local all_path="${fields[3]}"
	local all_tool="${fields[4]}"
	local autoload="${fields[5]}"
	local loadable="${fields[6]}"
	local any_model="${fields[7]}"
	local all_model="${fields[8]}"

	# The allow list is the model's access boundary. Do not reveal an
	# instruction's name or description unless it is allowed at this scope.
	if [[ "$loadable" == true ]] ; then
	    [[ -n "$allowed_glob" && "$instruction" == $allowed_glob ]] || continue
	fi

	# Explicit memory only applies to instructions which are also allowed.
	if [[ -n "$memory_glob" && "$instruction" == $memory_glob ]]; then
	    md_content_convert "$instruction" "$desc" "$instructionfile" >> "$loaded_file"
	    loaded_instructions["$instructionfile"]=1
	    continue
	fi

	local remember=false
	if [[ "$autoload" == true ]] ; then
	    remember=true
	fi
	if [[ "$remember" == true && -n "$any_path" ]] ; then
	    if ! any_patterns_found_in_list "$any_path" "${files[@]}" ; then
		remember=false
	    fi
	fi
	if [[ "$remember" == true && -n "$any_tool" ]] ; then
	    if ! any_patterns_found_in_list "$any_tool" "${tools[@]}" ; then
		remember=false
	    fi
	fi
	if [[ "$remember" == true && -n "$all_path" ]] ; then
	    if ! all_patterns_found_in_list "$all_path" "${files[@]}" ; then
		remember=false
	    fi
	fi
	if [[ "$remember" == true && -n "$all_tool" ]] ; then
	    if ! all_patterns_found_in_list "$all_tool" "${tools[@]}" ; then
		remember=false
	    fi
	fi
	if [[ "$remember" == true && -n "$any_model" ]] ; then
	    if ! any_patterns_found_in_list "$any_model" "$model" ; then
		remember=false
	    fi
	fi
	if [[ "$remember" == true && -n "$all_model" ]] ; then
	    if ! all_patterns_found_in_list "$all_model" "$model" ; then
		remember=false
	    fi
	fi
	if [[ "$remember" == true ]] ; then
	    md_content_convert "$instruction" "$desc" "$instructionfile" >> "$loaded_file"
	    loaded_instructions["$instructionfile"]=1
	elif [[ -z "$loadable" || "$loadable" == true ]] ; then
	    printf '* %s - %s\n' "$instruction" "$desc" >> "$avail_file"
	fi
    done <<< "$instructionsdata"
    if [[ -z "$ws_root" ]] ; then
	return
    fi
    
    # Important globally declared
    path_instructions_header='## Path-based instructions'

    local instructionfile="$ws_root/MAIA.md"
    if [[ -s "$instructionfile" ]] ; then
	loaded_instructions["/"]=1
	desc=$(read_md_field "$instructionfile" "description")
	generate_path_instructions_header >> "$loaded_file"
	md_content_convert "/" "$desc" "$instructionfile" "#" >> "$loaded_file"
    fi
    for file in "${files[@]}" ; do
	# Find MAIA.md files for this path
	local parts
	IFS=/ read -ra parts <<< "$file"
	local part
	local rpath=""
	for part in "${parts[@]}" ; do
	    rpath="${rpath:+$rpath/}$part"
	    [[ -v loaded_instructions["$rpath/"] ]] && continue
	    instructionfile="$ws_root/$rpath/MAIA.md"
	    if [[ -s "$instructionfile" ]] ; then
		loaded_instructions["$rpath/"]=1
		desc=$(read_md_field "$instructionfile" "description")
		generate_path_instructions_header >> "$loaded_file"
		md_content_convert "$rpath/" "$desc" "$instructionfile" "#" >> "$loaded_file"
	    fi
	done
    done
}

generate_taskset_gen() {
    local taskset_file="$1"
    local avail_file="$2"
    local loaded_file="$3"

    local tasksdata="$(get_all_ordered_task_names "file")"
    local memory_glob=$(make_glob_from_file "$taskset_file")

    rm -f "$loaded_file" "$avail_file"
    : > "$loaded_file"
    : > "$avail_file"
    while IFS=' ' read -r task taskfile; do
	# In case of empty data
	[[ -n "$task" ]] || continue
        if [[ -n "$memory_glob" && $task == $memory_glob ]]; then
	    myl_pretty "$taskfile" "task" "#" >> "$loaded_file"
	    echo "" >> "$loaded_file"
	else
	    printf '* %s\n' "$task" >> "$avail_file"
	fi
    done <<< "$tasksdata"
}

### 120-10*2-25-10=65
shorten_args() {
    local args="$1"
    local len=${#args}
    if (( len >= 64 )); then
        echo "${args:0:61}..."
    else
        echo "$args"
    fi
}

shorten_callid() {
    local callid="$1"
    echo "${callid:0:9}..."
}

random_string() {
    local length="$1"
    local chars='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
    local i
    local string=""
    for ((i=0; i<$length; i++)); do
	string+="${chars:RANDOM%${#chars}:1}"
    done
    printf '%s' "$string"
}

### Event handling

hook_execute() {
    local hookcmd="$1"
    local event="$2"
    local extrapath="$3"
    shift 3
    (
	if [[ -n "$extrapath" ]] ; then
	    export PATH="$extrapath:$PATH"
	fi
	"$hookcmd" "$event" "$@"
    )
    local status=$?

    if (( status != 0 )); then
        warn "Hook '$hookcmd' failed for event '$event' (status $status)."
    fi

    # Make sure this call do not terminate the caller
    return 0
}

# Execute executable hook files from one event directory. The associative
# array named by $4 prevents the same shared directory hook from running more
# than once when several enabled objects come from that directory.
execute_event_hooks_in_dir() {
    local event_dir="$1"
    local event="$2"
    local extrapath="$3"
    local seen_name="$4"
    shift 4
    local -n _seen_event_hooks_ref="$seen_name"
    local hook
    for hook in "$event_dir"/*.hook; do
        [[ -f "$hook" && -x "$hook" ]] || continue
        [[ -v _seen_event_hooks_ref["$hook"] ]] && continue
        _seen_event_hooks_ref["$hook"]=1
        hook_execute "$hook" "$event" "$extrapath" "$@"
    done
}

trigger_event() {
    local event="$1"
    shift
    local -a data=("$@")
    local -A seen_hooks=()
    local hook source owner_dir cache_file plugin_hooks_dir

    # First look up built-in hooks.
    execute_event_hooks_in_dir "${MAIA_HOOKS_LIB_DIR}/$event" "$event" "" seen_hooks "${data[@]}"

    # The .list files contain the enabled tool-definition and skill source
    # files. Their parent directories are the corresponding tool/skill roots.
    local toolset_file="$(file_for_scope session "toolset.txt")"
    if [[ -n "$toolset_file" ]]; then
        cache_file="${toolset_file%.txt}.list"
        if [[ -f "$cache_file" ]]; then
            while IFS= read -r source || [[ -n "$source" ]]; do
                [[ -n "$source" && -f "$source" ]] || continue
                owner_dir="$(dirname -- "$source")"
                execute_event_hooks_in_dir "$owner_dir/hooks/$event" "$event" "$owner_dir" seen_hooks "${data[@]}"
            done < "$cache_file"
        fi
    fi

    local skillset_file="$(file_for_scope session "skillset.txt")"
    if [[ -n "$skillset_file" ]]; then
        cache_file="${skillset_file%.txt}.list"
        if [[ -f "$cache_file" ]]; then
            while IFS= read -r source || [[ -n "$source" ]]; do
                [[ -n "$source" && -f "$source" ]] || continue
                owner_dir="$(dirname -- "$source")"
                execute_event_hooks_in_dir "$owner_dir/hooks/$event" "$event" "$owner_dir" seen_hooks "${data[@]}"
            done < "$cache_file"
        fi
    fi

    # Plugins are always eligible, so discover their hook roots directly rather
    # than maintaining an allowlist cache for them.
    local plugin_hooks="$(resolve_plugin_paths "hooks")"
    local -a plugin_hooks_dirs=()
    IFS=: read -ra plugin_hooks_dirs <<< "$plugin_hooks"
    for plugin_hooks_dir in "${plugin_hooks_dirs[@]}"; do
        [[ -n "$plugin_hooks_dir" ]] || continue
        execute_event_hooks_in_dir "$plugin_hooks_dir/$event" "$event" "$(dirname -- "$plugin_hooks_dir")" seen_hooks "${data[@]}"
    done
}

init_scope_dirs
