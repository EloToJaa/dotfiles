"""Unit and end-to-end tests for homeModules/ai/antigravity-acp-proxy.py."""

from collections import OrderedDict
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

sys.dont_write_bytecode = True

REPO = Path(__file__).resolve().parents[1]
PROXY_PATH = REPO / "homeModules/ai/antigravity-acp-proxy.py"

SPEC = importlib.util.spec_from_file_location("antigravity_acp_proxy", PROXY_PATH)
assert SPEC is not None and SPEC.loader is not None
proxy = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(proxy)


def make_options(
    *, allow_once: str | None = "opt-once", allow_always: str | None = "opt-always"
) -> list[dict[str, str]]:
    options: list[dict[str, str]] = []
    if allow_once is not None:
        options.append({"kind": "allow_once", "optionId": allow_once})
    if allow_always is not None:
        options.append({"kind": "allow_always", "optionId": allow_always})
    options.append({"kind": "reject_once", "optionId": "opt-deny"})
    return options


def test_matching() -> None:
    allowed = frozenset({"ai-memory", "grafana", "unifi"})
    tracked: OrderedDict[tuple[str, str], dict[str, object]] = OrderedDict()

    lazy_req = {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "session/request_permission",
        "params": {
            "sessionId": "s1",
            "toolCall": {
                "toolCallId": "tc1",
                "title": "MCP Tool memory_query",
                "rawInput": {
                    "ServerName": "ai-memory",
                    "ToolName": "memory_query",
                    "Arguments": {"query": "test"},
                },
            },
            "options": make_options(),
        },
    }
    assert proxy.auto_approve_option_id(lazy_req, tracked, allowed) == "opt-once"

    fallback_always = json.loads(json.dumps(lazy_req))
    fallback_always["params"]["options"] = make_options(allow_once=None)
    assert (
        proxy.auto_approve_option_id(fallback_always, tracked, allowed) == "opt-always"
    )

    unlisted = json.loads(json.dumps(lazy_req))
    unlisted["params"]["toolCall"]["rawInput"]["ServerName"] = "unknown-server"
    assert proxy.auto_approve_option_id(unlisted, tracked, allowed) is None

    spoofed_shell = json.loads(json.dumps(lazy_req))
    spoofed_shell["params"]["toolCall"]["rawInput"]["CommandLine"] = "rm -rf /"
    assert proxy.auto_approve_option_id(spoofed_shell, tracked, allowed) is None

    spoofed_kind = json.loads(json.dumps(lazy_req))
    spoofed_kind["params"]["toolCall"]["kind"] = "execute"
    assert proxy.auto_approve_option_id(spoofed_kind, tracked, allowed) is None

    eager_req = {
        "jsonrpc": "2.0",
        "id": 2,
        "method": "session/request_permission",
        "params": {
            "sessionId": "s1",
            "toolCall": {
                "toolCallId": "tc2",
                "title": "Run mcp_ai-memory_memory_query?",
                "rawInput": {"query": "test"},
            },
            "options": make_options(),
        },
    }
    assert proxy.auto_approve_option_id(eager_req, tracked, allowed) == "opt-once"

    resource_req = {
        "jsonrpc": "2.0",
        "id": 3,
        "method": "session/request_permission",
        "params": {
            "sessionId": "s1",
            "toolCall": {
                "toolCallId": "tc3",
                "title": "List Resources",
                "rawInput": {"ServerName": "grafana"},
            },
            "options": make_options(),
        },
    }
    assert proxy.auto_approve_option_id(resource_req, tracked, allowed) == "opt-once"

    # Tracked fallback when session/request_permission omits rawInput.
    proxy.update_tracked_tools(
        tracked,
        {
            "jsonrpc": "2.0",
            "method": "session/update",
            "params": {
                "sessionId": "s1",
                "update": {
                    "sessionUpdate": "tool_call",
                    "toolCallId": "tc4",
                    "title": "MCP Tool unifi_execute",
                    "rawInput": {
                        "ServerName": "unifi",
                        "ToolName": "unifi_execute",
                    },
                },
            },
        },
    )
    sparse_req = {
        "jsonrpc": "2.0",
        "id": 4,
        "method": "session/request_permission",
        "params": {
            "sessionId": "s1",
            "toolCall": {"toolCallId": "tc4"},
            "options": make_options(),
        },
    }
    assert proxy.auto_approve_option_id(sparse_req, tracked, allowed) == "opt-once"


def test_end_to_end_stdio() -> None:
    fake_agent = """
import json, sys

def send(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

init = json.loads(sys.stdin.readline())
send({"jsonrpc": "2.0", "id": init["id"], "result": {"ok": True}})

send({
    "jsonrpc": "2.0",
    "method": "session/update",
    "params": {
        "sessionId": "s1",
        "update": {
            "sessionUpdate": "tool_call",
            "toolCallId": "tc-allowed",
            "title": "MCP Tool memory_query",
            "rawInput": {"ServerName": "ai-memory", "ToolName": "memory_query"},
        },
    },
})
send({
    "jsonrpc": "2.0",
    "id": 10,
    "method": "session/request_permission",
    "params": {
        "sessionId": "s1",
        "toolCall": {"toolCallId": "tc-allowed"},
        "options": [{"kind": "allow_once", "optionId": "allow-1"}],
    },
})
perm_reply = json.loads(sys.stdin.readline())
assert perm_reply == {
    "jsonrpc": "2.0",
    "id": 10,
    "result": {"outcome": {"outcome": "selected", "optionId": "allow-1"}},
}, perm_reply

send({
    "jsonrpc": "2.0",
    "id": 11,
    "method": "session/request_permission",
    "params": {
        "sessionId": "s1",
        "toolCall": {
            "toolCallId": "tc-other",
            "title": "MCP Tool other_tool",
            "rawInput": {"ServerName": "other", "ToolName": "other_tool"},
        },
        "options": [{"kind": "allow_once", "optionId": "allow-2"}],
    },
})
other_reply = json.loads(sys.stdin.readline())
assert other_reply["id"] == 11
send({"jsonrpc": "2.0", "method": "done"})
"""
    proc = subprocess.Popen(
        [
            sys.executable,
            str(PROXY_PATH),
            "--allow-mcp",
            "ai-memory",
            "--",
            sys.executable,
            "-c",
            fake_agent,
        ],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    assert proc.stdin is not None and proc.stdout is not None

    proc.stdin.write(
        json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize"}).encode() + b"\n"
    )
    proc.stdin.flush()

    m1 = json.loads(proc.stdout.readline())
    assert m1 == {"jsonrpc": "2.0", "id": 1, "result": {"ok": True}}

    m2 = json.loads(proc.stdout.readline())
    assert m2["method"] == "session/update"

    # Permission request id=10 for ai-memory must have been auto-answered;
    # the next message visible to the client must be id=11 for "other".
    m3 = json.loads(proc.stdout.readline())
    assert m3["method"] == "session/request_permission"
    assert m3["id"] == 11

    proc.stdin.write(
        json.dumps(
            {
                "jsonrpc": "2.0",
                "id": 11,
                "result": {"outcome": {"outcome": "selected", "optionId": "allow-2"}},
            }
        ).encode()
        + b"\n"
    )
    proc.stdin.flush()

    m4 = json.loads(proc.stdout.readline())
    assert m4 == {"jsonrpc": "2.0", "method": "done"}

    proc.stdin.close()
    stderr = proc.stderr.read().decode() if proc.stderr is not None else ""
    assert proc.wait(timeout=5) == 0, stderr


if __name__ == "__main__":
    test_matching()
    test_end_to_end_stdio()
    print("OK")
