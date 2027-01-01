def line_count:
    if type != "string" or . == "" then
        0
    else
        split("\n") as $lines
        | (if $lines[-1] == "" then $lines[0:-1] else $lines end | length)
    end;

.entries as $entries
| ([
    $entries[]
    | select(.role == "assistant")
    | (.backup.tool_calls[]?, .tool_calls[]?)
    | select(.id == $source)
    | .function.arguments
    | if type == "string" then (try fromjson catch {}) else . end
] | first // {}) as $args
| ($args.changes // []) as $raw_changes
| (if ($raw_changes | type) == "string"
   then (try ($raw_changes | fromjson) catch [])
   else $raw_changes
   end) as $decoded_changes
| (if ($decoded_changes | type) == "array" then $decoded_changes
   elif ($decoded_changes | type) == "object" then [$decoded_changes]
   else []
   end) as $changes
| ($args.path // "<unknown>") as $filename
| ($changes | length) as $replacement_count
| ($changes | map((.existing // "" | tostring) | line_count) | add // 0) as $existing_lines
| ($changes | map((.replacement // "" | tostring) | line_count) | add // 0) as $replacement_lines
| (if ($event | contains("applied")) then "applied"
   elif ($event | contains("skipped")) then "skipped"
   elif ($event | contains("deleted")) then "deleted"
   else "pending"
   end) as $outcome
| ("The change in \($filename) was \($outcome).\n"
   + "\($replacement_count) text replacements: \($existing_lines) lines of existing text replaced with \($replacement_lines) lines of replacement text.\n") as $summary
| .entries |= (
    map(
        if (
            (.role == "tool" and .tool_call_id == $source)
            or
            (.role == "assistant"
             and any(.tool_calls[]?; .id == $source))
        )
        then
            # Preserve the original state unless already backed up.
            (if has("backup") | not then
                .backup = (
                    {}
                    + (if has("content") then {content: .content} else {} end)
                    + (if has("tool_calls") then {tool_calls: .tool_calls} else {} end)
                    + (if has("data") then {data: .data} else {} end)
                )
            else
                .
            end)
            |
            if .role == "tool" then
                ("The content of the proposed change is the following:\n") as $marker
                | (.backup.content // .content) as $original
                | ($original | index($marker)) as $pos
                | if $pos == null then
                    .
                  else
                    .content = ($original[0:$pos] + $summary)
                  end
            elif .role == "assistant" then
                .tool_calls |= map(
                    if .id == $source then
                        .function.arguments = "<<Pruned>>"
                    else
                        .
                    end
                )
                | if (.content // "") | contains("<<Original text reference:")
                  then .
                  else
                    .content = (
                        if .content == null or .content == ""
                        then "<<Original text reference: \($prune_id)>>"
                        else .content + "\n<<Original text reference: \($prune_id)>>"
                        end
                    )
                  end
            else
                .
            end
        else
            .
        end
    )
)

