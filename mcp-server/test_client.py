"""Smoke test for the MCP server — the whole chain in one run:
connect -> handshake -> discover tools -> call query_loki -> real Loki data.

Run on the grafana box (or anywhere that can reach :8088):
    cd /opt/mcp-server && sudo -u mcp venv/bin/python test_client.py

The query targets grafana-server's own journal, which the box's Alloy ships
to Loki around the clock — so a healthy stack can never return empty.
"""
import asyncio
from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client

async def main():
    async with streamablehttp_client("http://localhost:8088/mcp") as (read, write, _):
        async with ClientSession(read, write) as session:
            await session.initialize()
            tools = await session.list_tools()
            print("tools:", [t.name for t in tools.tools])
            result = await session.call_tool(
                "query_loki", {"logql": '{unit="grafana-server.service"}', "limit": 5}
            )
            print(result.content[0].text)

asyncio.run(main())
