#!/usr/bin/env python3
"""Normalize one Antigravity hook payload for CoordKit's shared runtime."""

from __future__ import annotations

import hashlib
import json
import os
import re
import sys
from pathlib import Path
from typing import Any


SAFE_SESSION_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")
WRITE_TOOLS = {
    "edit_file",
    "write_file",
    "write_to_file",
    "replace_file_content",
    "multi_replace_file_content",
}
READ_TOOLS = {"read_file", "view_file"}
PATH_KEYS = ("Path", "TargetFile", "AbsolutePath", "FilePath", "file_path", "path")


def scalar(value: Any) -> str:
    if not isinstance(value, str):
        return ""
    if len(value) >= 2 and value[0] == value[-1] == '"':
        try:
            decoded = json.loads(value)
        except (TypeError, ValueError, json.JSONDecodeError):
            return value
        return decoded if isinstance(decoded, str) else ""
    return value


def session_id(value: Any) -> str:
    if not isinstance(value, str) or not value:
        return ""
    if SAFE_SESSION_ID.fullmatch(value) and value not in {".", ".."}:
        return value
    digest = hashlib.sha256(value.encode("utf-8", errors="surrogatepass")).hexdigest()
    return f"agy-{digest}"


def canonical(path: str, base: Path | None = None) -> Path | None:
    if not path or "\x00" in path:
        return None
    candidate = Path(path)
    if not candidate.is_absolute():
        if base is None:
            return None
        candidate = base / candidate
    try:
        return candidate.resolve(strict=False)
    except (OSError, RuntimeError, ValueError):
        return None


def contains(root: Path, path: Path) -> bool:
    try:
        path.relative_to(root)
        return True
    except ValueError:
        return False


def deepest_owner(workspaces: list[Path], path: Path | None) -> Path | None:
    if path is None:
        return None
    matches = [root for root in workspaces if contains(root, path)]
    return max(matches, key=lambda item: len(item.parts), default=None)


def valid_workspaces(value: Any) -> list[Path]:
    if not isinstance(value, list):
        return []
    roots: list[Path] = []
    for item in value:
        path = canonical(item) if isinstance(item, str) else None
        if path is None or not path.is_dir() or path in roots:
            continue
        roots.append(path)
    return roots


def normalized_tool_id(tool_call: dict[str, Any], payload: dict[str, Any]) -> str:
    tool_id = tool_call.get("id")
    if isinstance(tool_id, str) and tool_id:
        if re.fullmatch(r"[A-Za-z0-9._:-]{1,128}", tool_id):
            return tool_id
        return "agy-tool-" + hashlib.sha256(tool_id.encode()).hexdigest()
    step = payload.get("stepIdx")
    if isinstance(step, int) and not isinstance(step, bool) and step >= 0:
        return f"agy-step-{step}"
    return ""


def main() -> None:
    try:
        payload = json.load(sys.stdin)
    except (json.JSONDecodeError, UnicodeDecodeError):
        payload = {}
    if not isinstance(payload, dict):
        payload = {}

    sid = session_id(payload.get("conversationId"))
    workspaces = valid_workspaces(payload.get("workspacePaths"))
    tool_call = payload.get("toolCall")
    if not isinstance(tool_call, dict):
        tool_call = {}
    args = tool_call.get("args")
    if not isinstance(args, dict):
        args = {}
    tool_name = tool_call.get("name") if isinstance(tool_call.get("name"), str) else ""

    raw_cwd = scalar(args.get("Cwd"))
    first_workspace = workspaces[0] if workspaces else None
    tool_cwd = canonical(raw_cwd, first_workspace)
    if tool_cwd is not None and (not tool_cwd.is_dir() or deepest_owner(workspaces, tool_cwd) is None):
        tool_cwd = None

    raw_target = ""
    for key in PATH_KEYS:
        raw_target = scalar(args.get(key))
        if raw_target:
            break
    target_base = tool_cwd if raw_cwd else first_workspace
    target = canonical(raw_target, target_base)
    target_owner = deepest_owner(workspaces, target)

    is_file_tool = tool_name in WRITE_TOOLS or tool_name in READ_TOOLS
    if is_file_tool:
        cwd = target_owner
        if target_owner is None:
            target = None
    elif tool_name == "run_command":
        cwd = tool_cwd if raw_cwd else first_workspace
    else:
        cwd = first_workspace

    if tool_name in WRITE_TOOLS:
        runtime_name = "Edit"
    elif tool_name in READ_TOOLS:
        runtime_name = "Read"
    elif tool_name == "run_command":
        runtime_name = "Bash"
    else:
        runtime_name = ""

    prompt = payload.get("lastUserInput")
    command = scalar(args.get("CommandLine"))
    result = {
        "sid": sid,
        "workspaces": [os.fspath(root) for root in workspaces],
        "cwd": os.fspath(cwd) if cwd is not None else "",
        "tool_id": normalized_tool_id(tool_call, payload),
        "tool_name": tool_name,
        "runtime_name": runtime_name,
        "target_path": os.fspath(target) if target is not None else "",
        "command": command,
        "prompt": prompt if isinstance(prompt, str) else "",
    }
    json.dump(result, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main()
