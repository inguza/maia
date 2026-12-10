#!/bin/bash

cd $1
for A in $(ls -tr) ; do
    echo "===== $A ====="
    d="$(git diff -- $A)"
    s="$(git status -s -- $A)"
    if [[ -z "$d" && -z "$s" ]] ; then
	echo "No diff. No status change. Assuming ok."
    elif [[ -z "$d" && "$s" = M* ]] ; then
	echo "No diff. Modification status change. Assuming ok (accepted)."
    elif [[ "$s" = A* ]] ; then
	echo "Accepted."
    else
	git status -s $A
	echo ".................................................................................."
	git diff -- $A
	echo "**********************************************************************************"
	cat $A
    fi
done
