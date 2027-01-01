#!/usr/bin/env bash
#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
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

# Helper to run a send command and check output, request, and headers
run_send_cmd() {
    local test_id="$1"
    shift

    # Run the maia send command without --dry-run or --response-file
    run_and_check "test_send_${test_id}" $MAIA send "$@"
}

# Helper to run a send command and check output, request, and headers
run_user_cmd() {
    local test_id="$1"
    shift

    # Run the maia send command without --dry-run or --response-file
    run_and_check "test_user_${test_id}" $MAIA user "$@"
}

# Initialize mock curl
setup_mock_curl

# Predefine canned response files for tests
declare -A canned_responses=(
    ["completions_success"]="$TEST_ROOT/send/responses/openai_completions_success.json"
    ["responses_success"]="$TEST_ROOT/send/responses/openai_responses_success.json"
    ["aws_success"]="$TEST_ROOT/send/responses/aws_success.json"
    ["completions_tooluse"]="$TEST_ROOT/send/responses/openai_completions_tooluse.json"
    ["responses_tooluse"]="$TEST_ROOT/send/responses/openai_responses_tooluse.json"
    ["aws_tooluse"]="$TEST_ROOT/send/responses/aws_tooluse.json"
    ["openai_auth_error"]="$TEST_ROOT/send/responses/openai_error_auth.json"
    ["openai_rate_limit_error"]="$TEST_ROOT/send/responses/openai_error_rate_limit.json"
    ["openai_invalid_request_error"]="$TEST_ROOT/send/responses/openai_error_invalid_request.json"
    ["openai_malformed"]="$TEST_ROOT/send/responses/openai_malformed_response.json"
    ["openai_responses_connect_error"]="$TEST_ROOT/send/responses/openai_responses_error_connect.json"
    ["openai_empty"]="$TEST_ROOT/send/responses/openai_empty_response.json"
    ["aws_throttling_error"]="$TEST_ROOT/send/responses/aws_error_throttling.json"
    ["aws_access_denied_error"]="$TEST_ROOT/send/responses/aws_error_access_denied.json"
    ["aws_malformed"]="$TEST_ROOT/send/responses/aws_malformed_response.json"
    ["aws_empty"]="$TEST_ROOT/send/responses/aws_empty_response.json"
    ["responses_imageresult"]="$TEST_ROOT/send/responses/openai_responses_imageresult.json"
    ["responses_image_tooluse"]="$TEST_ROOT/send/responses/openai_responses_imagetooluse.json"
    ["responses_websearch"]="$TEST_ROOT/send/responses/openai_responses_websearch.json"
)

# The API types to test, using config to set API type
api_types_and_configs=(
    "AUTODETECT"
    "OPENAI_RESPONSES"
    "OPENAI_CHAT_COMPLETIONS"
    "AWS_BEDROCK_CONVERSE"
    "AWS_BEDROCK_RESPONSES_RUNTIME"
    "AWS_BEDROCK_RESPONSES_MANTLE"
)

# Test 1: show help for send command (no API type flag) — no request expected
run_and_check "help" $MAIA send -h
$MAIA config tool_loop_prevent "core-print"
# The test was built for streaming off, so let us keep that until we have reworked the tests
$MAIA config streaming false

unset LANG
unset LC_NUMERIC
# Loop over API types for main tests
for api in "${api_types_and_configs[@]}"; do
    # Just to remove things from previous API
    $MAIA history wipe
    #
    suffix=""
    response_file=""
    suffix="_api_${api,,}"
    case "$api" in
	AWS_BEDROCK_CONVERSE)
            response_file="${canned_responses[aws_success]}"
	    tool_file="${canned_responses[aws_tooluse]}"
	    ;;
	OPENAI_CHAT_COMPLETIONS)
	    response_file="${canned_responses[completions_success]}"
	    tool_file="${canned_responses[completions_tooluse]}"
	    ;;
	AUTODETECT)
	    response_file="${canned_responses[responses_success]}"
	    tool_file="${canned_responses[responses_tooluse]}"
	    ;;
	*_RESPONSES*)
	    response_file="${canned_responses[responses_success]}"
	    tool_file="${canned_responses[responses_tooluse]}"
	    ;;
	*)
	    exit
	    ;;
    esac

    if [[ "$api" == "AWS_BEDROCK_"* ]]; then
	export AWS_ACCESS_KEY_ID="mockedapikey"
	export AWS_SECRET_ACCESS_KEY="mockedsecret"
	export AWS_SESSION_TOKEN="mockedtoken"
	unset OPENAI_API_KEY
    else
	export OPENAI_API_KEY="mockedapikey"
	unset AWS_ACCESS_KEY_ID
	unset AWS_SECRET_ACCESS_KEY
	unset AWS_SESSION_TOKEN
    fi

    # Set API type in config
    $MAIA config api_type "$api"

    # Set canned response override for this test invocation
    export MOCK_CURL_RESPONSE_FILE="$response_file"

    # Test 2: attempt to send with no arguments (should error, but credentials provided)
    run_send_cmd "no_args${suffix}"

    # Test 3: send with appended text arguments
    run_send_cmd "text${suffix}" "Hello, AI!"
    # Should give empty output
    run_user_cmd "text${suffix}"

    export LANG=sv_SE.utf8
    run_send_cmd "text_loc${suffix}" "Hello, AI!"
    unset LANG

    # Test 4: send with model override
    run_send_cmd "model_override${suffix}" --model gpt-4 "Test model override"

    # Test 5: send with temperature override
    run_send_cmd "temperature_override${suffix}" --temperature 0.1 "Test temperature override"

    # Test 6: send with file handling mode override (valid modes)
    run_send_cmd "file_handling_default${suffix}" --file-handling DEFAULT "Test file handling default"
    run_send_cmd "file_handling_first${suffix}" --file-handling FIRST "Test file handling first"
    run_send_cmd "file_handling_autotool${suffix}" --file-handling AUTOTOOL "Test file handling autotool"
    run_send_cmd "file_handling_before${suffix}" --file-handling BEFORE "Test file handling before"
    run_send_cmd "file_handling_append${suffix}" --file-handling APPEND "Test file handling append"

    # Test 7: send with file handling mode override (invalid mode should fail)
    run_send_cmd "file_handling_invalid${suffix}" --file-handling INVALID "Test file handling invalid"
    # Should give output
    run_user_cmd "file_handling_invalid${suffix}"

    # Test 8: send with a custom prompt file appended
    tmp_prompt=$(mktemp)
    echo "Test prompt content" > "$tmp_prompt"
    run_send_cmd "custom_prompt${suffix}" "=$tmp_prompt"
    run_send_cmd "multi_type_prompt${suffix}" "This is a start" ="$tmp_prompt" "Something more"
    rm -f "$tmp_prompt"

    # Test unknown option (should error)
    run_send_cmd "unknown_option${suffix}" --unknown-flag

    # Test empty prompt file (should error, but the check is after credentials so they must be provided)
    tmp_empty_prompt=$(mktemp)
    : > "$tmp_empty_prompt"
    run_send_cmd "empty_prompt_file${suffix}" "=$tmp_empty_prompt"
    rm -f "$tmp_empty_prompt"

    # Clear canned response override after iteration
    unset MOCK_CURL_RESPONSE_FILE

    # Tool testing
    $MAIA tool replace "core-print"
    export MOCK_CURL_RESPONSE_FILE="$tool_file"
    run_send_cmd "tool_use${suffix}" "Print something nice"
    $MAIA tool delete

    # Image generation testing with and without tools
    case "$api" in
	AWS_BEDROCK_CONVERSE|OPENAI_CHAT_COMPLETIONS|AWS_BEDROCK_*)
	    :
	    ;;
	AUTODETECT|OPENAI_RESPONSES)
	    $MAIA history wipe
	    $MAIA tool replace "core-print" "openai-image-generate:cost"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[responses_image_tooluse]}"
	    run_send_cmd "tool_use_w_img${suffix}" "Print something nice and generate 1x1 image."
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[responses_imageresult]}"
	    run_send_cmd "w_img${suffix}" "Generate 1x1 image."	    
	    $MAIA tool delete
	    $MAIA history wipe
	    $MAIA tool replace "core-print" "openai-web-text-search*:cost"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[responses_imageresult]}"
	    run_send_cmd "w_search${suffix}" "Search for Inguza."	    
	    $MAIA tool delete
	    ;;
	*)
	    exit
	    ;;
    esac
    $MAIA history wipe
    
    case "$api" in
	OPENAI_RESPONSES)
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[openai_responses_connect_error]}"
	    run_send_cmd "openai_responses_connect_error" "Test connect error"
	    ;;
	OPENAI_CHAT_COMPLETIONS)
	    # Test error handling for OpenAI chat completion errors
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[openai_auth_error]}"
	    run_send_cmd "openai_auth_error" "Test auth error"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[openai_rate_limit_error]}"
	    run_send_cmd "openai_rate_limit_error" "Test rate limit error"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[openai_invalid_request_error]}"
	    run_send_cmd "openai_invalid_request_error" "Test invalid request error"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[openai_malformed]}"
	    run_send_cmd "openai_malformed_response" "Test malformed response"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[openai_empty]}"
	    run_send_cmd "openai_empty_response" "Test empty response"
	    ;;
	AWS_BEDROCK_CONVERSE)
	    # Specific error cases for AWS bedrock converse
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[aws_throttling_error]}"
	    run_send_cmd "aws_tool_use" "Test AWS throttling error"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[aws_throttling_error]}"
	    run_send_cmd "aws_throttling_error" "Test AWS throttling error"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[aws_access_denied_error]}"
	    run_send_cmd "aws_access_denied_error" "Test AWS access denied error"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[aws_malformed]}"
	    run_send_cmd "aws_malformed_response" "Test AWS malformed response"
	    export MOCK_CURL_RESPONSE_FILE="${canned_responses[aws_empty]}"
	    run_send_cmd "aws_empty_response" "Test AWS empty response"
	    ;;
	*)
	    :
	    ;;
    esac

    # Test the send hook
    unset OPENAI_API_KEY
    unset AWS_ACCESS_KEY_ID
    unset AWS_SECRET_ACCESS_KEY
    unset AWS_SESSION_TOKEN
    $MAIA config send_hook "$TEST_ROOT/send/hook.sh"
    export MOCK_CURL_RESPONSE_FILE="$response_file"
    run_send_cmd "with_hook${suffix}" "Hello, AI!"
    $MAIA config unset send_hook
done


# Streaming configuration and per-send override behavior.
$MAIA config api_type OPENAI_RESPONSES
$MAIA config token_accuracy heuristic
$MAIA config streaming true
export OPENAI_API_KEY="mockedapikey"

check_stream_request() {
    local expected_stream="$1" response_file="$2"
    shift 2
    local request_file headers_file output_file
    request_file="$(mktemp)"
    headers_file="$(mktemp)"
    output_file="$(mktemp)"
    export CAPTURE_FILE="$request_file"
    export CAPTURE_HEADERS_FILE="$headers_file"
    export MOCK_CURL_RESPONSE_FILE="$response_file"

    $MAIA history wipe >/dev/null
    if ! $MAIA send --no-tools --no-instructions --no-files --no-tasks "$@" "Streaming behavior test" > "$output_file"; then
        echo "Streaming behavior test failed: $*" >&2
        cat "$output_file" >&2
        return 1
    fi

    if [[ "$expected_stream" == true ]]; then
        jq -e '.stream == true' "$request_file" >/dev/null
        grep -Fq 'Accept: text/event-stream' "$headers_file"
        grep -Fqx 'Streamed response.' "$output_file"
    else
        jq -e '.stream == false' "$request_file" >/dev/null
        ! grep -Fq 'Accept: text/event-stream' "$headers_file"
    fi

    rm -f "$request_file" "$headers_file" "$output_file"
}

stream_fixture="$TEST_ROOT/send/responses/openai_responses_stream.sse"
nonstream_fixture="${canned_responses[responses_success]}"

# The configuration enables streaming by default.
check_stream_request true "$stream_fixture" --output-mode full

# Both positive aliases override a false setting.
$MAIA config streaming false
check_stream_request true "$stream_fixture" --streaming
check_stream_request true "$stream_fixture" --stream

# Both negative aliases override a true setting; the last flag wins.
$MAIA config streaming true
check_stream_request false "$nonstream_fixture" --no-streaming
check_stream_request false "$nonstream_fixture" --no-stream
check_stream_request false "$nonstream_fixture" --stream --no-stream
check_stream_request true "$stream_fixture" --no-stream --stream

# Count mode must not make a generation/streaming request, even when explicitly enabled.
count_capture="$(mktemp)"
count_headers="$(mktemp)"
export CAPTURE_FILE="$count_capture"
export CAPTURE_HEADERS_FILE="$count_headers"
$MAIA send --count --stream --no-files --no-tools --no-instructions --no-tasks "Count this prompt" >/dev/null
[[ ! -s "$count_capture" ]]
rm -f "$count_capture" "$count_headers"

unset CAPTURE_FILE CAPTURE_HEADERS_FILE MOCK_CURL_RESPONSE_FILE OPENAI_API_KEY
cleanup_maia_home
common_cleanup_output_dir

test_end
