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
no declared effects is therefore allowed by any effect-suffixed grant.

Direct command approval:

```text
<command-pattern> [<rule-elements>]:exec
```

A **direct command approval** allows a command invocation without the extra
steps to first defining and granting a profile.

Definitions, grants, and direct rules may be entered in either the Exec or
Execdef approval tab. They are combined when MAIA determines which commands
are allowed.

## Rule elements

Rule elements are matched in the order written:

```text
{ <string> ... }         silently inject literal string(s) at this position
[ <option-pattern> ... ] allow options at this position
[ ... { <option> ... } ] allow options and ensure these options in the group
<argument-pattern>       match one argument
§<n>                     match exactly n ordinary arguments
§*                       match zero or more ordinary arguments
§+                       match one or more ordinary arguments
%<n>                     match exactly n path operands
%*                       match zero or more path operands
%+                       match one or more path operands
```

An option group accepts zero or more listed options, in any order, at
that position in the rule. An option that requires a value can be followed by
a non-option argument pattern; the option and its value are matched and
consumed together wherever the pair occurs in the group. For example:

```text
grep [-R {-E} -F -G -i -v -w -x -c -s -n -a -I -A /[0-9]+/ -B /[0-9]+/ --] §1 %*
```

This allows `-A 20` and `-B 3` among the other options, in any order, while
requiring each value to match the numeric pattern. The value pattern is not a
free-standing option-group entry: it must immediately follow the option it
belongs to in the rule, and the caller must provide the value as the next argv
element. A value-taking option such as `-A` must be supplied as its own argv
element; clusters such as `-RA` or `-A20` are not accepted for it.

A standalone brace group silently injects its whitespace-separated literal
strings at that position without checking whether the caller also supplied
them. The injected values are not restricted to options and are not matched
against caller arguments. For example, `{--color always}` injects two argv
elements, `--color` and `always`; if the caller separately supplies the same
value, duplicates are possible.

A brace group nested inside an option group ensures its literal options are
present in the resulting command. Caller-supplied options are accepted and kept
in their original position among the other options in the outer group; if
omitted, they are added after the caller-supplied options.

For example:

```text
grep [-i -x {-E}] §1 %*:define util-grep
```

The caller may supply `-E` before or after `-i` and `-x`; if -E absent, it is
added. Do not repeat ensured options in the outer optional list.

Use the nested form when an option must be ensured but the caller may place it
anywhere among the other options in the group. For example,

`grep [-i -x {-E}] ...` accepts `-E` before or after `-i` and `-x`, and adds it
once if omitted.

Prefix an ordinary optional entry with `!` to deny matching options in that
group. A denied option rejects the rule when supplied.

### Short-option clusters and injected options

Within an option group, a short-option cluster such as `-Ei` is checked as one
argv argument. The matcher checks each letter against the group's allowed and
ensured options, but does not split or rewrite the argument. If accepted,
`-Ei` stays one argv element in its original position. A cluster containing an
ensured option satisfies that ensure directive, so MAIA does not append a
second copy.

For example, with:

```text
grep [-i -x {-E}] §1 %*:define util-grep
```

both `-Ei` and `-iE` are accepted: each contains the ensured `-E` and allowed
`-i`. The cluster's order does not matter. If the caller supplies `-i` but not
`-E`, MAIA keeps `-i` and appends `-E` after the options consumed by the group.
Long options such as `--color` are matched as whole arguments; they are not
split into clusters.

A standalone injection is different:

```text
grep {-E} [-i] §1 %*:define util-grep
```

MAIA unconditionally inserts `-E` at the brace position; this does not add
`-E` to the later group's allow-list. Therefore a caller-supplied `-Ei` is
rejected by `[-i]`, which allows `-i` but not `-E`. Standalone injection does
not inspect caller arguments, so if a caller-supplied copy is accepted by some
other rule element, the injected copy remains too and duplicates are possible.

A literal `--` in an option group matches the option terminator. Arguments
matched after it may begin with `-` and are treated as operands.

`<argument-pattern>` matches one argv element. Unquoted patterns use
shell-style glob matching: `*`, `?`, and bracket expressions. Thus `*` is a
pattern for any characters within one argument; it does not consume multiple
arguments. A slash-delimited `/.../` pattern is a Bash extended regular
expression matched against the whole argument. Prefix an option pattern with
`!` to deny a match.

`§<n>` is a positional count slot: it consumes exactly `n` ordinary arguments
at that point in the rule. An ordinary argument is one that does not begin
with `-` (except the lone argument `-`). After a matched `--` option terminator,
arguments beginning with `-` are accepted as operands too. `§<n>` counts
arguments; it does not match their contents or serve as an option-value
pattern.

A glob such as `*` is a pattern for one argv element. For example, `cmd -d *`
matches `cmd -d xx`, just as `cmd -d §1` does. They differ when the value
begins with a dash: `cmd -d *` also matches `cmd -d -x`, because `*` matches
any content in that one value; `cmd -d §1` rejects `-x` as option-like unless
`--` has already ended option parsing. Use a pattern after an option when its
value may be dash-prefixed or should be constrained by content. Inside an
option group, write the option and its value pattern together, such as
`[-d *]`; the matcher treats them as a pair.

Variable-count slots (`§*`, `§+`, `%*`, `%+`) must be the final rule element;
they consume the remaining arguments. Path slots (`%<n>`, `%*`, `%+`) must also
be final. `%<n>` matches exactly `n` path operands, for example `%1` for one
path; `%` slots mark arguments for MAIA path validation and glob expansion.
Other arguments, including patterns and scripts, are not expanded as paths.
Quoting or escaping glob metacharacters makes a path literal.
MAIA rejects absolute paths and `..` components. This lexical check does not
prevent a workspace symlink from resolving outside the workspace.

## Effects and grants

Effects are matched within their domain. An execution effect suffix may name
one or more effects joined with `+`. A grant allows a definition when all of
the definition's declared effects are included in the grant. Thus `*:write`
allows profiles with no declared effects and profiles declaring `write`, but
not profiles declaring `push`. Execution effects do not imply file-operation
effects; file approvals use their own implications.

A bare grant, whether it names one profile or uses a wildcard, allows only
matching profiles with no declared effects. A profile that declares effects
must be granted with an explicit effect suffix (for example `util-grep:write`
or `*:write`). Effect-suffixed grants also allow matching profiles with no
declared effects.

## Managing rules

`maia approve --type` selects which approval file an edit changes:

- `file` manages file approvals and is the default.
- `exec` manages execution grants and direct execution rules in
  `exec-approval.txt`; `--type exec-approval` is an alias for `--type exec`.
- Any `exec-<name>` value other than `exec-approval` selects the corresponding
  `exec-<name>.txt` definition bundle. For example, `--type exec-git` edits
  `exec-git.txt`. The suffix `def` has no special behavior: `--type exec-def`
  simply selects the ordinary `exec-def.txt` bundle.

`maia approve list` lists defined profiles with their effects and source file;
a `*` marker identifies an allowed profile. `maia approve refresh` rebuilds
effective execution rules;
`maia approve verify` checks whether they are current.

## Definition bundles and scope resolution

Execution definitions can be split across files named `exec-<name>.txt`.
For example, `exec-gnu.txt` and `exec-git.txt` can hold separate command
profiles. The distinct bundles are additive, so adding a local bundle does not
hide the other bundles.

For each bundle filename, MAIA starts with plugin sources, then considers
scoped files from the least-specific inherited scope up to the requested
scope. The highest-priority available copy of each filename is selected. Files
with different names accumulate; a higher-priority copy replaces the whole
file with the same name. Thus a session `exec-git.txt` replaces an inherited
`exec-git.txt`, while inherited `exec-gnu.txt` remains active. The override is
by filename, not by profile name. `default` has no writable scope directory;
when resolving it, only plugin bundles are available.

Plugin bundles are discovered under each plugin's `exec/` directory, for
example `<plugin>/exec/exec-git.txt`. Plugin bundles are fallback sources;
scoped files take precedence over a plugin file with the same name. Plugin
roots are searched in the order provided by `MAIA_PLUGIN_PATH` (or the
configured default plugin roots), with later matching plugin files taking
precedence over earlier ones. `exec-approval.txt` remains the separate scoped
file for grants and direct approvals; it is not treated as a definition
bundle.

Use `maia approve --type exec-<name> replace ...` (or another edit command)
to edit the corresponding bundle in the selected scope. For example,
`maia approve --type exec-git replace ...` edits `exec-git.txt`; `exec-def` is
just another bundle name. Installation and plugin bundles can also be managed
by placing files directly in their source directories. Put `exec-gnu.txt` and
`exec-git.txt` in an installation or system scope to ship separate bundles,
and put a same-named file in a more specific scope only when you intend to
replace that bundle. After changing definitions or grants, run
`maia approve refresh` to rebuild the session's effective execution-rule
cache. `maia approve list` displays the resolved profiles for its selected
scope.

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
injected or ensured options and any path expansion. If no rule matches, MAIA creates a
pending execution change instead. Approval is not a sandbox: a program may
interpret its arguments as scripts, access the network, write files, or launch
other programs. Keep profiles narrow and declare their effects accurately.
