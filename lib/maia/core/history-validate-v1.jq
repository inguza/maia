# Validate the version-1 envelope and ensure stored counters cannot reuse an
# index already present in the history. This filter never modifies its input.
. as $doc
| ($doc.version == 1)
  and (($doc.entries | type) == "array")
  and (($doc.next_index | type) == "object")
  and all(["global", "user", "assistant", "tool", "reasoning"][];
      . as $key
      | ($doc.next_index[$key] | type) == "number"
        and $doc.next_index[$key] >= 0
        and ($doc.next_index[$key] | floor) == $doc.next_index[$key])
  and all($doc.entries[];
      type == "object"
      and ((.index | type) == "number" and .index >= 0 and (.index | floor) == .index)
      and (if .role == "user" then (.user_index | type) == "number" and .user_index >= 0 and (.user_index | floor) == .user_index
           elif .role == "assistant" then (.assistant_index | type) == "number" and .assistant_index >= 0 and (.assistant_index | floor) == .assistant_index
           elif .role == "tool" then (.tool_index | type) == "number" and .tool_index >= 0 and (.tool_index | floor) == .tool_index
           elif .role == "reasoning" then (.reasoning_index | type) == "number" and .reasoning_index >= 0 and (.reasoning_index | floor) == .reasoning_index
           else true end))
  and ([$doc.entries[].index] | length == (unique | length))
  and ([$doc.entries[] | select(.role == "user") | .user_index] | length == (unique | length))
  and ([$doc.entries[] | select(.role == "assistant") | .assistant_index] | length == (unique | length))
  and ([$doc.entries[] | select(.role == "tool") | .tool_index] | length == (unique | length))
  and ([$doc.entries[] | select(.role == "reasoning") | .reasoning_index] | length == (unique | length))
  and $doc.next_index.global >= (([$doc.entries[].index] | max // -1) + 1)
  and $doc.next_index.user >= (([$doc.entries[] | select(.role == "user") | .user_index] | max // -1) + 1)
  and $doc.next_index.assistant >= (([$doc.entries[] | select(.role == "assistant") | .assistant_index] | max // -1) + 1)
  and $doc.next_index.tool >= (([$doc.entries[] | select(.role == "tool") | .tool_index] | max // -1) + 1)
  and $doc.next_index.reasoning >= (([$doc.entries[] | select(.role == "reasoning") | .reasoning_index] | max // -1) + 1)
