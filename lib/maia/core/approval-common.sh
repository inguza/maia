# Shared approval rule parsing and effect matching for file and execution approvals.
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

# Normalize one rule line and report whether it is active. Blank, commented,
# and disabled entries are ignored. Set the named output variable on success.
# Usage: approval_rule_parse_line <line> <output-variable>
approval_rule_parse_line() {
    local raw="$(strip_cr "$1")"
    local -n output="$2"
    output=""
    [[ -n "$raw" ]] || return 1
    line_is_comment "$raw" && return 1
    line_is_disabled "$raw" && return 1
    output="$raw"
}

# Split a rule at its final colon into body and suffix. The body grammar is
# domain-specific; callers interpret the suffix according to their rule type.
# Usage: approval_rule_split_suffix <entry> <body-variable> <suffix-variable>
approval_rule_split_suffix() {
    local entry="$1"
    local -n body_output="$2" suffix_output="$3"
    [[ "$entry" == *:* ]] || return 1
    body_output="${entry%:*}"
    suffix_output="${entry##*:}"
    [[ -n "$body_output" && -n "$suffix_output" ]]
}

# Return success when a granted effect covers a requested effect/action.
# Effect implications are domain-specific: file operations and executable
# profiles intentionally have different vocabularies and hierarchies.
# Usage: approval_effect_allows <file|exec> <grant> <requested>
approval_effect_allows() {
    local domain="$1" grant="$2" requested="$3"
    if [[ "$grant" == "$requested" ]]; then
        return 0
    fi
    case "$domain" in
        file)
            case "$grant:$requested" in
                write:create|write:change|write:append|write:move|write:move-source|write:move-target|change:append|delete:move-source|create:move-target)
                    return 0
                    ;;
                *)
                    return 1
                    ;;
            esac
            ;;
        exec)
            # Execution effects follow tool semantics: the requested effect
            # set must be a subset of the granted set. An empty definition
            # effect set is therefore covered by any grant.
            if [[ "$requested" == none || -z "$requested" ]]; then
                return 0
            fi
            if [[ "$grant" == none || -z "$grant" ]]; then
                return 1
            fi
            local -a granted_effects=() requested_effects=()
            local effect
            IFS='+' read -r -a granted_effects <<< "$grant"
            IFS='+' read -r -a requested_effects <<< "$requested"
            for effect in "${requested_effects[@]}"; do
                if [[ ! " ${granted_effects[*]} " == *" $effect "* ]]; then
                    return 1
                fi
            done
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}
