# Command specification

## Overview

The syntax and semantics of the command description specification has multiple goals.

* Able to describe the effects of a command so the security boundaries can be enforced.
* Easy for someone not familiar to the specification to write a new rule
* Intuitive enough so the LLM can understand the meaning of it without much explanation.

The syntax is inspired by:
- unix manual pages
- perl regular expressions
- principles used by for example markdown

This means that people and LLMs familiar with those should be able to understand the language.

The language operate on arguments. An argument is the result of shell command parsing and expansion. It is the
array of arguments passed to the command after any shell expansion. The shell expansion depends on the shell utility
used.

* command-exec: after command line parsing where
  - arguments are separated by spaces
  - quoted strings is treated as one argument
  - non-quoted strings with wildcards try path expansion (if no match kept as is)
  - other strings kept intact
* shell-exec: each line in the script parsed independently in the same was as for command-exec

## Grammar for the document itself

^  	       	   	start of token list
$			end of token list
...			one or more characters
.			one character
str			a string of characters
a			a token
g			a token or group
'...'			... is a literal string
......			something (first ...) followed by something else (second ...) and no space in between
... ...			something (first ...) followed by something else (second ...) and space in between

## Syntax

```text
^ ... ':' 'type' n $	define a type named `n`
^ ... ':' 'define' n $	define a command named `n`
'\'c  	  	     	The character c is treated as the literal character c and not as a control character
'[' ... ']'		optional group of item(s)
'{' ... '}'		group of item(s)
... '|' ...		or (order within a group does not matter)
... '&' ...		and (order within a group does not matter)
... ...			and (order matters, first ... must precede directly before second ...)
'-'.   			match short option token literaly
'--'str			match long option token literaly
'~ensure' g		ensure each literal argv in g: if the next command token matches it, accept it;
			otherwise inject it into the command.
'~assume' g g		assume the literal argv in the first g and apply the second g as operations to
			those virtual arguments; they are not injected into the command.
'~ensure#'n'..'m g	apply ensure only when the immediately preceding item matched n to m times
'~assume#'n'..'m g g	apply assume only when the immediately preceding item matched n to m times
'!' g			not (not has precedence over &)
'/' ... '/'		match whole token using regexp
'<' ... '>'		match something of a type
... '=>' K		if preceding statement evaluates to true that implies K, where
			K is a string that specifies implications to remove (!c) or add
str'#'n'..'m		match n to m (inclusive) times, n and m are optional
'[' ... ']...'     	match zero or more times
'{' ... '}...'		match one or more times
'[' ... ']#..'m		match zero to m (inclusive) times, m is optional
'{' ... '}#'n'..'m	match n to m (inclusive) times, n and m are optional
```

`~e` is an alias for `~ensure`, and `~a` is an alias for `~assume`; each pair has identical semantics.

Ensure and assume are unconditional when written without a cardinality suffix; their default range is
`0..infinity`. With an explicit suffix, the range guards the action using the immediately preceding
item's successful match count. For example, `~assume#0..0` applies only when that item matched zero
times, making it suitable for a fallback. The action itself contributes zero matches. An ensure
argument may be a literal or a group of literals, flattened into argv values. Assume takes two
arguments: literal argv values to treat as virtual input, and an operation expression to evaluate
against those values. The operation expression cannot consume the real command arguments beyond the
assumed values.

Notes:

* Alternatives (|) are evaluated independently. All matching alternatives are applied, and their implications are
  cumulative. The order of alternatives does not affect the result.
* '&' is evaluated before '|'.
* Grouping affect operator precedence.
* Repetitions are matched greedily, no backtracking.
* Wih glob means bash pattern matching and it must match the entire token.
* When an expected command is injected it is injected just before the token that it should try to match.
* The first word of the string must only be a command name or a regexp where the regexp do not contain a whitespace

## Approval order

The matching is done in the following order:

1. First make a scan of the first word of each rule and match against the command name
   This means that the first word must not contain whitespace, and naturally not be a group.
   Regexp is allowed if it does not have a whitespace in it. Commands with whitespace is always
   denied.
2. Among the rules matching 1 above. Evaluate them in appearance order.
   - A `:deny` rule means the command is denied and further evaluation is stopped.
   - A `:propose` rule can have two outcomes. Further evaluation is stopped in any case.
     If a type evaluation result is deny the outcome is the same as `:deny`.
     In all other cases, the command is not executed and a change proposal is created.
3. All matching `:exec` rules are considered together and is evalulated as foolows.
  - All allow -> allow
  - All deny -> deny
  - For the partial deny case (filter mode and a few of the path arguments are denied), then
    the path lists are compared. If they do not agree, then propose, else use the list
    they agree on and the first that matched wins.
  - Else -> propose
4. If ther eare no matching rules the default is to propose.

A matcher/checker error aborts the decision.

## Repetition and grouping

An item or a group of items can be repeated. This is specified using `...` or `#n..m` syntax.
The `n` and `m` defines the lower and upper bound of the cardinality of that item.
The `n` determines the lowest number of repetitions and can be 0 or more. The m defines the upper bound.
The type of group syntax defines the lower bound of the cardinality and is otherwise equvivalent.
The `[ ... ]` syntax simply means that the lower bound is zero (0) by default and `{ ... }` syntax
means the lower bound is one by default. The default is possible to override.

| Syntax       | Lower bound | Upper bound | Outside group | In group | In sub-group
| ------------ | ----------- | ----------- | ------------- | -------- | ------------
| str	       | 1	     | 1	   | Yes	   | Yes      | Yes
| str...       | 1	     | infinity	   | Yes	   | Yes      | Yes
| str#n..m     | n	     | m	   | Yes           | Yes      | Yes
| str#..m      | 0	     | m	   | Yes      	   | Yes      | Yes
| str#n..      | n	     | infinity	   | Yes           | Yes      | Yes
| [ ... ]      | 0	     | 1 	   | Yes	   | Yes      | Yes
| { ... }      | 1	     | 1 	   | Yes	   | Yes      | Yes
| < ... >      | 1	     | 1	   | Yes	   | Yes      | Yes
| [ ... ]...   | 0	     | infinity    | Yes	   | Yes      | Yes
| { ... }...   | 1	     | infinity    | Yes	   | Yes      | Yes
| < ... >...   | 1	     | infinity	   | Yes	   | Yes      | Yes
| [ ... ]#n..m | n	     | m	   | Yes	   | Yes      | Yes
| { ... }#n..m | n	     | m	   | Yes	   | Yes      | Yes
| < ... >#n..m | n	     | m	   | Yes	   | Yes      | Yes
| [ ... ]#..m  | 0	     | m	   | Yes	   | Yes      | Yes
| { ... }#..m  | 1	     | m	   | Yes	   | Yes      | Yes
| < ... >#..m  | 1	     | m	   | Yes	   | Yes      | Yes
| [ ... ]#n..  | n	     | infinity    | Yes	   | Yes      | Yes
| { ... }#n..  | n	     | infinity    | Yes	   | Yes      | Yes
| < ... >#n..  | n	     | infinity	   | Yes	   | Yes      | Yes

The rules above regarding whether it is allowed inside or outside groups are after the flattening
procedure.

'[' ... ']'n'..'m where n > 0 is allowed but not recommended. For that use '{...}' instead since the
optional meaning disappear with n > 0.

The cardinality express how many times an item must be present.

Example:

With the rule { -R | -x | -y }... one of the options -R or -x or -y must be present one or more times.
Differently put the cardinality of each item -R, -x and -y is 0..inf but the total cardinality is 1..inf.

But it is also possible to express cardinality for an item in a repeated group. In this case it means how
many times that specific item must be present within that repeated group.

With the rule { -R#1.. | -x | -y }... the options -x and -y may be present zero or more times, but -R
must be present at least once.

## Types

Types are used to describe the functionality.

### Built in types

```text
'arg' | 'argument'	one argument as the result of argument parsing and path expansion
'option'		a short option or long option
'short-opt'		a short option (starting with '-' followed by one letter or number)
'long-opt'		a long option (starting with '--' followed by a series of at least one letter or number)
'operand'		an argument not starting with '-' if implication O is not set, if set it is any argument
'path'			a path where the implication defines the type of operation that may apply
'path:list'		path for listing (content of a directory or metadata for a file), local to this type
'path:read'		path for reading only, the read implication is local to this type
'path:write'		path for reading or writing, the write implication is local to this type
'path:append'		path only for writing, the append implication is local to this type
```

Note that none of the option types match the literal `-` character.

The ':' character has no special meaning.

The built in types are defined by a function named maia_command_type_$name and it takes the following arguments:
- one token string
- the effective implication

The following implications are filtered out since they steer the framework and not the type handlers:
- H
- F
- S

The ':' character is replaced with _ before the function is called.

The return codes are:
 - 0 match (and permitted)
 - 1 no match
 - 2 match but denied

If denied the type implementer function may print a message on stderr. This is caught by the framework and if this
means that there are no alternative that gives permission, this message shall be echoed on stderr.

### Defined types

Defined types `... : type name` are local to the file specifying the type. A defined type is also implicitly treated
as a group.

Example:

```text
--file | --url : type locator
somecommand <locator>
```

is equivivalent to

```text
somecommand { --file | --url }
```

## Implications

Implications are a way to steer further processing. Implications are defined by `=> K` where K is a string
of implication removals or implication additions. A removal is specified by !C where C is one capital
character and an addition i specified by C followed by zero or more lower case letters or numbers. The first
letter indicates the type of implication, and for some a second letter defining the value. For implications
that only have one letter the value is true or false.

Implications are updated after each parsed command-line argument is matched. If matching one argument
produces both withdrawal and addition for the same implication, the withdrawal is applied first and then
additions. For the specific case when there are cardinality constraints on the preceeding item the
implication takes effect as if there were no cardinality contraint.

Example:
`!RRlT1!H` means remove R (read implication), add Rl (read listing), add T1 (traversal depth 1) and remove
implication H (short options not possible to combine).

The implication applies if the preceding item evaluates to true. It evaluates to true if the preceding item,
match. An optional item always evaulates to true.

Example 1:

```text
cmd1 => !H ...
```

In this example the cmd1 command always imply !H.

Example 2:

```text
cmd2 <path> [ <option> ]... => O <path>
```

In the above example the cmd2 command implies O for the second <path> statement but not for the first,
regardless of the number of options provided, because []... always evaluate to true.

Example 3:

```text
cmd3 [ -R => R | -h ]... => O <path>
```

In the above example R is implied if option -R is used and O is implied after all the arguments are checked.

### Built in implications

'H'			within a group multiple short options are allowed as a group
			-x | -y | -z matches -xyz, -xzy, -x -yz, ... and so on in ony order
'O'			argument starting with dash treated as operand
'T'[d]			path can be traversed to a depth of d, d is optional and defaults to infinite
'Rl'			path can be listed
'Rr'			data can be read from a path
'Ww'			data can be written to a paths
'Wa'			data can be appended to a path
'F'd			a not permitted path operand just remove that path operand if at least d are allowed
'S'			a not permitted path operand deny the whole command 
```

### Cumulative orders

Implications are cumulative. An implication becomes effective from the token matched by its expression and
remains effective until explicitly withdrawn. The cumulative order is individual for each implication type.

* All (H, O and S) that can take only a true/false value the order is false => true
* For `T` and `F` a higher d value wins.
* For `R` r win over l
* For `W` w win over a

### Default implications

- `F` = 1
- `R` = r
- `H` = true

## Special handling

### Short option combination

With the `H` implication it is possible to express that short options can be combined into one string.
For example -abc is treated as -a -b -c from a matching perspective. The letter order is preserved and
from a matching count perspective the count is the number of letters. For example `-abc` is treated as three
individual arguments.

The upper bound cardinality of the repeated group used to match the combined command argument token defines
how many characters is allowed to be split. The remainder get a `~r` prefix. For example if the upper bound
is 3 the command string -abcde is split into -a -b -c and ~rde. It is possible to match the remainder.

Example 1:

```text
Rule: cmd1 [ -a | -b | -c ] <path>
Command: cmd1 -abc <path>
```

This will not match, since -abc is expanded into -a ~rbc, a will match but nothing matches the ~rbc.

Example 2:

```text
Rule: cmd2 [ -a | -b | -c ]... <path>
Command: cmd2 -cba <path>
```

This will match, since -cba is expanded into -c -b -a and the group match is order independent.

Example 3:

```text
Rule: cmd3 { { -a | -b } | { -c | -d } }#1..3 [-d] <path>
Command 1: cmd3 -dca file1
Command 2: cmd3 -abcd file1
Command 3: cmd3 file1
Command 4: cmd3 -a file
```

In the above exampe 1 and 4 will match. The whole {...} is matched against the expanded string and the
count is between 1 and 3 inclusive for command 1 and 4.
The interesting case is command 2. It does not match because it is split into cmd3 -a -b -c ~rd, where
-a, -b and -c will match with a count of three but nothing match the remainder.

Example 4:

```text
Rule: cmd4 { -a | -b | -c | -d | /~r.*/ }#1..2 <path>
Command 1: cmd4 -dca file1
Command 2: cmd4 -abcd file1
Command 3: cmd4 file1
Command 4: cmd4 -a file
```

| Command | Match | Split into		  | Description
| ------- | ----- | --------------------- | --------------------------
| 1       | No    | cmd4 -d -c ~ra file1  | The upper bound of the matches is 2 so even if ~ra is accepted the count does not match
| 2       | No    | cmd4 -a -b ~rcd file1 | Same reason as command 1
| 3       | No    | cmd4 file1            | The lower bound of the option match is 1, the match count is 0.
| 4       | Yes   | cmd4 -a file1         | Match -a 1 times and it is within the bounds.

### Character escaping

The following characters can be escaped with '\'.

* `<` and `>`
* `[` and `]`
* `{` and `}`
* `#`
* `.`
* `/`
* `|`, `&` and `!`
* `~`
* `-`
* `:`
* `\`

### Flattening

The following structures are changed to a flatter structure.

1) Single string in a group is not treated as a group, meaning `{ a }` is treated as `a`.

2) Alternative matching can be flattened, meaning that
  * `{ { a | b } | { c | d } }` is transformed to `{ a | b | c | d }`
  * `{ { a | b } | <somenamedtype> }` is transformed to `{ a | b | c | d }`
    (assuming somenamedtype is `c | d`)
  * `{ { a | b } | /.*a/ & /a.*/ }` is transformed to `{ a | b | /.*a/ & /a.*/ }`

### Expected

The `~e ...` syntax means that the `...` part is inserted into the resulting command line even if it is not
part of the command line in the first place. If the user has put it there (at that position) it is not inserted
twice.

See it as the ... is inserted to the resulting command if it is not there in the first place.

### Assumed

The `~a ... ...` syntax is powerful, but requires some extra thinking to understand what it means.
What it does is to declare that the first `...` is there in the command line even if it is not. To the parser,
it is there, but it will not end up in the resulting command line. The second `...` is an extra item inserted
to the parser.

See it as the `...` is inserted virtually to the command line and the second is inserted into the parser
string, before processing elements further. The parser first parse those virtual characters (that do not end up in
the resulting command) before parsing the real characters (that will be in the resulting command).

### Operand

An operand (and types based on operands, such as path) are by default defined as an argument not starting with a
dash (`-`). This can be changed by using the implication `O`. When that implication is set, the definition changes
to any argument.

## Examples

To allow `cmd1` with any file, including `-`.

```
cmd1 => !O [ <option> ]... [ <path:read>]... :define util-cmd
```

To allow any argument except '-' (stdin).

```
cmd1 [ <option> ]... [ <path:read> ]... :define util-cmd
```

The `filecommand` has three subcommands

```
filecommand { read | write | append } [ <option> ]... <path:write> :define some-filecommand
```

The operations it can perform on that file defined like this

```
filecommand read <options> <path:read> : define 
filecommand write <options> <path:write>
filecommand append <options> <path:append>
```

The `recursivereader` can traverse directories

```text
recursivereader => T [ <options> ] <path:read>...
```

It can also be defined like this (since read is default)

```text
recursivereader => T [ <options> ] <path>...
```

A command can change semantic depending on the option

```text
sed [ -i => Ww | <option> ] [path]...
```

A command can also change meaning depending on the number of arguments. In this case strict mode is important so the
intended meaning does not change when one of the files are not permitted.

```text
uniq => S [ <option> ]... [<file:read>] [<file:write]
```

In both above cases it can be useful to separate it to two different command definitions depending on the effect.

```text
sed [ ! -i & <option> ] [path:read]... :define util-sed
sed [ -i => Ww | <option> ] [path]... :define util-sed:write
uniq [ <option> ]... :define util-uniq
uniq [ <option> ]... <file:read> :define util-uniq
uniq => S [ <option> ]... <file:read> <file:write> :define util-uniq:write
```

Assuming something, here . is assumed to be part of the command line string, even if it is not matched as part of it.
The `<path:read>` then consumes the virtual . and finds the end of string.

```text
grep => T -R [--] <operand> ~a . <path:read>
```
