# Shared approval effect matching for file and execution approvals.
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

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
