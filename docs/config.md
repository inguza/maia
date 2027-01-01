# Config

## API and model

* `api_base_url` — Base URL of the API endpoint.
* `api_type` — API type to use. `AUTODETECT` automatically determines the API type.
* `file_handling_mode` — Controls how file content is handled when constructing model requests.
* `max_input_tokens` — Maximum number of input tokens for a session. The token count is estimated to the number of characters/4. This is a client side limit.
* `max_output_tokens` — Maximum number of output tokens requested. This is a limit sent to the API provider.
* `tool_iteration_limit` — Maximum number of tool iterations in a model interaction.
* `tool_loop_prevent` — Tools for which repeated tool-loop execution is prevented.
* `max_tool_calls` — The maximum number of total calls to built-in tools that can be processed in a response. Only for OpenAI Responses API.
* `send_hook` — Optional hook executed when preparing or sending a request. This can be used, for example, to read the API credentials.
* `streaming` — Use streaming or not. Default false.

### API parameters

* `model` — Model to use for requests.
* `temperature` — Controls randomness in model output.
* `top_p` — Nucleus-sampling parameter (not supported by AWS Bedrock Converse API).

### Reasoning

* `reasoning_effort` — Reasoning effort requested from the model (not supported by AWS Bedrock Converse API). Empty by default.
* `reasoning_mode` — Reasoning mode requested from the model (not supported by AWS Bedrock Converse API). Empty by default.
* `reasoning_summary` — Requested reasoning summary format (not supported by AWS Bedrock Converse API). Empty by default. Accepted values depend on the model.
* `reasoning_context` — Controls which reasoning items are retained in subsequent turns. Default `current_turn`. Set to `all_turns` to keep reasoning in history.

### Model specific

Model-specific settings can override the corresponding global setting.

 * `file_handling_mode_<model>`
 * `reasoning_effort_<model>`
 * `reasoning_mode_<model>`
 * `reasoning_summary_<model>`
 * `reasoning_context_<model>`.

Dots and dashes in model names are replaced with underscores.

Examples: `file_handling_mode_mistral_24b`, `reasoning_effort_gpt_5`, `reasoning_mode_gpt_6_luna`, `reasoning_summary_gpt_6_luna`, `reasoning_context_gpt_6_luna`

## Sessions

* `default_profile` — Profile used by default.
* `allowed_profiles` — Profiles available to agents.

## Agent managed sessions

* `agent_session_prefix` — Prefix used for agent session names. It can be set to the empty string to allow agent-to-agent communication.
* `agent_session_allowed` — Sessions an agent is allowed to list and access.
* `default_agent_skill_allow` — Limits which skills an agent may allow. An agent can only allow skills permitted by this setting.
* `default_agent_skill_forget` — Skills excluded from the agent's remembered skill context by default.
* `default_agent_skill_remember` — Skills remembered by default for an agent. Can only remember allowed skills.
* `default_agent_skill_restrict` — Scope used to restrict agent skill access.
* `default_agent_tool_allow` — Limits which tools an agent may allow. An agent can only allow tools permitted by this setting.
* `default_agent_tool_restrict` — Scope used to restrict agent tool access.
* `default_allowed_tool_effects` — Tool effects allowed by default. Example: `limited-write write`

`agent_session_allowed` and all `default_agent_*` allow, forget, remember, and restrict parameters are space-separated lists of glob patterns.

## Workspace and files

* `default_workspace` — Workspace used by default.
* `default_session_filesets` — Filesets automatically associated with a session.
* `default_session_extra_send_filesets` — Additional filesets automatically sent with session requests.
* `default_filter` — Default file context filter.
* `auto_add_new_files_on_apply` — Automatically adds newly created files to the relevant file context when a change is applied.

## Skills and tools

* `default_file_policy` — Default file read and modification polity. Can take the values approve, propose (default) and deny.
* `default_exec_policy` — Default command-exec polity. Can take the values approve, propose (default) and deny.
* `additional_skill_paths` — Additional paths from which skills are discovered.
* `additional_tool_paths` — Additional paths from which tools are discovered.
* `mcp_servers` — MCP servers configured for MAIA.

## Terminal and logging

* `http_logging` — Enables HTTP request/response logging.
* `term_loglevel` — Minimum terminal log level.

## Additional control

* `prune_mode` — Strategy used when pruning context/history.
* `prune_when_applied` — Whether context is pruned after an applied change.
* `prune_when_skipped` — Whether context is pruned after a skipped change.

# Environment variables

* `MAIA_HOME`
* `MAIA_SESSION`
* `MAIA_EDITOR`
* `MAIA_CURL_EXTRA_HEADERS`
* `<MCP Service Name>_TOKEN`
* `MAIA_BROWSER`
* `OPENAI_API_KEY`
* `AWS_ACCESS_KEY_ID`
* `AWS_SECRET_ACCESS_KEY`
* `AWS_SESSION_TOKEN`
