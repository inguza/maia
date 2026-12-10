# Convert a legacy history array to the version-1 permanent-index envelope.
# Entries retain their order and all existing fields; indexes are assigned
# from the order recoverable at migration time.
if type != "array" then
  error("legacy history must be a JSON array")
elif (all(.[]; type == "object") | not) then
  error("legacy history entries must be JSON objects")
else
  reduce .[] as $entry (
    {entries: [], next_index: {global: 0, user: 0, assistant: 0, tool: 0, reasoning: 0}};
    . as $state
    | ($entry + {index: $state.next_index.global}) as $indexed
    | .entries += [
        if $entry.role == "user" then $indexed + {user_index: $state.next_index.user}
        elif $entry.role == "assistant" then $indexed + {assistant_index: $state.next_index.assistant}
        elif $entry.role == "tool" then $indexed + {tool_index: $state.next_index.tool}
        elif $entry.role == "reasoning" then $indexed + {reasoning_index: $state.next_index.reasoning}
        else $indexed end
      ]
    | .next_index.global += 1
    | if $entry.role == "user" then .next_index.user += 1
      elif $entry.role == "assistant" then .next_index.assistant += 1
      elif $entry.role == "tool" then .next_index.tool += 1
      elif $entry.role == "reasoning" then .next_index.reasoning += 1
      else . end
  )
  | {version: 1, next_index: .next_index, entries: .entries}
end
