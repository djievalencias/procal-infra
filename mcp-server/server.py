from mcp.server.fastmcp import FastMCP
import httpx

mcp = FastMCP("procal-observability", host="0.0.0.0", port=8088)

@mcp.tool()
def query_loki(logql: str, since_minutes: int = 15, limit: int = 50) -> dict:
    """Search procal's logs (Loki) with a LogQL query.

    Args:
        logql: LogQL, e.g. '{service="dora"} |= "ERROR"' or '{unit="maps.service"}'
        since_minutes: how far back to look (default 15)
        limit: max log lines returned (default 50, keep small)

    Returns {"streams": [{"labels": ..., "lines": [...]}]} or {"error": "..."}.
    """
    try:
        r = httpx.get(
            "http://localhost:3100/loki/api/v1/query_range",
            params={"query": logql, "limit": limit, "since": f"{since_minutes}m"},
            timeout=15,
        )
        r.raise_for_status()
        streams = []
        for s in r.json()["data"]["result"]:
            lines = [v[1][:500] for v in s["values"]]  # truncate long lines
            streams.append({"labels": s["stream"], "lines": lines})
        return {"streams": streams, "truncated_to": limit}
    except Exception as e:
        return {"error": str(e)}

if __name__ == "__main__":
    mcp.run(transport="streamable-http")
