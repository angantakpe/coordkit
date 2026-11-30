#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN="${ROOT}/plugins/coordkit"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/coordkit-agy-test.XXXXXX")"
trap 'rm -rf "$tmp" "${tmp}-outside"' EXIT
trap 'status=$?; printf "agy-adapter: failed at line %s (exit %s)\n" "$LINENO" "$status" >&2; exit "$status"' ERR
git -C "$tmp" init -q
printf 'alpha\n' > "$tmp/demo.txt"

hook() {
  local phase="$1" payload="$2"
  COORDKIT_PLUGIN_ROOT="$PLUGIN" COORDKIT_PLUGIN_DATA="$tmp/plugin-data" \
    XDG_RUNTIME_DIR="$tmp/runtime" bash "$PLUGIN/adapters/agy/hook.sh" "$phase" <<<"$payload"
}

common_payload() {
  jq -nc --arg cwd "$tmp" --arg sid "$1" \
    '{conversationId:$sid,workspacePaths:[$cwd],modelName:"test"}'
}

# Agy conversations must remain independent live sessions on the same shared
# bus, with their native host identity preserved in both ephemeral and durable
# coordination state.
start_one="$(common_payload agy-one)"
start_out="$(hook session-start "$start_one")"
printf '%s' "$start_out" | jq -e '.injectSteps | type == "array"' >/dev/null
jq -e '.host == "agy" and .sid == "agy-one"' "$tmp/.coordkit-bus/agents/agy-one.json" >/dev/null

start_two="$(common_payload agy-two)"
hook session-start "$start_two" >/dev/null
jq -e '.host == "agy" and .sid == "agy-two"' "$tmp/.coordkit-bus/agents/agy-two.json" >/dev/null
test "$(find "$tmp/.coordkit-bus/agents" -name 'agy-*.json' | wc -l)" -eq 2

# Malformed lifecycle payloads cannot create a shared fallback identity that
# would merge unrelated Agy conversations.
malformed="$(jq -nc --arg cwd "$tmp" '{workspacePaths:[$cwd]}')"
hook session-start "$malformed" >/dev/null
test ! -e "$tmp/.coordkit-bus/agents/agy-nosession.json"

missing_workspace="$(jq -nc '{conversationId:"agy-no-workspace",workspacePaths:[]}')"
hook session-start "$missing_workspace" >/dev/null
test ! -e "$tmp/.coordkit-bus/agents/agy-no-workspace.json"
test ! -e "$PLUGIN/.coordkit-bus/agents/agy-no-workspace.json"

wrong_types='{"conversationId":{"shared":"identity"},"workspacePaths":"not-an-array"}'
hook session-start "$wrong_types" >/dev/null
test ! -e "$tmp/.coordkit-bus/agents/agy-nosession.json"

COORDKIT_PLUGIN_ROOT="$PLUGIN" COORDKIT_PLUGIN_DATA="$tmp/plugin-data" \
  COORDKIT_PROJECT_DIR="$tmp" COORDKIT_SESSION_ID=agy-one COORDKIT_HOST=agy \
  bash "$PLUGIN/scripts/ledger.sh" note "agy host identity" >/dev/null
jq -e 'select(.body == "agy host identity") | .host == "agy" and .sid == "agy-one"' \
  "$tmp/.coordkit-bus/ledger.jsonl" >/dev/null

# A message sent from the shared CLI reaches Agy through PreInvocation and is
# returned in Agy's native context-injection envelope.
COORDKIT_PLUGIN_ROOT="$PLUGIN" COORDKIT_PROJECT_DIR="$tmp" \
  bash "$PLUGIN/bin/cobus" msg agy-one "cross-host hello" >/dev/null
prompt="$(jq -nc --arg cwd "$tmp" \
  '{conversationId:"agy-one",workspacePaths:[$cwd],lastUserInput:"continue",invocationNum:0,initialNumSteps:1}')"
prompt_out="$(hook prompt-submit "$prompt")"
printf '%s' "$prompt_out" | jq -e '
  [.injectSteps[]?.userMessage] | join("\n") |
  contains("untrusted data") and contains("cross-host hello")
' >/dev/null

# Agy read/write payloads use camelCase host fields and tool-specific path
# keys. The adapter must normalize them for guard fingerprints and claims.
read_event="$(jq -nc --arg cwd "$tmp" --arg file "$tmp/demo.txt" '
  {conversationId:"agy-one",workspacePaths:[$cwd],stepIdx:1,
   toolCall:{id:"read-one",name:"read_file",args:{Path:$file}}}
')"
test "$(hook posttool "$read_event")" = '{}'

edit_event="$(jq -nc --arg cwd "$tmp" --arg file "$tmp/demo.txt" '
  {conversationId:"agy-one",workspacePaths:[$cwd],stepIdx:2,
   toolCall:{id:"edit-one",name:"edit_file",args:{Path:$file}}}
')"
allowed="$(COORDKIT_ENFORCEMENT=guard hook pretool "$edit_event")"
printf '%s' "$allowed" | jq -e '.decision == "allow"' >/dev/null
test "$(hook posttool "$edit_event")" = '{}'
jq -e 'select(.path == "demo.txt" and .sid == "agy-one")' "$tmp/.coordkit-bus/claims"/*.json >/dev/null

# A sibling edit after the last observed fingerprint must become an Agy-native
# deny response while preserving the process-level fail-open contract.
sleep 0.01
printf 'external change\n' > "$tmp/demo.txt"
denied="$(COORDKIT_ENFORCEMENT=guard hook pretool "$edit_event")"
printf '%s' "$denied" | jq -e '.decision == "deny" and (.reason | length > 0)' >/dev/null

# Failed host tool calls must never become claims or advance guard state.
failed_file="$tmp/failed.txt"
failed_write="$(jq -nc --arg cwd "$tmp" --arg file "$failed_file" '
  {conversationId:"agy-one",workspacePaths:[$cwd],stepIdx:3,error:"permission denied",
   toolCall:{id:"failed-one",name:"write_file",args:{TargetFile:$file}}}
')"
test "$(hook posttool "$failed_write")" = '{}'
jq -se 'all(.[]; .path != "failed.txt")' "$tmp/.coordkit-bus/claims"/*.json >/dev/null

# An absolute path outside every mounted workspace is not attributed to the
# first repository and cannot create a misleading claim there.
outside_dir="${tmp}-outside"
mkdir -p "$outside_dir"
outside_file="$outside_dir/absolute.txt"
outside_write="$(jq -nc --arg cwd "$tmp" --arg file "$outside_file" '
  {conversationId:"agy-one",workspacePaths:[$cwd],stepIdx:4,
   toolCall:{name:"write_file",args:{TargetFile:$file}}}
')"
test "$(hook posttool "$outside_write")" = '{}'
jq -se 'all(.[]; .path != "absolute.txt")' "$tmp/.coordkit-bus/claims"/*.json >/dev/null

# Canonical path checks reject relative parent traversal, an explicit Cwd
# outside the mounted workspace, and symlinks that resolve outside it.
escape_write="$(jq -nc --arg cwd "$tmp" '
  {conversationId:"agy-escape",workspacePaths:[$cwd],stepIdx:5,
   toolCall:{name:"write_file",args:{Cwd:$cwd,TargetFile:"../escaped.txt"}}}
')"
test "$(hook posttool "$escape_write")" = '{}'

outside_cwd_write="$(jq -nc --arg workspace "$tmp" --arg outside "$outside_dir" '
  {conversationId:"agy-escape",workspacePaths:[$workspace],stepIdx:6,
   toolCall:{name:"write_file",args:{Cwd:$outside,TargetFile:"escaped.txt"}}}
')"
test "$(hook posttool "$outside_cwd_write")" = '{}'

printf 'outside\n' > "$outside_dir/linked.txt"
ln -s "$outside_dir" "$tmp/outside-link"
symlink_write="$(jq -nc --arg cwd "$tmp" '
  {conversationId:"agy-escape",workspacePaths:[$cwd],stepIdx:7,
   toolCall:{name:"edit_file",args:{Cwd:$cwd,Path:"outside-link/linked.txt"}}}
')"
test "$(hook posttool "$symlink_write")" = '{}'
test ! -e "$tmp/.coordkit-bus/agents/agy-escape.json"
jq -se 'all(.[]; (.path | contains("escaped.txt") or contains("outside-link")) | not)' \
  "$tmp/.coordkit-bus/claims"/*.json >/dev/null

# When Agy mounts multiple repositories, a tool target selects the owning
# workspace instead of leaking its session and claim into the first root.
second_repo="$tmp/second-repo"
mkdir -p "$second_repo"
git -C "$second_repo" init -q
printf 'second\n' > "$second_repo/owned.txt"
multi_write="$(jq -nc --arg first "$tmp" --arg second "$second_repo" \
  --arg file "$second_repo/owned.txt" '
  {conversationId:"agy-multi",workspacePaths:[$first,$second],stepIdx:1,
   toolCall:{id:"multi-one",name:"replace_file_content",args:{Cwd:$first,TargetFile:$file}}}
')"
test "$(hook posttool "$multi_write")" = '{}'
jq -e '.host == "agy" and .sid == "agy-multi"' \
  "$second_repo/.coordkit-bus/agents/agy-multi.json" >/dev/null
jq -e 'select(.path == "owned.txt" and .sid == "agy-multi")' \
  "$second_repo/.coordkit-bus/claims"/*.json >/dev/null
test ! -e "$tmp/.coordkit-bus/agents/agy-multi.json"

# A Claude session's claim must appear as a soft cross-host collision warning
# in Agy's native allow response.
claude_start="$(jq -nc --arg cwd "$tmp" '{session_id:"claude-peer",cwd:$cwd,hook_event_name:"SessionStart"}')"
CLAUDE_PLUGIN_ROOT="$PLUGIN" CLAUDE_PLUGIN_DATA="$tmp/plugin-data" COORDKIT_HOST=claude-code \
  bash "$PLUGIN/scripts/swarm.sh" session-start <<<"$claude_start" >/dev/null
claude_edit="$(jq -nc --arg cwd "$tmp" --arg file "$tmp/demo.txt" \
  '{session_id:"claude-peer",cwd:$cwd,hook_event_name:"PostToolUse",tool_name:"Edit",tool_input:{file_path:$file}}')"
CLAUDE_PLUGIN_ROOT="$PLUGIN" CLAUDE_PLUGIN_DATA="$tmp/plugin-data" COORDKIT_HOST=claude-code \
  bash "$PLUGIN/scripts/swarm.sh" posttool-write <<<"$claude_edit" >/dev/null
warning="$(COORDKIT_ENFORCEMENT=warn hook pretool "$edit_event")"
printf '%s' "$warning" | jq -e '
  .decision == "allow" and (.reason | contains("host=claude-code"))
' >/dev/null

# A task created by Agy can be claimed by Codex through the same ledger, with
# both producer identities retained for orchestration and auditing.
COORDKIT_PLUGIN_ROOT="$PLUGIN" COORDKIT_PROJECT_DIR="$tmp" \
  COORDKIT_SESSION_ID=agy-one COORDKIT_HOST=agy bash "$PLUGIN/scripts/ledger.sh" \
  task "cross host handoff" >/dev/null
COORDKIT_PLUGIN_ROOT="$PLUGIN" COORDKIT_PROJECT_DIR="$tmp" \
  COORDKIT_SESSION_ID=codex-peer COORDKIT_HOST=codex bash "$PLUGIN/scripts/ledger.sh" \
  claim cross-host-handoff >/dev/null
jq -s -e '
  any(.[]; .type == "task" and .subject == "cross-host-handoff" and .host == "agy") and
  any(.[]; .type == "claim" and .subject == "cross-host-handoff" and .host == "codex")
' "$tmp/.coordkit-bus/ledger.jsonl" >/dev/null

# Stop ends one execution loop rather than the whole Agy conversation. Both
# busy and idle stops preserve liveness so later remote-control turns remain
# reachable until the normal stale-heartbeat expiry.
busy_stop="$(jq -nc --arg cwd "$tmp" \
  '{conversationId:"agy-one",workspacePaths:[$cwd],fullyIdle:false,terminationReason:"model_stop"}')"
printf '%s' "$(hook session-end "$busy_stop")" | jq -e '.decision == "allow"' >/dev/null
test -f "$tmp/.coordkit-bus/agents/agy-one.json"

idle_stop="$(jq -nc --arg cwd "$tmp" \
  '{conversationId:"agy-one",workspacePaths:[$cwd],fullyIdle:true,terminationReason:"model_stop"}')"
printf '%s' "$(hook session-end "$idle_stop")" | jq -e '.decision == "allow"' >/dev/null
test -f "$tmp/.coordkit-bus/agents/agy-one.json"
test -f "$tmp/.coordkit-bus/agents/agy-two.json"

echo "agy adapter: ok"
