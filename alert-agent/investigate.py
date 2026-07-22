"""The MCP tool loop — the async heart of the agent.

Named investigate.py (NOT mcp.py: a local mcp.py would shadow the MCP SDK import).

Sync/async map, because this is the file's hard part:
  worker.process (sync, in a thread) -> asyncio.run() creates a PRIVATE event loop
  -> investigate() (async) opens the MCP session -> tool_loop() awaits the model
  -> asyncio.to_thread(ask_llm) hops BACK to sync for the blocking HTTP call.
Two boundary crossings exist because the MCP SDK is async-only while everything
else here is sync.
"""
from __future__ import annotations

import asyncio
import json
import logging

import config
from llm import SYSTEM_PROMPT, ask_llm, message_of

log = logging.getLogger("alert-agent")


def _to_openai_tool(tool) -> dict:
    """One MCP tool -> OpenAI function-calling format (inputSchema IS a JSON schema)."""
    return {
        "type": "function",
        "function": {
            "name": tool.name,
            "description": tool.description or "",
            "parameters": tool.inputSchema,
        },
    }


def _mcp_result_text(result) -> str:
    """Flatten an MCP CallToolResult's content blocks to text for the model."""
    parts = [getattr(block, "text", None) for block in getattr(result, "content", [])]
    parts = [p for p in parts if p]
    return "\n".join(parts) if parts else "(no content)"


async def _run_tool(session, call: dict) -> str:
    """Execute one tool_call via MCP, capped at TOOL_TIMEOUT_SECONDS. A failure or
    timeout returns an error string to the model (the loop continues) — never raises."""
    fn = call.get("function", {})
    name = fn.get("name", "")
    try:
        args = json.loads(fn.get("arguments") or "{}")
        result = await asyncio.wait_for(
            session.call_tool(name, args), timeout=config.TOOL_TIMEOUT_SECONDS)
        text = _mcp_result_text(result)
        # Truncate BEFORE it enters the conversation: every later round re-sends
        # the whole history, so an oversized result is paid for again and again.
        if len(text) > config.TOOL_RESULT_MAX_CHARS:
            text = text[:config.TOOL_RESULT_MAX_CHARS] + "\n…[truncated — narrow the query for more]"
        log.info("tool ok: %s (%d chars)", name, len(text))
        return text
    except asyncio.TimeoutError:
        log.warning("tool timeout: %s", name)
        return json.dumps({"error": "timeout"})
    except Exception as exc:  # noqa: BLE001 — a bad tool call must not abort the loop
        log.warning("tool failed: %s (%s)", name, type(exc).__name__)
        return json.dumps({"error": type(exc).__name__})


async def _tool_loop(session, messages: list[dict], tools: list[dict]) -> tuple[str | None, dict]:
    """Send messages+tools to the model; run any tool_calls via MCP; feed results
    back; repeat. Bounded by MAX_TOOL_ITERS and TOKEN_BUDGET. Returns
    (final text, stats) — stats feeds the Discord footer's cost line."""
    spent = 0
    iters = 0
    for _ in range(config.MAX_TOOL_ITERS):
        iters += 1
        body = await asyncio.to_thread(ask_llm, messages, tools)
        message = message_of(body)
        if message is None:
            return None, {"tokens": spent, "iters": iters}
        spent += (body or {}).get("usage", {}).get("total_tokens", 0)
        calls = message.get("tool_calls")
        if not calls:
            return message.get("content"), {"tokens": spent, "iters": iters}  # concluded
        messages.append(message)  # the assistant turn carrying the tool_calls
        for call in calls:
            output = await _run_tool(session, call)
            messages.append({"role": "tool", "tool_call_id": call.get("id"), "content": output})
        if spent >= config.TOKEN_BUDGET:
            log.info("token budget hit (%d tok); forcing conclusion", spent)
            break
    # Ran out of iterations/budget -> force a text conclusion.
    messages.append({"role": "user",
                     "content": "Stop investigating. Write your conclusion from what you have."})
    body = await asyncio.to_thread(ask_llm, messages, tools)
    spent += (body or {}).get("usage", {}).get("total_tokens", 0)
    return (message_of(body) or {}).get("content"), {"tokens": spent, "iters": iters}


async def investigate(labels: dict, annotations: dict) -> tuple[str | None, dict]:
    """Open the MCP session, discover tools, run the tool loop. If MCP (SDK or
    server) is unavailable, degrade to one tool-less completion from the labels."""
    messages = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": "Alert fired:\n"
         f"labels: {json.dumps(labels)}\nannotations: {json.dumps(annotations)}"},
    ]
    try:
        # Imports inside the try: a missing/broken MCP SDK degrades to the
        # labels-only fallback below, same as an unreachable server.
        from mcp import ClientSession
        from mcp.client.streamable_http import streamablehttp_client

        async with streamablehttp_client(config.MCP_URL) as (read, write, _):
            async with ClientSession(read, write) as session:
                await session.initialize()
                listed = await session.list_tools()
                tools = [_to_openai_tool(t) for t in listed.tools]
                log.info("mcp: %d tool(s) (%s)", len(tools),
                         ", ".join(t["function"]["name"] for t in tools) or "none")
                return await _tool_loop(session, messages, tools)
    except Exception as exc:  # noqa: BLE001 — MCP down must not break the worker
        log.warning("mcp unavailable (%s); drafting from labels only", type(exc).__name__)
        body = await asyncio.to_thread(ask_llm, messages)
        tokens = (body or {}).get("usage", {}).get("total_tokens", 0)
        return (message_of(body) or {}).get("content"), {"tokens": tokens, "iters": 0}
