#!/usr/bin/env bash
#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

set -euo pipefail

source "$(dirname "$0")/common.sh"

test_start

common_setup_output_dir
setup_maia_home

run_config_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_config_${test_id}" $MAIA config "$@"
}

# Test help output
run_config_cmd "help" --help

# Test list config keys
run_config_cmd "list" list

# Test list cost related config keys
run_config_cmd "list_cost" --type cost list

unset AWS_ACCESS_KEY_ID
unset AWS_SECRET_ACCESS_KEY
unset AWS_SESSION_TOKEN
unset OPENAI_API_KEY
# Test show config (no args)
run_config_cmd "show" 

export AWS_ACCESS_KEY_ID="dummy1"
export AWS_SECRET_ACCESS_KEY="dummy2"
export AWS_SESSION_TOKEN="dummy3"
export OPENAI_API_KEY="dummy4"
# Test show config (no args)
run_config_cmd "show_env"

# Test show config (no args)
run_config_cmd "show_cost" --type cost

# Test get all config keys (default)
run_config_cmd "get_all" get
run_config_cmd "impl_get_all"

# Test get a specific key
run_config_cmd "get_key" get model

# Test get config keys with scope filter
run_config_cmd "get_scope_home" --scope home get

# Test set a config key (default scope: home)
run_config_cmd "set_key" set temperature 0.5

# Test get after set (should reflect new value)
run_config_cmd "get_temperature" get temperature

# Test unset a config key (default scope: home)
run_config_cmd "unset_key" unset temperature

# Test get after unset (should revert to default or lower scope)
run_config_cmd "get_temperature_after_unset" get temperature

# Test set a config key with explicit scope
run_config_cmd "set_key_home" --scope home set temperature 0.7

# Test get with explicit scope home
run_config_cmd "get_key_home" --scope home get temperature

# Test unset with explicit scope home
run_config_cmd "unset_key_home" --scope home unset temperature

# Test default behavior: no command with name and value sets, with name only gets
run_config_cmd "default_set" temperature 0.3
run_config_cmd "show_after_set"
run_config_cmd "default_get" temperature

# Empty strings are values, not missing arguments.
run_config_cmd "set_empty_value" set agent_session_prefix ""
run_config_cmd "get_empty_value" get agent_session_prefix
run_config_cmd "default_set_empty_value" agent_session_prefix ""

run_config_cmd "show_credentials" --type credentials show

# Home and user scopes may share the same physical directory. Their writes
# then target the same file, so changing one scope must not emit a shadowing warning.
SAVED_HOME="$HOME"
SAVED_MAIA_HOME="${MAIA_HOME-}"
MAIA_HOME_WAS_SET="${MAIA_HOME+x}"
export HOME="$XMAIA_HOME"
export MAIA_HOME="$XMAIA_HOME"
run_config_cmd "same_scope_set_valid_key" --scope home set max_output_tokens 123
run_config_cmd "same_scope_unset_valid_key" --scope user unset max_output_tokens
export HOME="$SAVED_HOME"
if [[ "$MAIA_HOME_WAS_SET" == x ]]; then
    export MAIA_HOME="$SAVED_MAIA_HOME"
else
    unset MAIA_HOME
fi

# Cleanup
cleanup_maia_home
common_cleanup_output_dir

test_end
