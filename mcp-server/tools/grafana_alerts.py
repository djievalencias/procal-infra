import httpx

from common import _ai_secret, mcp


@mcp.tool()
def list_active_alerts() -> dict:
    """List ALL currently firing/pending Grafana alerts — use this to see whether
    the alert being investigated is isolated or part of a wider incident (e.g.
    HostDown + HighErrorRate together points at the box, not the app).

    Returns {"alerts": [{"name", "state", "labels", "active_at", "summary"}]}
    or {"error": "..."} (including when no grafana_api_token is configured).
    """
    try:
        token = _ai_secret().get("grafana_api_token", "")
        if not token:
            return {"error": "grafana_api_token not set in group5-procal-ai-sm; "
                             "alert listing unavailable"}
        r = httpx.get(
            "http://localhost:3000/api/prometheus/grafana/api/v1/alerts",
            headers={"Authorization": f"Bearer {token}"},
            timeout=15,
        )
        r.raise_for_status()
        alerts = []
        for a in r.json().get("data", {}).get("alerts", [])[:25]:  # cap for token budget
            alerts.append({
                "name": a.get("labels", {}).get("alertname", "unknown"),
                "state": a.get("state"),
                "labels": a.get("labels", {}),
                "active_at": a.get("activeAt"),
                "summary": a.get("annotations", {}).get("summary", ""),
            })
        return {"alerts": alerts, "capped_at": 25}
    except Exception as e:
        return {"error": str(e)}
