#!/usr/bin/env python3
"""Stdio JSON-RPC smoke probe for MCP servers.

Spawns an MCP server, performs the `initialize` handshake, optionally lists
tools and calls one, and asserts that each request is answered with a valid
JSON-RPC response within a timeout.  Exits non-zero on any failure.

Used by the mcp-clinotes-smoke flake check to prove the packaged
clinotes-mcp server actually serves MCP on the nixpkgs fastmcp it was
built against (stdlib only; no test-framework dependencies).

Usage:
  mcp_smoke.py SERVER_COMMAND [ARG...]
      [--env K=V]... [--expect-tool NAME]...
      [--call-tool NAME] [--call-args JSON] [--expect-path PATH]...
      [--timeout SECONDS]
"""

import argparse
import json
import os
import selectors
import subprocess
import sys
import tempfile
import time


def fail(message):
    sys.stderr.write("mcp_smoke: FAIL: %s\n" % message)
    sys.exit(1)


def main():
    parser = argparse.ArgumentParser(
        description="Smoke-test an MCP server over stdio JSON-RPC."
    )
    parser.add_argument("command", nargs="+", help="server command (argv)")
    parser.add_argument(
        "--env", action="append", default=[], metavar="K=V",
        help="environment variable for the server process (repeatable)",
    )
    parser.add_argument(
        "--expect-tool", action="append", default=[], metavar="NAME",
        help="tool that must appear in tools/list (repeatable)",
    )
    parser.add_argument(
        "--call-tool", metavar="NAME", help="tool to invoke via tools/call"
    )
    parser.add_argument(
        "--call-args", metavar="JSON", default="{}",
        help="JSON arguments object for --call-tool",
    )
    parser.add_argument(
        "--expect-path", action="append", default=[], metavar="PATH",
        help="path that must exist after the tool call (repeatable)",
    )
    parser.add_argument(
        "--timeout", type=float, default=60.0,
        help="per-request response timeout in seconds (default: 60)",
    )
    args = parser.parse_args()

    env = dict(os.environ)
    for item in args.env:
        key, _, value = item.partition("=")
        env[key] = value

    with tempfile.TemporaryFile(mode="w+") as stderr_log:
        try:
            proc = subprocess.Popen(
                args.command,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=stderr_log,
                text=True,
                bufsize=1,
                env=env,
            )
        except OSError as exc:
            fail("could not spawn %s: %s" % (args.command[0], exc))

        def send(request):
            proc.stdin.write(json.dumps(request) + "\n")
            proc.stdin.flush()

        def receive(request_id):
            selector = selectors.DefaultSelector()
            selector.register(proc.stdout, selectors.EVENT_READ)
            deadline = time.monotonic() + args.timeout
            while time.monotonic() < deadline:
                if proc.poll() is not None:
                    stderr_log.seek(0)
                    fail(
                        "server exited with code %s before answering request %s; "
                        "stderr:\n%s"
                        % (proc.returncode, request_id, stderr_log.read())
                    )
                if selector.select(1.0):
                    line = proc.stdout.readline()
                    if not line:
                        continue
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        message = json.loads(line)
                    except json.JSONDecodeError:
                        continue
                    if message.get("id") == request_id:
                        return message
            fail("timed out waiting for response to request %s" % request_id)

        try:
            send({
                "jsonrpc": "2.0", "id": 1, "method": "initialize",
                "params": {
                    "protocolVersion": "2025-06-18",
                    "capabilities": {},
                    "clientInfo": {"name": "mcp-smoke", "version": "0.0.0"},
                },
            })
            initialized = receive(1)
            if "result" not in initialized or "error" in initialized:
                fail("initialize failed: %s" % json.dumps(initialized))
            server_info = initialized["result"].get("serverInfo", {})
            print("initialized: %s %s" % (
                server_info.get("name"), server_info.get("version")
            ))

            send({"jsonrpc": "2.0", "method": "notifications/initialized"})

            tool_names = None
            if args.expect_tool or args.call_tool:
                send({"jsonrpc": "2.0", "id": 2, "method": "tools/list",
                      "params": {}})
                listing = receive(2)
                if "result" not in listing:
                    fail("tools/list failed: %s" % json.dumps(listing))
                tool_names = [t.get("name")
                              for t in listing["result"].get("tools", [])]
                print("tools: %s" % ", ".join(tool_names))
                for name in args.expect_tool:
                    if name not in tool_names:
                        fail("expected tool %r not advertised" % name)

            if args.call_tool:
                if tool_names is not None and args.call_tool not in tool_names:
                    fail("tool %r not advertised" % args.call_tool)
                send({
                    "jsonrpc": "2.0", "id": 3, "method": "tools/call",
                    "params": {
                        "name": args.call_tool,
                        "arguments": json.loads(args.call_args),
                    },
                })
                call = receive(3)
                result = call.get("result")
                if "result" not in call or (result and result.get("isError")):
                    fail("tools/call failed: %s" % json.dumps(call))
                texts = [
                    part.get("text", "")
                    for part in (result or {}).get("content", [])
                    if part.get("type") == "text"
                ]
                if not any(text.strip() for text in texts):
                    fail("tools/call returned no text result")
                print("tool %s returned: %s" % (args.call_tool, texts[0]))

            for path in args.expect_path:
                if not os.path.exists(path):
                    fail("expected path missing after tool call: %s" % path)
                print("found: %s" % path)

            print("OK")
        finally:
            proc.kill()
            proc.wait()


if __name__ == "__main__":
    main()
