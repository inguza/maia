# Incrementally parse SSE frames from raw input. Text deltas are emitted as raw
# output; control records use jq's debug channel and are discarded from normal
# output so the caller can recover the final response without buffering or
# reparsing the stream.
def process_event($state; $stream_live; $separator):
  if ($state.has_data | not) then
    $state
  else
    (try ($state.data | fromjson) catch null) as $event
    | if ($event | type) != "object" then
        $state
      else
        ($event.type // "") as $type
        | if $type == "response.output_text.delta"
             and $stream_live
             and (($event.delta | type) == "string")
             and (($event.delta | length) > 0) then
            $state + {
              emit: (if $separator and ($state.printed | not)
                     then "--------------------------------------------------------------------------------\n" + $event.delta
                     else $event.delta end),
              printed: true,
              separator_printed: ($state.separator_printed or ($separator and ($state.printed | not)))
            }
          elif ($type == "response.completed"
                or $type == "response.incomplete"
                or $type == "response.failed"
                or $type == "error") then
            (($event.response // $event) | tojson | @base64) as $response_b64
            | (("MAIA_RESPONSE:" + $response_b64) | debug | empty), $state
          else
            $state
          end
      end
  end;

def consume_line($state; $line; $stream_live; $separator):
  # A null sentinel is appended after `inputs` to flush an unterminated final
  # frame and report whether any deltas were printed.
  if $line == null then
    process_event($state; $stream_live; $separator) as $flushed
    | (("MAIA_TEXT_PRINTED:" + ($flushed.printed | tostring)) | debug | empty),
      (("MAIA_SEPARATOR_PRINTED:" + ($flushed.separator_printed | tostring)) | debug | empty),
      ($flushed + {data: "", has_data: false})
  elif $line == "" then
            process_event($state; $stream_live; $separator) + {data: "", has_data: false}
  elif ($line | startswith("data:")) then
    ($line | sub("^data:"; "") | sub("^ "; "")) as $data_line
    | $state + {
        data: (if $state.has_data then $state.data + "\n" + $data_line else $data_line end),
        has_data: true
      }
  else
    $state
  end;

foreach (inputs, null) as $raw_line (
  {data: "", has_data: false, emit: null, printed: false, separator_printed: false};
  . as $state
  | ($raw_line | if type == "string" then sub("\r$"; "") else . end) as $line
  | consume_line(($state + {emit: null}); $line; $stream_live; $separator);
  (.emit // empty)
)
