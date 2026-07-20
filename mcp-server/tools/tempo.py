import httpx

from common import mcp

_TEMPO = "http://localhost:3200"


@mcp.tool()
def search_tempo(service: str = "", error_only: bool = False,
                 min_duration_ms: int = 0, since_minutes: int = 15,
                 limit: int = 10) -> dict:
    """Search procal's traces (Tempo). Instrumented services: "dora" (FastAPI)
    and "maps" (Next.js) — traces exist for app boxes only. Use this to find
    slow or failing requests around the alert time, then get_trace on one id.

    Args:
        service: filter by service.name ("dora" or "maps"); empty = all.
        error_only: only traces whose root span errored.
        min_duration_ms: only traces slower than this (e.g. 1000 for >1s).
        since_minutes: how far back to search (default 15).
        limit: max traces returned (default 10, keep small).

    Returns {"traces": [{"trace_id", "root_service", "root_name",
    "duration_ms", "start"}]} or {"error": "..."}.
    """
    try:
        import time

        conds = []
        if service:
            conds.append(f'resource.service.name = "{service}"')
        if error_only:
            conds.append("status = error")
        if min_duration_ms > 0:
            conds.append(f"duration > {min_duration_ms}ms")
        q = "{ " + " && ".join(conds) + " }" if conds else "{}"
        end = int(time.time())
        r = httpx.get(
            f"{_TEMPO}/api/search",
            params={"q": q, "start": end - since_minutes * 60, "end": end,
                    "limit": limit},
            timeout=15,
        )
        r.raise_for_status()
        traces = []
        for t in r.json().get("traces", [])[:limit]:
            traces.append({
                "trace_id": t.get("traceID"),
                "root_service": t.get("rootServiceName"),
                "root_name": t.get("rootTraceName"),
                "duration_ms": t.get("durationMs", 0),
                "start": t.get("startTimeUnixNano"),
            })
        return {"traces": traces, "query": q}
    except Exception as e:
        return {"error": str(e)}


@mcp.tool()
def get_trace(trace_id: str) -> dict:
    """Fetch one trace by id (from search_tempo) and summarize its spans —
    which service/operation the time went to and which spans errored.

    Returns {"spans": [{"service", "name", "duration_ms", "error"}]} (errored
    spans first, then slowest; capped at 20) or {"error": "..."}.
    """
    try:
        r = httpx.get(f"{_TEMPO}/api/traces/{trace_id}", timeout=15)
        r.raise_for_status()
        spans = []
        for batch in r.json().get("batches", []):
            svc = ""
            for attr in batch.get("resource", {}).get("attributes", []):
                if attr.get("key") == "service.name":
                    svc = attr.get("value", {}).get("stringValue", "")
            for scope in batch.get("scopeSpans", []):
                for s in scope.get("spans", []):
                    dur_ms = (int(s.get("endTimeUnixNano", 0))
                              - int(s.get("startTimeUnixNano", 0))) / 1e6
                    spans.append({
                        "service": svc,
                        "name": s.get("name", ""),
                        "duration_ms": round(dur_ms, 1),
                        "error": s.get("status", {}).get("code") in (2, "STATUS_CODE_ERROR"),
                    })
        spans.sort(key=lambda x: (not x["error"], -x["duration_ms"]))
        return {"spans": spans[:20], "total_spans": len(spans)}
    except Exception as e:
        return {"error": str(e)}
