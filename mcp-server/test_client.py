import asyncio
from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client

# One cheap call per backend domain. get_trace is exercised indirectly only —
# it needs a real trace_id, so the smoke can't call it blind.
SMOKE_CALLS = [
    ("query_loki", {"logql": '{unit="grafana-server.service"}', "limit": 3}),
    ("get_recent_deploys", {"hours": 48, "limit": 3}),
    ("query_mimir", {"promql": "up"}),          # guaranteed metric on every box
    ("search_tempo", {}),                       # empty result is fine; an error is not
    ("list_active_alerts", {}),                 # may report a missing grafana_sa_token — that's a finding, not a bug
]

async def main():
    async with streamablehttp_client("http://localhost:8088/mcp") as (read, write, _):
        async with ClientSession(read, write) as session:
            await session.initialize()
            tools = await session.list_tools()
            names = sorted(t.name for t in tools.tools)
            print("tools:", names)
            assert len(names) == 7, f"expected 7 tools, got {len(names)}: {names}"

            for name, args in SMOKE_CALLS:
                result = await session.call_tool(name, args)
                print(f"--- {name} ---")
                print(result.content[0].text[:600])

asyncio.run(main())
