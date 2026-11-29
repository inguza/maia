# Command execution approvals

## Rule forms

There are three kinds of execution rule:

Definition:

```text
<command-pattern> [<rule-elements>]:define <profile-name>[:<effect>]
```

A **definition** describes which command invocation belongs to a named
profile, and may declare the command's effect.

Profile grant:

```text
<profile-pattern>[:<effect>]
```

A **profile grant** authorizes definitions whose profile names match
`<profile-pattern>`. With an effect suffix, it authorizes definitions whose
declared effect set is a subset of the grant's effect set. A definition with
no declared effects is therefore allowed by any effect-suffixed grant. Without
an effect suffix, the grant allows matching definitions regardless of their
declared effects.

Direct command approval:

```text
<command-pattern> [<rule-elements>]:exec
```

A **direct command approval** allows a command invocation without the extra
steps to first defining and granting a profile.

If a definition omits its effect, the profile has no declared effect. A bare
profile grant allows that profile's declared effect, including no declared
effect.

Definitions, grants, and direct rules may be entered in either the Exec or
Execdef approval tab. They are combined when MAIA determines which commands
are allowed.

## Rule elements

Rule elements are matched in the order written:

```text
{ <option> ... }       force options into the command
[ <option-pattern> ... ]
                       allow optional options at this position
<argument-pattern>     match one argument
§<n>                   match exactly n ordinary arguments
§*                     match zero or more ordinary arguments
§+                     match one or more ordinary arguments
%*                     match zero or more path operands
%+                     match one or more path operands
```

A forced-option group inserts its literal options into the resulting command;
the caller must omit them. An optional-option group accepts zero or more of its
listed options, in any order, at that position in the rule. Prefix an entry
with `!` to deny matching options in that group. A denied option rejects the
rule.

Short-option clusters are accepted when every single-letter option is
explicitly allowed. Long options are matched as whole arguments.

A literal `--` in an option group matches the option terminator. Arguments
matched after it may begin with `-` and are treated as operands.

`<argument-pattern>` matches one argument. Unquoted patterns use shell-style
glob matching: `*`, `?`, and bracket expressions. A slash-delimited
`/.../` pattern is a Bash extended regular expression matched against the
whole argument. Prefix an option pattern with `!` to deny a match.

Variable-count slots (`§*`, `§+`, `%*`, `%+`) must be the final rule element;
they consume the remaining arguments. `%` slots mark arguments for MAIA path
glob expansion. Other arguments, including patterns and scripts, are not
expanded as paths. Quoting or escaping glob metacharacters makes a path literal.
MAIA rejects absolute paths and `..` components. This lexical check does not
prevent a workspace symlink from resolving outside the workspace.

## Effects and grants

Effects are matched within their domain. An execution effect suffix may name
one or more effects joined with `+`. A grant allows a definition when all of
the definition's declared effects are included in the grant. Thus `*:write`
allows profiles with no declared effects and profiles declaring `write`, but
not profiles declaring `push`. Execution effects do not imply file-operation
effects; file approvals use their own implications.

A bare profile grant allows matching definitions regardless of their declared
effects.

## Managing rules

`maia approve --type` selects which approval set an edit changes:

- `file` manages file approvals and is the default.
- `exec` manages execution grants and direct execution rules.
- `exec-def` manages named command definitions.

`maia approve list` lists defined profiles, their effects, and whether they
are allowed. `maia approve refresh` rebuilds effective execution rules;
`maia approve verify` checks whether they are current.

## Examples

These definitions allow `date`, optionally with UTC flags, either without a
format or with one `+FORMAT` argument:

```text
date [-u --utc --universal]:define util-date
date [-u --utc --universal] /\+.+/:define util-date
```

This grant allows the profile:

```text
util-date
```

A direct rule can allow a command without defining a profile:

```text
date [-u --utc --universal] /\+.+/:exec
```

## Calling commands

`command-exec` accepts one flat `command` array. Its first element is the
executable name; every remaining element is exactly one argument. Spaces
inside an element do not split it. The array is not interpreted as shell
syntax. Use `core-pipe` or `core-sequence` to compose command calls.

When a rule matches, the command runs with the approved arguments, including
forced options and any path expansion. If no rule matches, MAIA creates a
pending execution change instead. Approval is not a sandbox: a program may
interpret its arguments as scripts, access the network, write files, or launch
other programs. Keep profiles narrow and declare their effects accurately.
