#!/usr/bin/env bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

set -euo pipefail

# Source common helpers
source "$(dirname "$0")/common.sh"

test_start

# Setup output directory
common_setup_output_dir

# Setup isolated MAIA home environment
setup_maia_home

# Helper to run a session command and check output
run_approve_cmd() {
    local test_id="$1"
    shift
    run_and_check "test_approve_${test_id}" $MAIA approve "$@"
}

# Test 0: The help
run_approve_cmd "help" --help

# Cleanup
cleanup_maia_home
common_cleanup_output_dir

test_end
