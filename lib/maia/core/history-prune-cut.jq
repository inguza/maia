def backup_entry:
    if has("backup") then
        .
    else
        . + {
            backup: (
                {}
                + (if has("content") then {content: .content} else {} end)
                + (if has("tool_calls") then {tool_calls: .tool_calls} else {} end)
                + (if has("data") then {data: .data} else {} end)
            )
        }
    end;

def content_text($entry):
    if $entry.content == null then ""
    else ($entry.content | tostring)
    end;

def cut_plan($position; $entry):
    ($entry | backup_entry) as $backed
    | content_text($entry) as $original_content
    | $entry.tool_calls as $original_calls
    | ($original_content
       | split("\n")
       | map(select(
           (test("^[[:space:]]*$") | not)
           and (test("^<<Original text reference: .*>>$") | not)
           and . != "<<Pruned tool_calls>>"
         ))
       | join("\n")) as $trimmed_content
    | (if $trimmed_content != "" then "<<Pruned>>\n" else $original_content end) as $new_content
    | (if $original_calls != null then $new_content + "<<Pruned tool_calls>>" else $new_content end) as $new_content
    | (if $original_calls == null then 0 else ($original_calls | tojson | length) end) as $original_calls_length
    | if (($original_content | length) + 64 + $original_calls_length)
         < (($new_content | length) + $original_calls_length) then
        {position: $position, item: $backed, pruned_call_ids: []}
      else
        ($original_calls // [] | map(.id)) as $call_ids
        | (if $original_calls != null then
               $new_content + "\n<<Original text reference: \(($entry.timestamp // "null")|tostring)-\(($entry.id // "null")|tostring)>>"
           elif $new_content != $original_content then
               $new_content + "\n<<Original text reference: \(($entry.timestamp // "null")|tostring)-\(($entry.id // "null")|tostring)>>"
           else
               $new_content
           end) as $referenced_content
        | {position: $position,
           item: (if $original_calls != null then
                     ($backed | .content = $referenced_content | del(.tool_calls))
                  elif $referenced_content != $original_content then
                     ($backed | .content = $referenced_content)
                  else
                     $backed
                  end),
           pruned_call_ids: (if $original_calls != null then $call_ids else [] end)}
      end;

def history_prune_cut($positions):
    . as $history
    | ($positions
       | map(. as $position
            | $history.entries[$position] as $entry
            | select($entry.retain != true)
            | cut_plan($position; $entry))) as $plans
    | ($plans
       | map({key: (.position | tostring), value: .item})
       | from_entries) as $plan_by_position
    | ([$plans[].pruned_call_ids[]] | unique) as $pruned_call_ids
    | .entries = [
        .entries
        | to_entries[]
        | .key as $position
        | .value as $entry
        | ($plan_by_position[($position | tostring)] // $entry) as $updated
        | if $updated.role == "tool"
             and $updated.retain != true
             and ($pruned_call_ids | index($updated.tool_call_id)) != null
          then $updated + {hidden: true, call_pruned: true}
          else $updated
          end
      ];
