{
  model: $model,
  store: false,
  max_output_tokens: $max_tokens,
  stream: $streaming,
  input: $messages[0]
}
+
(if $temperature != null then {temperature: $temperature} else {} end)
+
(if $top_p != null then {top_p: $top_p} else {} end)
+
(if $reasoning_effort != "" or $reasoning_mode != "" or $reasoning_summary != "" then
  {reasoning: ((if $reasoning_effort != "" then {effort: $reasoning_effort} else {} end)
    + (if $reasoning_mode != "" then {mode: $reasoning_mode} else {} end)
    + (if $reasoning_summary != "" then {summary: $reasoning_summary} else {} end))}
 else {} end)
+
(if $max_tool_calls != null then {max_tool_calls: $max_tool_calls} else {} end)
+
(if $tools != null then {tools: $tools} else {} end)
