def field($value):
    if $value == null or $value == "" then "-" else ($value | tostring) end;
def text($value):
    (if $value == null then ""
     elif ($value | type) == "string" then $value
     else ($value | tojson)
     end)
    | sub("\\n+$"; "");
def entry_role_index($item):
    if $item.role == "user" then ($item.user_index // 0)
    elif $item.role == "assistant" then ($item.assistant_index // 0)
    elif $item.role == "tool" then ($item.tool_index // 0)
    elif $item.role == "reasoning" then ($item.reasoning_index // 0)
    else "-"
    end;
def entry_flags($item):
    ((if $item.sticky == true then " [sticky]" else "" end)
     + (if $item.retain == true then " [retain]" else "" end));
def entry_header($item):
    "[\($item.index // "-")] \($item.role // "-")#\(entry_role_index($item)) \(field($item.timestamp))-\(field($item.id // 0))\(if ($item.tool_call_id // "") != "" then " \($item.tool_call_id)" else "" end)\(entry_flags($item))";
def entry_output($item):
    if $item.hidden == true then
        "(hidden: \(entry_header($item)))"
    else
        ([ $item.tool_calls[]?
           | select((.function.name // "") != "")
           | "[tool call] \(.id // "") \(.function.name)(\(text(.function.arguments)))"
         ]) as $calls
        | "\(entry_header($item))\n\(if ($item.tool_call_id // "") != "" then "-------------------------------------------------" else "----------------------------------------" end)\n\(text($item.content))"
          + (if ($calls | length) == 0 then "\n" else "\n\n" + ($calls | join("\n\n")) + "\n" end)
    end;
.[] as $item
| if $item.type == "summary" then
      "[summary] \($item.entries.visible) visible entries in \($item.turns.visible) turns; \($item.entries.hidden) hidden entries in \($item.turns.hidden) turns.\n"
  else
      entry_output($item)
  end
