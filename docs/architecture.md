# Architecture

CoordKit should be organized as a runtime first, adapters second repository.
The plugin and host-specific wrappers are thin delivery layers. The shared
runtime owns the actual coordination behavior.

## Target layout

```text
coordkit/
├── apps/
│   ├── relay/
│   └── cli/
│
├── packages/
│   ├── core/
│   │   ├── scripts/
│   │   ├── commands/
│   │   ├── schemas/
│   │   └── domain.json
│   │
│   ├── protocol/
│   ├── core/
│   │   ├── peers/
│   │   ├── sessions/
│   │   ├── claims/
│   │   ├── inbox/
│   │   ├── tasks/
│   │   └── collisions/
│   │
│   ├── ledger/
│   ├── bus/
│   ├── guard/
│   ├── memory-gate/
│   ├── worker-runtime/
│   │
│   ├── transport-local/
│   ├── transport-git/
│   └── transport-relay/
│
├── adapters/
│   ├── claude-code/
│   └── codex/
│
├── plugins/
│   └── coordkit/
│
├── docs/
├── tests/
│   ├── unit/
│   ├── integration/
│   ├── contracts/
│   └── e2e/
│
├── examples/
│   ├── local-repository/
│   └── remote-relay/
│
└── var/
    └── runtime-state/
```

## Plain English

- `apps/` holds runnable entrypoints.
- `plugins/coordkit/apps/relay/` is the network service for cross-machine event sharing.
- `apps/cli/` is the command-line entrypoint surface.
- `plugins/coordkit/scripts/core/` is the current home for the shared runtime scripts
  and shared package metadata.
- `plugins/coordkit/protocol/` defines events, commands, and schemas.
- `plugins/coordkit/scripts/core/` holds the shared coordination domain: sessions, peers,
  claims, inboxes, tasks, and collisions.
- `packages/ledger/`, `packages/bus/`, and `packages/guard/` implement the
  shared runtime behavior.
- `packages/memory-gate/` and `packages/worker-runtime/` are supporting runtime
  services.
- `packages/transport-local/`, `packages/transport-git/`, and
  `packages/transport-relay/` move events between storage backends.
- `adapters/` contains host integration shims for Claude Code, Codex, and Antigravity CLI.
- `plugins/coordkit/` is the packaging layer for the shipped plugin and thin
  wrappers around the shared runtime.
- `tests/` is split by intent so unit, integration, contract, and end-to-end
  coverage stay visible.
- `examples/` contains runnable reference setups.
- `var/` is for runtime state that should not be committed.

## Current shape

The current repository places the relay service under `plugins/coordkit/apps/relay/` and the
canonical shared runtime under `plugins/coordkit/scripts/core/scripts/`.
Shell files directly under `plugins/coordkit/scripts/` are checked-in thin
wrappers that delegate to the canonical core. Non-shell runtime artifacts with
a distribution copy stay byte-for-byte aligned. Package tests validate both
contracts because host plugin installers copy the plugin directory into a
versioned cache. This is still not the full package split described above.

`plugins/coordkit/protocol/` now exists as the explicit home for the protocol contract
itself. It is still paired with the current shell-based schema and runtime, but
it marks the boundary the next refactor steps should converge on.

## Migration direction

The intended path is:

1. Move protocol and runtime behavior into `packages/`.
2. Move runnable entrypoints into `apps/`.
3. Keep `adapters/` and `plugins/` as thin host/package layers.
4. Leave the plugin depending on the runtime, not owning it.

The docs and README should describe the target shape even while the codebase
moves there in steps.
