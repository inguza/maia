#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

config_usage() {
    cat <<'EOF'
USAGE

  maia config [options] <command> [<name>] [<value>]
  maia config [options] [<name>] [<value>]
  maia config

Manage configuration settings for the MAIA tool.

COMMANDS

  list|ls
    List all available configuration keys.

  get [<name>]
    Display the effective merged setting for each key, or only <name> if given.
    Honors the --scope option for restricting to a particular layer.
    Ignores --all.

  set <name> <value>
    Set the configuration key <name> to <value> in the specified scope.
    Ignores --all and.
    Use --effective to target the highest-priority scope where the key is currently defined.

  unset <name>
    Remove <name> from the specified scope, reverting to a lower-level setting
    or default.
    Ignores --all and.
    Use --effective to target the highest-priority scope where the key is currently defined.

  When no command is given it defaults to set when both name and value is provided and
  defaults to get if only name is provided.

OPTIONS

  --scope <scope>
    Specify the configuration layer: session*, workspace, home*, user, or system.

    * Session is the default scope for all types, except policy.

  --type <type>
    Select the configuration type: settings (default), policy, cost or credentials.

  --effective
    For set/unset: target the highest-priority scope where the key is currently defined.
    If the key is not present in any scope, behaves like a normal write (session by default).

  -h, --help
    Show this help message and exit.

EXAMPLES

  maia config list
    List all available configuration keys.

  maia config --type credentials set openai_api_key <value>
    Store an external-service credential in credentials.myl.

  maia config scope model
    Show the scope for the "model" configuration key.

  maia config --scope workspace get
    Show configuration for the workspace scope.

  maia config temperature 0.5
    Set temperature to 0.5 in the default scope.

  maia config --scope user unset stream
    Unset the "stream" key in the user scope.

  maia config
    Show all configuration.

NOTES

  The configuration scopes follow a priority order from most specific to least:
    session, workspace, home, user, system, default.

  The default write scope is session.

  When no command is given it defaults to maia config show to show the
  current active configuration.

  Cost configuration is in \$/1M tokens

  For the configuration key 'default_session_filesets', you may set it using a
  simple comma-separated list instead of JSON. For example:
    maia config set default_session_filesets default,test1
  This will be converted automatically to a JSON array.
EOF
    exit 0
}

CONFIG_FILENAME=settings.myl
CONFIG_SECRET=0
ACTIVE_CONFIG_KEYS=()
ACTIVE_CONFIG_PATTERNS=()

config_key_exists() {
    local name="$1" keys_name="$2" patterns_name="$3" key pattern
    local -n keys="$keys_name"
    local -n patterns="$patterns_name"
    if [[ "$CONFIG_SECRET" == 1 && "$name" =~ ^[a-z0-9_]+$ ]]; then
        return 0
    fi
    for key in "${keys[@]}"; do
        [[ "$name" == "$key" ]] && return 0
    done
    for pattern in "${patterns[@]}"; do
        [[ "$name" == $pattern ]] && return 0
    done
    return 1
}

# Find the highest-priority scope containing a key in the selected config file.
find_highest_scope_with_key() {
    local name="$1"
    local view_scope="${2:-session}"
    local start=false s
    for s in "${SCOPE_ORDER[@]}"; do
	if [[ "$s" == "$view_scope" ]]; then
	    start=true
	fi
	[[ "$start" != true ]] && continue
	[[ "$s" == "default" ]] && continue
	local -a files=()
	mapfile_from_command files files_in_scope "$s" "$CONFIG_FILENAME"
	local file
	for file in "${files[@]}"; do
	    local -A tmpconfig=()
	    myl_load "$file" tmpconfig
	    if [[ -v tmpconfig["$name"] ]] ; then
		printf '%s\n' "$s"
                return 0
            fi
        done
    done
    printf '\n'
    return 1
}

# Helper: return numeric index of a scope in SCOPE_ORDER (0 = highest priority).
scope_index() {
    local scope="$1"
    local i
    for i in "${!SCOPE_ORDER[@]}"; do
	if [[ "${SCOPE_ORDER[$i]}" == "$scope" ]]; then
	    echo "$i"
	    return 0
	fi
    done
    # Unrecognized scope -> large index
    echo 999
    return 1
}

# Helper: returns success (0) if scope $1 is higher priority (more specific) than scope $2
is_scope_higher() {
    local a="$1" b="$2"
    local ia ib
    ia=$(scope_index "$a")
    ib=$(scope_index "$b")
    (( ia < ib ))
}

# Scopes can resolve to the same directory (for example, home and user when
# MAIA_HOME and HOME point to the same location). In that case a shadowing
# warning is misleading because both scopes edit the same configuration file.
scope_storage_is_same() {
    local a="$1" b="$2"
    [[ -v SCOPE_DIR[$a] && -v SCOPE_DIR[$b] ]] || return 1
    [[ "${SCOPE_DIR[$a]}" == "${SCOPE_DIR[$b]}" ]] && return 0
    [[ -d "${SCOPE_DIR[$a]}" && -d "${SCOPE_DIR[$b]}" && "${SCOPE_DIR[$a]}" -ef "${SCOPE_DIR[$b]}" ]]
}

handle_config_command() {
    # If requesting help
    [[ "$1" =~ ^-h|--help$ ]] && config_usage
    [[ "$2" =~ ^-h|--help$ ]] && config_usage
    local filter="normal"
    
    # We'll track whether user provided --scope. Writes default to "session".
    local scope=""
    local scope_given=0
    local write_scope=""
    local view_scope=""
    local effective_flag=0
    local config_type="settings"

    # Parse optional flags
    while [[ $# -gt 0 ]]; do
	case "$1" in
	    --scope)
		[[ -n "${2:-}" ]] || die "Option --scope requires a scope."
		scope="$2"
		scope_given=1
		shift 2
		;;
            --type)
                [[ -n "${2:-}" ]] || die "Option --type requires a type."
                config_type="$2"
                shift 2
                ;;
            --effective)
                effective_flag=1
                shift
                ;;
	    *)
                # For now, treat as normal config keys or subcommands
                break
                ;;
	esac
    done

    if [[ "$scope_given" -eq 1 && "$effective_flag" -eq 1 ]]; then
        die "Cannot combine --scope and --effective"
    fi

    local defaults_array
    local default_scope=session
    local default_view_scope=""
    case "$config_type" in
        settings)
            CONFIG_FILENAME=settings.myl
            CONFIG_SECRET=0
            ACTIVE_CONFIG_KEYS=( "${SETTINGS_KEYS[@]}" )
            ACTIVE_CONFIG_PATTERNS=( 'file_handling_mode_*' 'reasoning_effort_*' 'reasoning_mode_*' 'reasoning_summary_*' 'reasoning_context_*' )
	    ORDER=SCOPE_ORDER
	    defaults_array=DEFAULT_SETTINGS
            ;;
        credentials)
            CONFIG_FILENAME=credentials.myl
            CONFIG_SECRET=1
            ACTIVE_CONFIG_KEYS=( "${CREDENTIAL_KEYS[@]}" )
            ACTIVE_CONFIG_PATTERNS=( '*_token' )
	    ORDER=SCOPE_ORDER
	    defaults_array=EMPTY_CONFIG_DEFAULTS
            ;;
        policy)
            CONFIG_FILENAME=policy.myl
            CONFIG_SECRET=0
            ACTIVE_CONFIG_KEYS=( "${POLICY_KEYS[@]}" )
            ACTIVE_CONFIG_PATTERNS=( '' )
	    ORDER=POLICY_ORDER
	    defaults_array=DEFAULT_POLICY
	    # Policy has a different default scope
	    default_scope=home
	    # System because the scope order is reversed for policy
	    default_view_scope=system
            ;;
        cost)
            CONFIG_FILENAME=cost.myl
            CONFIG_SECRET=0
            ACTIVE_CONFIG_KEYS=( "${COST_KEYS[@]}" )
            ACTIVE_CONFIG_PATTERNS=( 'input_*' 'output_*')
	    ORDER=SCOPE_ORDER
	    defaults_array=DEFAULT_COST
            ;;
        *)
            die "Unknown configuration type '$config_type'. Supported types: settings, policy, cost, credentials."
            ;;
    esac

    if [[ "$config_type" == policy && "$scope_given" -eq 1 &&
          "$scope" != home && "$scope" != system ]]; then
        die "Policy configuration supports only the home and system scopes."
    fi

    # Policy values are written to home by default, but the default view starts
    # at system so it includes every policy layer, including home and libconfig.
    if [[ "$scope_given" -eq 1 ]]; then
        write_scope="$scope"
        view_scope="$scope"
    else
        write_scope="$default_scope"
        view_scope="${default_view_scope:-$default_scope}"
    fi

    # Load the selected settings file into a local array for read operations.
    local -A selected_config=()
    local -A EMPTY_CONFIG_DEFAULTS=()
    [[ "$CONFIG_SECRET" == 1 ]] && defaults_array=EMPTY_CONFIG_DEFAULTS
    load_scoped_myl "$view_scope" "$CONFIG_FILENAME" selected_config "$defaults_array" "$ORDER"

    FILTER_CONFIG_KEYS=()
    local key
    for key in "${!selected_config[@]}"; do
        [[ "$key" =~ ^[a-z0-9_]+$ ]] || continue
        if [[ ! " ${ACTIVE_CONFIG_KEYS[*]} " == *" $key "* ]]; then
            ACTIVE_CONFIG_KEYS+=( "$key" )
        fi
    done
    
    local cmd="$1"
    case "$cmd" in
	list)
	    list_config_keys
	    ;;

	show)
	    shift
	    # Optional name
	    local name="$1"
            show_config "$name" "$view_scope" "$defaults_array"
	    ;;

	get)
	    shift
	    # Optional name
	    local name=""
	    if [[ -n "$1" ]]; then
		name=$1
		shift
	    fi
	    if [ -z "$name" ] ; then
		# Show merged config according to view scope (defaults to session when --scope not given)
	    get_scope_config "" "$view_scope" "$defaults_array"
		return
	    fi
	    if [[ "$name" == --* ]]; then
		die "Invalid configuration key name '$name'. It cannot start with '--'."
	    fi
	    get_scope_config "$name" "$view_scope" "$defaults_array"
	    ;;

	set)
	    shift
	    if [[ ! ${1+x} ]]; then
		error "Name missing."
		config_usage
		exit 1
	    fi
	    if [[ ! ${2+x} ]]; then
		error "Value missing."
		config_usage
		exit 1
	    fi
	    local name="$1"
	    local value="$2"
	    if [[ -z "$name" ]]; then
		error "Name missing."
		config_usage
		exit 1
	    fi
	    if [[ "$name" == --* ]]; then
		die "Invalid configuration key name '$name'. It cannot start with '--'."
	    fi
	    # Special handling for default_session_filesets to convert CSV to JSON array
	    # TODO change
	    if [[ "$name" == "default_session_filesets" ]]; then
		IFS=',' read -r -a fs_array <<< "$value"
		value=$(printf '%s\n' "${fs_array[@]}" | jq -R . | jq -s .)
	    fi

	    # Determine effective target scope for set
	    local target_scope="$write_scope"
	    if [[ "$effective_flag" -eq 1 ]]; then
		local highest=$(find_highest_scope_with_key "$name")
		if [[ -n "$highest" ]]; then
		    target_scope="$highest"
		else
		    target_scope="$write_scope"
		fi
	    fi

	    # If there exists a higher-priority scope that defines this key than the target,
	    # warn the user that changing target_scope will not affect the effective value.
	    local highest_now=$(find_highest_scope_with_key "$name")
	    if [[ -n "$highest_now" ]] && is_scope_higher "$highest_now" "$target_scope" && ! scope_storage_is_same "$highest_now" "$target_scope"; then
		warn "Note: Effective value for '$name' comes from scope '$highest_now'. Changing '$name' in scope '$target_scope' will not affect the effective value."
	    fi

	    set_config "$name" "$value" "$target_scope"
	    ;;

	unset)
	    shift
	    local name=$1
	    if [[ -z "$name" ]]; then
		if [[ -z "$name" ]] ; then
		    error "Name missing.";
		fi
		config_usage
		exit 1
	    fi

	    # Determine effective target scope for unset
	    local target_scope="$write_scope"
	    if [[ "$effective_flag" -eq 1 ]]; then
		local highest
		highest=$(find_highest_scope_with_key "$name")
		if [[ -n "$highest" ]]; then
		    target_scope="$highest"
		else
		    target_scope="$write_scope"
		fi
	    fi

	    # If there exists a higher-priority scope that defines this key than the target,
	    # warn the user that unsetting target_scope will not affect the effective value.
	    local highest_now
	    highest_now=$(find_highest_scope_with_key "$name")
	    if [[ -n "$highest_now" ]] && is_scope_higher "$highest_now" "$target_scope" && ! scope_storage_is_same "$highest_now" "$target_scope"; then
		warn "Note: Effective value for '$name' comes from scope '$highest_now'. Unsetting '$name' in scope '$target_scope' will not affect the effective value."
	    fi

	    unset_config "$name" "$target_scope"
	    ;;

	"")
	    show_config "" "$view_scope" "$defaults_array"
	    ;;

	*)
	    local name="${1:-}"
	    local value="${2-}"
	    if [[ -n "$name" && $# -eq 1 ]] ; then
		debug "Get config"
		get_scope_config "$name" "$view_scope" "$defaults_array"
	    elif (( $# >= 2 )); then
		# Special handling for default_session_filesets to convert CSV to JSON array
		# TODO change
		if [[ "$name" == "default_session_filesets" ]]; then
		    IFS=',' read -r -a fs_array <<< "$value"
		    value=$(printf '%s\n' "${fs_array[@]}" | jq -R . | jq -s .)
		fi

		# Determine target scope (respect --effective)
		local target_scope="$write_scope"
		if [[ "$effective_flag" -eq 1 ]]; then
		    local highest
		    highest=$(find_highest_scope_with_key "$name")
		    if [[ -n "$highest" ]]; then
			target_scope="$highest"
		    else
			target_scope="$write_scope"
		    fi
		fi

		# Warn if a higher-priority scope currently defines the key
		local highest_now
		highest_now=$(find_highest_scope_with_key "$name")
		if [[ -n "$highest_now" ]] && is_scope_higher "$highest_now" "$target_scope" && ! scope_storage_is_same "$highest_now" "$target_scope"; then
		    warn "Note: Effective value for '$name' comes from scope '$highest_now'. Changing '$name' in scope '$target_scope' will not affect the effective value."
		fi

		set_config "$name" "$value" "$target_scope"
	    else
		show_config "" "$view_scope" "$defaults_array"
	    fi
	    ;;
    esac
}

# List available configuration keys
list_config_keys() {
    for k in "${ACTIVE_CONFIG_KEYS[@]}"; do
	echo "$k"
    done
}

# Show effective scope for keys (name optional)
show_config() {
    local name="$1"
    local view_scope="$2"
    local defaults_array="$3"
    printf "%-30s %-10s %s\n" "CONFIG NAME" "SCOPE" "VALUE"
    echo "----------------------------------------------------------------------------"
    local -A tmpconfig=()
    local -A EMPTY_CONFIG_DEFAULTS=()
    [[ "$CONFIG_SECRET" == 1 ]] && defaults_array=EMPTY_CONFIG_DEFAULTS
    load_scoped_myl "$view_scope" "$CONFIG_FILENAME" tmpconfig "$defaults_array" "$ORDER"
    local keys
    if [[ -n "$name" ]]; then
        keys=($name)
    else
        # Sort ACTIVE_CONFIG_KEYS alphabetically
        IFS=$'\n' keys=($(sort <<<"${ACTIVE_CONFIG_KEYS[*]}"))
        unset IFS
    fi
    local key
    for key in "${keys[@]}"; do
        if ! config_key_exists "$key" ACTIVE_CONFIG_KEYS ACTIVE_CONFIG_PATTERNS; then
            continue
        fi
        local found="$(find_highest_scope_with_key "$key" "$view_scope")"
        local value="${tmpconfig[$key]:-}"
        if [[ "$CONFIG_SECRET" == 1 ]]; then
            local env_name="${CREDENTIAL_ENV_VARS[$key]:-}"
            if [[ -n "$found" || -n "$value" ]]; then
                found="${found:-set}"
                printf '%-30s %-10s %s\n' "$key" "$found" '********************************'
            elif [[ -v $env_name && -n "${!env_name}" ]]; then
                printf '%-30s %-10s %s\n' "$key" "env" '********************************'
            else
                found="default"
                printf '%-30s %-10s %s\n' "$key" "$found" '(not set)'
            fi
            continue
        fi
        if [[ -z "$found" ]]; then
            found="default"
        fi
        case "$value" in
	    true|false)
		printf '%-30s %-10s %s\n' "$key" "$found" "$value"
		;;
	    *)
		if [[ "$value" =~ ^[0-9\.]+$ ]]; then
		    printf '%-30s %-10s %s\n' "$key" "$found" "$value"
		else
		    printf '%-30s %-10s "%s"\n' "$key" "$found" "$value"
		fi
		;;
	esac
    done
    echo
    printf "%-30s %s\n" "ENVIRONMENT NAME" "VALUE"
    echo "----------------------------------------------------------------------------"
    # Print environment variables if set, masking sensitive ones
    local env_vars=(
        "MAIA_EDITOR"
        "MAIA_SESSION"
	"MAIA_HOME"
	"MAIA_PLUGIN_PATH"
        "EDITOR"
        "AWS_ACCESS_KEY_ID"
        "AWS_SECRET_ACCESS_KEY"
        "AWS_SESSION_TOKEN"
        "OPENAI_API_KEY"
        "MAIA_CURL_EXTRA_HEADERS"
    )
    local var
    for var in "${env_vars[@]}"; do
        if [[ -n "${!var}" || "$filter" == "all" ]]; then
            local display_value="${!var}"
            case "$var" in
                AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY|AWS_SESSION_TOKEN|OPENAI_API_KEY|MAIA_CURL_EXTRA_HEADERS)
                    display_value="********************************"
                    ;;
		*)
		    display_value="\"$display_value\""
		    ;;
            esac
            printf "%-30s %s\n" "$var" "$display_value"
        fi
    done
}

# Determine the path to config.json for a given scope using SCOPE_DIR
config_file_for_scope() {
    local scope=$1
    # The pseudo-scope default has no on-disk file and cannot be written.
    [[ "$scope" != "default" ]] || die "The default scope cannot store configuration."

    validate_scope "$scope"
    printf '%s/%s\n' "${SCOPE_DIR[$scope]}" "$CONFIG_FILENAME"
}

config_exists() {
    local name="$1"
    local found="no"
    if config_key_exists "$name" ACTIVE_CONFIG_KEYS ACTIVE_CONFIG_PATTERNS; then
        found="yes"
    fi
    if [[ "$found" == "no" ]] ; then
        die "Configuration '$name' does not exist."
    fi
}

# Get effective merged setting for name or all
get_scope_config() {
    local name="$1"
    if [[ -n "$name" ]] ; then
	config_exists "$name"
    fi
    local scope="$2"
    local defaults_array="$3"
    local -A tmpconfig=()
    local -A EMPTY_CONFIG_DEFAULTS=()
    [[ "$CONFIG_SECRET" == 1 ]] && defaults_array=EMPTY_CONFIG_DEFAULTS
    load_scoped_myl "$scope" "$CONFIG_FILENAME" tmpconfig "$defaults_array" "$ORDER"
    if [[ "$CONFIG_SECRET" == 1 ]]; then
        local -a keys_to_show=()
        if [[ -n "$name" ]]; then
            keys_to_show=( "$name" )
        else
            keys_to_show=( "${ACTIVE_CONFIG_KEYS[@]}" )
        fi
        local key env_name masked_value
        for key in "${keys_to_show[@]}"; do
            env_name="${CREDENTIAL_ENV_VARS[$key]:-}"
            if [[ -v tmpconfig["$key"] || ( -n "$env_name" && -v $env_name && -n "${!env_name}" ) ]]; then
                masked_value='********************************'
            elif [[ -n "$name" ]]; then
                masked_value='(not set)'
            else
                continue
            fi
            if [[ -n "$name" ]]; then
                printf '%s\n' "$masked_value"
            else
                printf '%s=%s\n' "$key" "$masked_value"
            fi
        done
    elif [[ -n "$name" ]]; then
        echo "${tmpconfig[$name]}"
    else
        for key in "${!tmpconfig[@]}"; do
            printf '%s=%s\n' "$key" "${tmpconfig[$key]}"
        done
    fi
}

# Set config name to value in given scope
set_config() {
    local name="$1"
    config_exists "$name"
    local value="$2"
    local scope="$3"
    [[ "$CONFIG_SECRET" == 0 || "$scope" != default ]] || die "Credentials cannot be stored in the default scope."
    local file="$(config_file_for_scope "$scope")" || exit 1

    mkdir -p "$(dirname "$file")"
    if [[ "$CONFIG_SECRET" == 1 ]]; then
        local previous_umask
        previous_umask="$(umask)"
        umask 077
        if ! myl_update "$file" "$name" "$value"; then
            umask "$previous_umask"
            die "Unable to write credentials configuration."
        fi
        if ! chmod 600 "$file"; then
            umask "$previous_umask"
            die "Unable to secure credentials configuration file permissions."
        fi
        umask "$previous_umask"
    else
        myl_update "$file" "$name" "$value"
    fi
}

# Unset a configuration key in the given scope
unset_config() {
    local name=$1
    config_exists "$name"
    local scope=$2
    [[ "$CONFIG_SECRET" == 0 || "$scope" != default ]] || die "Credentials cannot be stored in the default scope."

    local file="$(config_file_for_scope "$scope")"

    # If there's no config file at all, nothing to unset
    if [[ ! -e "$file" ]]; then
	warn "No configuration file for scope '$scope' (nothing to unset)"
	return 0
    fi

    local -A tmpconfig
    myl_load "$file" tmpconfig
    # If the key isn't present in that file, nothing to remove
    if [[ ! -v tmpconfig["$name"] ]] ; then
	warn "Key '$name' not set in scope '$scope' (nothing to unset)"
	return 0
    fi

    # Otherwise delete the key and overwrite the file
    myl_delete "$file" "$name"
    if [[ "$CONFIG_SECRET" == 1 ]]; then
        chmod 600 "$file" || die "Unable to secure credentials configuration file permissions."
    fi
    info "Unset '$name' in scope '$scope'"
}
