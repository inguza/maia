# Instructions

Instructions are named pieces of guidance that MAIA can include in the model context. Named instructions have two independent controls at each scope:

- **Allow** controls which instruction names and descriptions the model may see and request.
- **Memory** controls which allowed instruction contents are included in the model context.

An instruction must be allowed before it can be loaded, either explicitly or automatically. This boundary prevents an AI instance from discovering or loading instructions that have not been made available to it.

## Instruction files

A named instruction is a directory containing an `INSTRUCTION.md` file. The directory name is the instruction name. The file contains the instruction description and content.

```text
<instruction-name>/
└── INSTRUCTION.md
```

Workspace path-based instructions use a different convention. A `MAIA.md` file at the workspace root or in a directory below it applies to the corresponding workspace path when files from that path are included in the context.

```text
<workspace-root>/
├── MAIA.md
└── <directory>/
    └── MAIA.md
```

Instructions can be supplied by the installation, standard scopes, profiles, plugins, and configured additional instruction paths. More-specific definitions take precedence when names collide.

## `INSTRUCTION.md` format

The first part of an `INSTRUCTION.md` file may contain a metadata header delimited by a line containing three hyphens (`---`). The header consists of one field per line in the form `field: value`. The header is removed when the instruction content is rendered; the Markdown after the closing delimiter is the instruction itself.

Recognized fields:

- `description` — Short description shown when the instruction is listed or made available. It is also used in the heading when the instruction is included in the model context.
- `autoload` — Automatic loading is opt-in. Set `autoload: true` to enable it for this instruction. If no conditions are specified, the instruction is automatically loaded whenever it is allowed. Otherwise, all specified condition fields must pass.
- `any-path` — Space-separated file-path patterns. At least one pattern must match a file in the current file context.
- `all-path` — Space-separated file-path patterns. Every pattern must match a file in the current file context.
- `any-tool` — Space-separated tool-name patterns. At least one pattern must match an enabled tool.
- `all-tool` — Space-separated tool-name patterns. Every pattern must match an enabled tool.
- `any-model` — Space-separated model-name patterns. At least one pattern must match the effective model used for the send.
- `all-model` — Space-separated model-name patterns. Every pattern must match the effective model used for the send.
- `loadable` — Controls whether an instruction not already loaded is offered in the model's available-instructions list. The default is enabled; set it to `false` to hide it from that list. This does not block explicit memory selection by the user.

Path, tool, and model fields use MAIA wildcard-style patterns. Within an `any-*` field, patterns are alternatives; within an `all-*` field, every pattern must match. Conditions from different fields are combined with **AND**. A pattern prefixed with `!` excludes matches for that field. Conditions are evaluated only when `autoload: true` is set.

For example:

```markdown
---
description: Guidance for Python files when Python tools are enabled
autoload: true
any-path: *.py tests/**
any-tool: python-* pytest-*
all-model: gpt-*
loadable: true
---

Use the project's Python conventions. Prefer the available Python tools when
checking or changing code.
```

This instruction auto-loads only when it is allowed and the path, tool, and model conditions all pass. If it is allowed but not loaded, `loadable` determines whether the model may see it in the available-instructions list.

## Allow and memory configuration

Each scope may define these files:

- `instructionset.txt` — allowed instruction names or wildcard patterns.
- `instructionsetcontext.txt` — instruction names or patterns explicitly loaded into context.

The effective available-instructions list contains only allowed instructions. Explicit memory entries are included only when they also match the allow list. Automatic loading is likewise restricted to allowed instructions. `loadable` affects what is offered to the model; it does not change the user's ability to manage allow or memory definitions with the CLI.

Use the CLI to manage the two layers independently:

```bash
maia instruction allow coding-*       # expose matching instruction names/descriptions
maia instruction remember coding-python  # include that allowed instruction's content
maia instruction forget coding-python   # remove it from explicit memory
maia instruction disable coding-*      # remove the allow-list pattern
maia instruction --type memory view
maia instruction show
maia instruction --help
```

An allow-list edit does not automatically load an instruction. To expose and load it together, use `maia instruction allow --remember <name-or-pattern>`.

Existing `instructionset.txt` entries continue to define the allow list, but are no longer treated as explicit memory selections. To preserve an instruction's prior explicit-load behavior, add it to memory with `maia instruction remember <name>` after confirming it is allowed.

Use `maia session instructions` to inspect the allowed names and the instruction content currently associated with the session. Workspace `MAIA.md` path-based instructions are handled separately and are included for workspace paths represented in the session's file context.
