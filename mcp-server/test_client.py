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
            deploys = await session.call_tool("get_recent_deploys", {"hours": 48})
            print(deploys.content[0].text)

asyncio.run(main())
