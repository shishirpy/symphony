#!/usr/bin/env python3
"""Request one wiki review pass when a root Codex turn stops."""

from __future__ import annotations

import json
import sys
from typing import Any


REVIEW_PROMPT = """Review the completed turn for durable, non-trivial repository discoveries.

Follow the root AGENTS.md wiki policy. If the turn established reusable knowledge about architecture, invariants, integration contracts, failure modes, debugging findings, or operational procedures, spawn a wiki-agent and ask it to verify and document the discovery under /wiki, updating wiki/README.md. Wait for the wiki-agent and include its result in the final response.

If the turn contained only routine work, transient status, an obvious single-file fact, unsupported speculation, or no new reusable discovery, do not spawn the wiki-agent and finish immediately without changing /wiki.

Do not repeat the original task or make unrelated application changes."""


def read_event() -> dict[str, Any]:
    try:
        value = json.load(sys.stdin)
    except (json.JSONDecodeError, OSError):
        return {}

    return value if isinstance(value, dict) else {}


def main() -> int:
    event = read_event()

    # A Stop continuation produces another Stop event. Continue only once.
    if event.get("stop_hook_active") is True:
        json.dump({"continue": True}, sys.stdout)
        return 0

    json.dump(
        {
            "decision": "block",
            "reason": REVIEW_PROMPT,
        },
        sys.stdout,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
