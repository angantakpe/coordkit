#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/coordkit-command-registry.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

# shellcheck source=../plugins/coordkit/scripts/common.sh
. "${ROOT}/plugins/coordkit/scripts/common.sh"

assert_eq() {
  local expected="$1" actual="$2" label="$3"
  if [ "$expected" != "$actual" ]; then
    printf 'FAIL %s: expected %s, got %s\n' "$label" "$expected" "$actual" >&2
    exit 1
  fi
}

assert_eq "/bus" "$(ck_command_surface dashboard claude-code)" "claude dashboard"
assert_eq "\$coordkit" "$(ck_command_surface context codex)" "codex context"
assert_eq "" "$(ck_command_surface statusline-setup agy)" "Claude-only statusline"
guard_output="$(cd "$tmp" && "$ROOT/plugins/coordkit/bin/cobus" guard status)"
case "$guard_output" in *[Ww][Aa][Rr][Nn]*|*[Gg][Uu][Aa][Rr][Dd]*) ;; *) exit 1 ;; esac
assert_eq "/coordkit bus" "$(ck_command_surface dashboard agy)" "agy dashboard"
assert_eq "/coordkit" "$(ck_command_surface context antigravity)" "antigravity alias context"
assert_eq "cobus digest" "$(ck_command_surface context cli)" "cli context"
assert_eq "cobus msg" "$(ck_command_surface message cli)" "cli message"

dashboard_help="$(bash "${ROOT}/plugins/coordkit/scripts/command-registry.sh" describe claude-code dashboard)"
[ -n "$dashboard_help" ]
agy_help="$(bash "${ROOT}/plugins/coordkit/scripts/command-registry.sh" describe agy message)"
printf '%s' "$agy_help" | jq -e '.host == "agy" and .surface == "/coordkit msg"' >/dev/null

assert_eq "agy" "$(COORDKIT_HOST=agy ck_host)" "agy explicit host identity"
assert_eq "agy" "$(COORDKIT_HOST=antigravity ck_host)" "antigravity host alias"
assert_eq "codex-thread" "$(
  unset COORDKIT_SESSION_ID CLAUDE_SESSION_ID CODEX_SESSION_ID
  CODEX_THREAD_ID=codex-thread ck_session_id
)" "Codex native thread identity"
assert_eq "codex" "$(
  unset COORDKIT_HOST CODEX_SESSION_ID CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID CLAUDE_PLUGIN_ROOT
  CODEX_THREAD_ID=codex-thread ck_host
)" "Codex native thread host"
assert_eq "claude-code" "$(
  unset COORDKIT_HOST CODEX_SESSION_ID CLAUDE_PLUGIN_ROOT
  CLAUDE_SESSION_ID=claude-session CODEX_THREAD_ID=codex-thread ck_host
)" "Claude session wins over inherited Codex thread"
assert_eq "claude-code" "$(
  unset COORDKIT_HOST CODEX_SESSION_ID CLAUDE_SESSION_ID
  CLAUDE_PLUGIN_ROOT=/plugin CODEX_THREAD_ID=codex-thread ck_host
)" "Claude plugin root wins over inherited Codex thread"
assert_eq "claude-native" "$(
  unset COORDKIT_SESSION_ID CLAUDE_SESSION_ID CODEX_SESSION_ID
  COORDKIT_HOST=claude-code CLAUDE_CODE_SESSION_ID=claude-native CODEX_THREAD_ID=codex-thread ck_session_id
)" "Claude Code native session identity"
assert_eq "codex-thread" "$(
  unset COORDKIT_SESSION_ID CLAUDE_SESSION_ID CODEX_SESSION_ID
  COORDKIT_HOST=codex CLAUDE_CODE_SESSION_ID=claude-native CODEX_THREAD_ID=codex-thread ck_session_id
)" "explicit Codex host session priority"
assert_eq "claude-code" "$(
  unset COORDKIT_HOST CLAUDE_SESSION_ID CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_PLUGIN_ROOT
  CLAUDE_CODE_SESSION_ID=claude-native ck_host
)" "Claude Code native host identity"

dashboard_output="$(
  COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
    COORDKIT_PROJECT_DIR="$tmp" COORDKIT_BUS_ROOT="$tmp" COORDKIT_HOST=cli \
    "$ROOT/plugins/coordkit/bin/cobus" dashboard "$tmp"
)"
printf '%s' "$dashboard_output" | grep -F 'coordkit' >/dev/null

# The CLI command catalog advertises `cobus msg`; prove that the public CLI
# reaches the bus inbox rather than being forwarded to the ledger command set.
repo="$tmp/repo"
mkdir -p "$repo/.coordkit-bus/agents"
git -C "$repo" init -q
target_sid="target-session-1234"
write_agent() {
  local sid="$1" host="$2" file="${3:-$1}"
  jq -nc --arg sid "$sid" --arg host "$host" --argjson last_seen "$(date +%s)" \
    '{sid:$sid,last_seen:$last_seen,branch:"main",host:$host}' \
    > "$repo/.coordkit-bus/agents/${file}.json"
}
write_agent "$target_sid" agy
write_agent target-agy-two agy
write_agent sender-codex codex
write_agent codex-peer codex
write_agent 'colon:session' codex
write_agent claude-peer claude-code
write_agent blocked-session agy
write_agent '../escaped' agy unsafe-record
mkdir -p "$repo/.coordkit-bus/inbox"
printf '%s\n' 'blocks directory creation' > "$repo/.coordkit-bus/inbox/blocked-session"
message='literal $HOME `not-run` * "quotes" & spaces'
COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
  COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
  COORDKIT_SESSION_ID=sender-codex COORDKIT_HOST=codex \
  "$ROOT/plugins/coordkit/bin/cobus" msg target-session "$message" >/dev/null
mapfile -t inbox_files < <(find "$repo/.coordkit-bus/inbox/$target_sid" -maxdepth 1 -type f -name '*.msg')
assert_eq "1" "${#inbox_files[@]}" "cross-host message delivery count"
inbox_line="$(<"${inbox_files[0]}")"
delivered_text="${inbox_line: -${#message}}"
assert_eq "$message" "$delivered_text" "cross-host message literal text"
printf '%s' "$inbox_line" | grep -F $'from codex:sender-c\t' >/dev/null

COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
  COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
  COORDKIT_SESSION_ID=sender-codex COORDKIT_HOST=codex \
  "$ROOT/plugins/coordkit/bin/cobus" msg 'colon:' "legal colon session" >/dev/null
test -f "$(find "$repo/.coordkit-bus/inbox/colon:session" -maxdepth 1 -type f -name '*.msg' -print -quit)"

host_output="$(
  COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
    COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
    COORDKIT_SESSION_ID=sender-codex COORDKIT_HOST=codex \
    "$ROOT/plugins/coordkit/bin/cobus" msg host:agy "agy-only"
)"
printf '%s' "$host_output" | grep -F 'delivered to 2 instance(s)' >/dev/null
assert_eq "2" "$(find "$repo/.coordkit-bus/inbox/$target_sid" -maxdepth 1 -type f -name '*.msg' | wc -l | tr -d ' ')" "first agy host inbox count"
assert_eq "1" "$(find "$repo/.coordkit-bus/inbox/target-agy-two" -maxdepth 1 -type f -name '*.msg' | wc -l | tr -d ' ')" "second agy host inbox count"
test -f "$repo/.coordkit-bus/inbox/blocked-session"
test ! -e "$repo/.coordkit-bus/escaped"
test -z "$(find "$repo/.coordkit-bus/inbox" -type f -name '.tmp-*' -print -quit)"

broadcast_output="$(
  COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
    COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
    COORDKIT_SESSION_ID=sender-codex COORDKIT_HOST=codex \
    "$ROOT/plugins/coordkit/bin/cobus" msg all "broadcast"
)"
printf '%s' "$broadcast_output" | grep -F 'delivered to 5 instance(s)' >/dev/null
test ! -e "$repo/.coordkit-bus/inbox/sender-codex"

# Sender metadata has its own compact allowance; it must not consume the body
# budget when inbox context is injected into the recipient session.
write_agent metadata-heavy-target agy
COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
  COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
  COORDKIT_SESSION_ID='very-long-sender-session-identifier' COORDKIT_HOST=claude-code \
  "$ROOT/plugins/coordkit/bin/cobus" msg metadata-heavy-target "cross-host hello" >/dev/null
drain_payload="$(jq -nc --arg cwd "$repo" '{session_id:"metadata-heavy-target",cwd:$cwd}')"
drained="$(
  COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
    COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
    COORDKIT_SESSION_ID=metadata-heavy-target COORDKIT_HOST=agy \
    bash "$ROOT/plugins/coordkit/scripts/bus.sh" start <<<"$drain_payload"
)"
printf '%s' "$drained" | jq -e '.hookSpecificOutput.additionalContext | contains("cross-host hello")' >/dev/null

# Agy writes the same portable ledger envelopes as the existing adapters, so a
# claimed task remains attributable when another host projects the board.
COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" COORDKIT_PLUGIN_DATA="$tmp/plugin-data" \
  COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
  COORDKIT_SESSION_ID=agy-session COORDKIT_HOST=agy \
  "$ROOT/plugins/coordkit/bin/cobus" task "cross host handoff" >/dev/null
COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" COORDKIT_PLUGIN_DATA="$tmp/plugin-data" \
  COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" \
  COORDKIT_SESSION_ID=agy-session COORDKIT_HOST=agy \
  "$ROOT/plugins/coordkit/bin/cobus" claim cross-host-handoff >/dev/null
jq -s -e '
  any(.[]; .type == "task" and .subject == "cross-host-handoff" and .host == "agy")
  and any(.[]; .type == "claim" and .subject == "cross-host-handoff" and .host == "agy")
' "$repo/.coordkit-bus/ledger.jsonl" >/dev/null

set +e
missing_output="$(COORDKIT_PLUGIN_ROOT="$ROOT/plugins/coordkit" \
  COORDKIT_PROJECT_DIR="$repo" COORDKIT_BUS_ROOT="$repo" COORDKIT_HOST=cli \
  "$ROOT/plugins/coordkit/bin/cobus" msg missing-session "unmatched" 2>&1)"
missing_rc=$?
set -e
assert_eq "1" "$missing_rc" "cli missing recipient status"
printf '%s\n' "$missing_output" | grep -q 'live instance(s) found, none matched "missing-session"'

printf 'command registry: ok\n'
