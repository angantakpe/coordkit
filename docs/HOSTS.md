# Host adapters

coordkit's coordination core is host-neutral. The shared pieces are the bus,
the ledger, the guard, the schema, and the transport logic. Those pieces do not
care whether they are being driven by Claude Code, another agent host, or some
future runtime.

An adapter is the host-specific packaging layer that:

- Maps the host's lifecycle events onto the shared `swarm.sh` phases.
- Supplies the host-specific environment variables and plugin paths.
- Exposes any command or UI surface the host supports by wrapping the shared
  command specs.
- Translates between the host's packaging format and coordkit's on-disk state.

Claude Code and Codex discover the default
`hooks/hooks.json` manifest and enter through `adapters/hook.sh`; that dispatcher
selects the host-specific payload translation before calling the shared shell
core. Claude uses `.claude-plugin/` packaging and Markdown slash-command
wrappers. Codex uses `.codex-plugin/plugin.json`, `adapters/codex/adapter.json`,
the Codex payload translator, and the bundled `$coordkit` skill. Both share the
same per-repository `.coordkit-bus` state and the same command-spec source of
truth under `plugins/coordkit/commands/`.

Antigravity discovers `.antigravity-plugin/plugin.json` and the plugin-root
`hooks.json`. Its adapter binds the conversation ID to the session and selects
the mounted workspace for each tool call. It translates native read and edit
events into the same guard and bus operations, and returns guard decisions in
Antigravity's hook format. Antigravity's Stop event ends a model execution
loop. Idle conversations remain addressable until their heartbeat expires.

The runtime now accepts these adapter env families:

- `COORDKIT_*` for the neutral names
- `CLAUDE_*` for Claude Code
- `CODEX_*` for Codex adapter aliases

Adapter slots are tracked under
[`plugins/coordkit/adapters/`](../plugins/coordkit/adapters/):

- `claude-code/` is shipped and wired to the Claude plugin manifest.
- `codex/` translates the Codex plugin hooks.
- `agy/` translates the Antigravity CLI plugin hooks.

Adapters set `COORDKIT_HOST`, or the shared runtime infers Claude Code from its
plugin environment as a compatibility fallback. Heartbeats and newly emitted
ledger events persist that identity as `host`, and every user-facing sibling/
collision attribution displays it. Old records without the field remain valid
and render as `unknown`.

Automatic model context is governed centrally rather than independently by
each host. The `[context]` table and `COORDKIT_CONTEXT_*` overrides select
`quiet`, `compact`, or `debug` behavior and hard hook budgets; see
[Token-efficient context](../README.md#token-efficient-context). Host-facing
commands provide the detail omitted from those automatic projections through
host-specific wrappers over the shared command specs: Codex uses `$coordkit`,
Claude Code uses `/ctx` and `/bus`, and Antigravity uses `/coordkit`. All
three can call the shipped `bin/cobus` from the repository being coordinated.

### Hand off work between CLIs

1. Open the participating CLIs in the same repository. Use `/bus` (Claude),
   `$coordkit bus` (Codex), or `/coordkit bus` (Agy) to see the sessions.
2. Queue a task with `cobus task "Review checkout tests"`. Send a heads-up with
   `cobus msg host:agy "Please claim review-checkout-tests"`, or use a session
   ID prefix to reach a particular peer. Host targets reach matching live
   sessions on the local bus.
3. The receiving session claims the subject with `cobus claim review-checkout-tests`,
   records the result with `cobus note '...'`, and runs
   `cobus done review-checkout-tests`. Each host can check progress with
   `cobus board`. Use the host skill or slash command when `cobus` is outside
   the terminal's PATH.

What is not generalized yet:

- A host-agnostic manifest format shared across all host runtimes.
- `scripts/skill-activation.sh` (merged in from skillkit at coordkit 4.0.0):
  its rule-file discovery paths (`~/.claude/skills/skill-rules.json`,
  `$CLAUDE_PROJECT_DIR/.claude/skills/skill-rules.json`) are still
  Claude-adapter-specific, unlike the rest of the coordination core.

Specialized agent definitions are shared runtime artifacts. The adapters
compile `agents/*.md` into `<plugin-data>/agents/catalog.json` at session start.
Claude can additionally discover those definitions through its native top-level
`agents/` convention. Codex reaches the same definitions through the bundled
`$agent-orchestrator` skill, which uses `scripts/agent-runtime.py` to validate,
route, and render a definition before calling a native Codex subagent. The
existing Claude and Codex lifecycle hooks show delegated work on the bus.
Antigravity also discovers the shared roles in `agents/` and accepts native
tool names in their allowlists. Agy exposes conversation and tool hooks but
does not expose separate child-start and child-stop events. Use the task board
and explicit handoffs to follow work between harnesses.

The command surface follows the same pattern: `plugins/coordkit/commands/`
contains the shared command specs, while host adapters expose thin wrapper
files or skills around those specs.

Catalog compilation is fail-open for the host but fail-closed for the artifact:
a malformed definition removes any prior `catalog.json`, writes
`catalog.error.json`, and contributes a bounded session-start warning. A host
must never continue routing against stale definitions after a compile failure.

Definitions declare a runtime-enforced `role_type` and `lifecycle_stage`.
`orchestration` roles implement the plan, dispatch, execution, integration, and
verification sequence; `system` roles cover CoordKit-specific reliability
boundaries. These fields are available to host adapters as catalog filters, so
selection does not depend solely on free-text prompt similarity.
