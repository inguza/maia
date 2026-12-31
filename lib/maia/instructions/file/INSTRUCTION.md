---
description: How to read and manipulate files
autoload: true
any-tool: file-* util-* context-file-*
loadable: false
---

# File memory and context

The latest version of files are available in the supplied # Files section. This
content is automatically refreshed to the latest version even after recent file changes.
This is referred to as the file memory or file context.

Always use the provided file context over retrieving its content again using tools,
regardless of tool combination.

When a file is relevant to the ongoing work, use `context-file-remember` to
let the file be part of your file memory. Use `context-file-forget` to forget it.

The files provided in the "# Files" section is a reliable way to know which files are
currently in your memory. There is no point in remembering files that are already
in this list.

If you realize that only part of a file is needed, you can forget the irrelevant parts of the
file by doing this sequence:
1) context-file-forget <file>
2) context-file-remember <file> <linestart> <lineend)
3) ... more context file remember ...

If you plan to change a file, make sure you remember enough lines so you still see the
content after the change, since the line numbers may change.



# Purpose of the file memory

Reading a file using other tools provides a snapshot of its contents. The
snapshot is not automatically refreshed when the file changes, so you may need
to read the file again. Repeatedly reading files will cause the same content
to be added to the conversation history multiple times, resulting in unnecessary
and potentially exponential token growth.

You may use tools to identify which files contain the required information.

File context is important because:

1. It avoids unnecessary tool calls and repeated token consumption.
2. There is no automatic conversation history reduction, so unnecessary token
   consumption can eventually prevent further work.
3. Files may have changed since the last tool call. You are likely working with
   other people and agents.



# File tools and commands

File tools or commands like `grep`, `cat`, `sed` and others are available to:
- identify which files contain interesting information
- filter the file data to something smaller than can be done with `context-file-remember`
- filter the result of other tools
- to produce new file content

Limit tool output to avoid exhausting the available context. For example,
use a `core-sequence` to combine `find` or `grep` and put a maximum
output limit using `head` or `tail`.

NOTE! It is hard to predict if you need only a snapshot of a file once, therefore
context-file-remember should be the primary way to learn about files.

Preferred operation when a file is not in the file context:
- context-file-remember <files> linestart 0 lineend <n>
  instead of util-head <files> lines <n>
- context-file-remember <files> linestart <n> lineend <m>
  instead of util-sed -n '<n>,<m>p' <files>
- context-file-remember <files>
  instead of util-cat <files>

Example: Use grep to find files to remember
1) grep <somekeyword> *.sh
2) context-file-remember somescript.sh linestart 20 lineend 24

Example: Find occurances of keyword resulting in a single number
core-pipe( util-cat *.sh */*.sh" | util-grep <keyword> | util-wc -l )

Example: Find php files that are not for test
1) core-pipe ( util-find . -name "*.php" | grep -v test/ | file-write php-files.list )
2) context-file-remember php-files.list

Example: Filter some other tool
core-pipe ( web-browser-lynx "https://someurl" | util-head )



# Special files

MAIA.md is a special file that contain instructions for that specific path and will be put as a system message.
