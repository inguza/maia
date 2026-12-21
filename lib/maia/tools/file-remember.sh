#!/bin/bash
#
# Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#

set -eo pipefail

. "$MAIA_TOOLS_LIB_DIR/common.sh"
. "$MAIA_TOOLS_LIB_DIR/session-common.sh"
. "$MAIA_TOOLS_LIB_DIR/file-common.sh"

declare -A param
parseparam

fileparam="files"
if [[ -v param[filepatterns] ]] ; then
    # Backwards compatibility
    fileparam="filepatterns"
fi

if [[ ! -v param[$fileparam] ]] ; then
    die "Missing parameter $fileparam."
fi

if [[ "$TOOL_NAME" == "session-file-remember" ]] ; then
    set_subsession "${param[session]:-}"
fi
startline="${param[startline]:-}"
endline="${param[endline]:-}"
# Correction for AI malfunction
if [[ "$endline" == "." ]] ; then
    endline=""
fi
if [[ "$endline" == "null" ]] ; then
    endline=""
fi

filedefs=()
if ! mapfile_from_json filepatterns "${param[$fileparam]}" ; then
    die "$fileparam parse error."
fi
for filepattern in "${filepatterns[@]}" ; do
    if [[ "$filepattern" == *'#'* ]]; then
        warn "$filepattern is a resource, not a file. This tool only handles files."
        continue
    fi
    files=()
    if expand_file_pathspecs files filter --minimum 0 -- "$filepattern"; then
        :
    else
        status=$?
        exit "$status"
    fi
    if [[ ${#files[@]} == 0 ]] ; then
	warn "File '$filepattern' not found, skipping."
        continue
    fi
    for file in "${files[@]}"; do
	if [[ -d "$file" ]] ; then
	    warn "$file is a directory, skipping."
	    continue
	fi
	if [[ ! -f "$file" ]] ; then
	    # Unlikely to appear but it could happen if the file is just removed
	    warn "File '$file' not found, skipping."       
	    continue
	fi
	if [[ -n "$startline" || -n "$endline" ]] ; then
	    filedefs+=("$file:$startline-$endline")
	else
	    filedefs+=("$file")
	fi
    done
done

if [[ "$TOOL_NAME" == "session-file-remember" ]] ; then
    "$MAIA_BIN" file remember "${filedefs[@]}" 2>&1 | session_filter
else
    "$MAIA_BIN" file remember "${filedefs[@]}"
fi
