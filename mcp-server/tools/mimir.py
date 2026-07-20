import httpx

from common import mcp

_MIMIR = "http://localhost:9009/prometheus/api/v1"


@mcp.tool()
def query_mimir(promql: str, range_minutes: int = 0) -> dict:
    """Query procal's metrics (Mimir, Prometheus-compatible) with PromQL.

    Only these metric families exist (Alloy allowlists them): up,
    node_cpu_seconds_total, node_memory_(MemTotal|MemAvailable)_bytes,
    node_disk_(read|written)_bytes_total, node_filesystem_(avail|size)_bytes,
    node_network_(receive|transmit)_bytes_total, node_systemd_unit_state,
    node_boot_time_seconds, node_time_seconds, http_requests_total,
    http_request_duration_seconds_(count|sum|bucket).
    Common labels: service, env, instance, job.

    Examples (these power the actual alert rules):
      up{job="procal/server"} == 0                              -> app process down
      100 * sum by (service) (rate(http_requests_total{status=~"5.*"}[5m]))
        / sum by (service) (rate(http_requests_total[5m]))      -> 5xx %%
      histogram_quantile(0.95, sum by (le, service)
        (rate(http_request_duration_seconds_bucket[5m])))       -> p95 latency
      100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) -> mem %%

    Args:
        promql: the PromQL expression.
        range_minutes: 0 (default) = instant value now; > 0 = trend over the
            last N minutes (~30 points), useful for "was it rising?".

    Returns {"result": [{"labels": ..., "value": ...}]} for instant queries,
    {"result": [{"labels": ..., "points": [[unix_ts, value], ...]}]} for ranges,
    or {"error": "..."}.
    """
    try:
        if range_minutes > 0:
            import time

            end = int(time.time())
            start = end - range_minutes * 60
            step = max(15, range_minutes * 60 // 30)  # cap ~30 points per series
            r = httpx.get(
                f"{_MIMIR}/query_range",
                params={"query": promql, "start": start, "end": end, "step": step},
                timeout=15,
            )
        else:
            r = httpx.get(f"{_MIMIR}/query", params={"query": promql}, timeout=15)
        r.raise_for_status()
        out = []
        for s in r.json()["data"]["result"][:20]:  # cap series count, keep tokens small
            labels = s.get("metric", {})
            if "value" in s:  # instant vector: [ts, "v"]
                out.append({"labels": labels, "value": s["value"][1]})
            else:  # range matrix: [[ts, "v"], ...]
                out.append({"labels": labels,
                            "points": [[int(t), v] for t, v in s.get("values", [])]})
        return {"result": out, "series_capped_at": 20}
    except Exception as e:
        return {"error": str(e)}
