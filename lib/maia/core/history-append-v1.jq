# Append unindexed entries to the prepared version-1 history and allocate
# permanent indexes. The caller supplies the new-entry array as $new_entries[0].
reduce $new_entries[0][] as $entry (
  .;
  (.next_index.global) as $global_index
  | ($entry | del(.index, .user_index, .assistant_index, .tool_index, .reasoning_index)) as $clean_entry
  | .entries += [
      $clean_entry
      + {index: $global_index}
      + (if $clean_entry.role == "user" then {user_index: .next_index.user}
         elif $clean_entry.role == "assistant" then {assistant_index: .next_index.assistant}
         elif $clean_entry.role == "tool" then {tool_index: .next_index.tool}
         elif $clean_entry.role == "reasoning" then {reasoning_index: .next_index.reasoning}
         else {} end)
    ]
  | .next_index.global += 1
  | if $clean_entry.role == "user" then .next_index.user += 1
    elif $clean_entry.role == "assistant" then .next_index.assistant += 1
    elif $clean_entry.role == "tool" then .next_index.tool += 1
    elif $clean_entry.role == "reasoning" then .next_index.reasoning += 1
    else . end
)
