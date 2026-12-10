def history_summary_counts($entries; $run; $filter_eligible_lookup):
    reduce $run[] as $position
        ({entries: {visible: 0, hidden: 0, omitted: 0},
          turns: {visible: 0, hidden: 0, omitted: 0}};
         ($entries[$position]) as $entry
         | (if $filter_eligible_lookup[($position | tostring)] != true then
                "omitted"
            elif $entry.hidden == true then
                "hidden"
            else
                "visible"
            end) as $category
         | .entries[$category] += 1
         | if $entry.role == "user" then
               .turns[$category] += 1
           else
               .
           end);

def history_show_summary($entries; $selected; $covered; $filter_eligible):
    (reduce $selected[] as $position ({}; .[($position | tostring)] = true)) as $selected_lookup
    | (reduce $filter_eligible[] as $position ({}; .[($position | tostring)] = true)) as $filter_eligible_lookup
    | (reduce $covered[] as $position
        ({runs: [], current: []};
         if $selected_lookup[($position | tostring)] == true then
            if (.current | length) > 0 then
                .runs += [.current]
                | .current = []
            else
                .
            end
         elif (.current | length) > 0 and $position != (.current[-1] + 1) then
            .runs += [.current]
            | .current = [$position]
         else
            .current += [$position]
         end)
    | if (.current | length) > 0 then
        .runs += [.current]
      else
        .
      end
    | .runs as $runs
    | ([ $selected[]
         | {position: ., rank: 1, item: $entries[.]} ]
       + [ $runs[] as $run
           | history_summary_counts($entries; $run; $filter_eligible_lookup) as $counts
           | {position: $run[0], rank: 0,
              item: {
                  type: "summary",
                  first_index: $entries[$run[0]].index,
                  last_index: $entries[$run[-1]].index,
                  turns: $counts.turns,
                  entries: $counts.entries
              }} ])
    | sort_by(.position, .rank)
    | map(.item));
