"""Unprivileged user CLI for controlling nixos-hotspotd."""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from hotspot_common import (  # noqa: E402
    DEFAULT_SOCKET_PATH,
    ValidationError,
    build_status,
    ensure_runtime_config,
    merge_and_validate_config,
    save_runtime_config,
    send_daemon_request,
)


def _print_json(obj: dict) -> None:
    print(json.dumps(obj, indent=2))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="nixos-hotspot",
        description="Manage the concurrent P2P-GO Hotspot controller.",
    )
    parser.add_argument(
        "command",
        choices=("start", "stop", "toggle", "status", "capabilities", "get-config", "set-config", "apply"),
        help="Hotspot action to perform.",
    )
    args = parser.parse_args(argv)

    socket_path = os.environ.get("NIXOS_HOTSPOT_SOCKET", DEFAULT_SOCKET_PATH)

    try:
        cfg = ensure_runtime_config()
    except (ValidationError, OSError, json.JSONDecodeError) as exc:
        print(f"nixos-hotspot: config error: {exc}", file=sys.stderr)
        return 1

    if args.command == "get-config":
        _print_json(cfg)
        return 0

    if args.command in ("set-config", "apply"):
        raw_stdin = sys.stdin.read()
        if not raw_stdin.strip():
            print("nixos-hotspot: expected JSON config payload on stdin", file=sys.stderr)
            return 1
        try:
            patch = json.loads(raw_stdin)
            new_cfg = merge_and_validate_config(cfg, patch)
        except (ValidationError, json.JSONDecodeError) as exc:
            print(f"nixos-hotspot: validation error: {exc}", file=sys.stderr)
            return 1
        payload = {"action": "apply", "config": new_cfg}
    else:
        new_cfg = None
        payload = {"action": args.command}
        if args.command in ("start", "toggle", "status"):
            payload["config"] = cfg

    try:
        resp = send_daemon_request(socket_path, payload)
    except (FileNotFoundError, ConnectionRefusedError, OSError) as exc:
        if args.command == "status":
            _print_json(build_status(state="off", config=cfg))
            return 0
        print(f"nixos-hotspot: cannot reach nixos-hotspotd at {socket_path}: {exc}", file=sys.stderr)
        return 1

    if args.command == "capabilities":
        if not resp.get("ok"):
            print(f"nixos-hotspot: {resp.get('error', 'unknown error')}", file=sys.stderr)
            return 1
        _print_json(resp["capabilities"])
        return 0

    if args.command in ("set-config", "apply") and resp.get("ok") and new_cfg is not None:
        try:
            save_runtime_config(new_cfg)
        except (ValidationError, OSError) as exc:
            print(f"nixos-hotspot: failed to save config: {exc}", file=sys.stderr)
            return 1

    status = resp.get("status")
    if status is not None:
        _print_json(status)
    elif not resp.get("ok"):
        _print_json(build_status(state="error", config=cfg, error=resp.get("error", "unknown error")))

    if not resp.get("ok"):
        if resp.get("error"):
            print(f"nixos-hotspot: {resp['error']}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
