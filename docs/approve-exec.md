# Command execution approvals

## Rule forms

Definition:

```text
<rule-elements>:define <profile-name>[:<effect>]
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
<rule-elements>:exec
```

A **direct command approval** allows a command invocation without the extra
steps to first defining and granting a profile.

Definitions, grants, and direct rules may be entered in either the Exec or
Execdef approval tab. They are combined when determining which commands
are allowed.

It is also possible to deny or declare a match for change proposal using the
`:deny` or `:propose` syntax.

## Rule elements

Rule elements are described in the [command spec](commandspecs.md).

## Effects and grants

Effects are matched within their domain. An execution effect suffix may name
one or more effects joined with `+`. A grant allows a definition when all of
the definition's declared effects are included in the grant. Thus `*:write`
allows profiles with no declared effects and profiles declaring `write`, but
not profiles declaring `push`. Execution effects do not imply file-operation
effects; file approvals use their own implications.

Commands with whitespace will always be denied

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

For each bundle filename, the plugin sources is first loaded, then considers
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

`command-exec` accepts one flat `command` string.

### Recursive file access checks

For recursive directory operands used to read file contents or write files,
permissions are checked against the root and applicable rules for paths within
the requested depth. Descendants are not enumerated. If a deny rule could match
the root or a descendant within that depth, the recursive operand may be
rejected even when no existing descendant matches. Listing is different: a
denied file may still be listed as metadata, so listing checks apply to the
requested directory and denied ancestors rather than treating any possible
denied descendant as a denial of the whole listing. Symlinks inside the
directory are not inspected; the command may follow them according to its own
options, including to paths outside the workspace. File-access checks are
policy checks, not a filesystem sandbox.

When a rule matches, the command may be approved, denied or proposed.
- If approved it runs with the approved arguments, including injected or
  ensured options and any path expansion.
- If denied it is not run.
- If proposed an execution proposal is created for the user to approve or skip.

If no rule matches, that implies pending.

The approval mechanism is not a sandbox, a program may interpret its arguments as
scripts, access the network, write files, or launch other programs. Keep profiles
narrow and declare their effects accurately.
