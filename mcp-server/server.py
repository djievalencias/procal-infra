import json
import os
import re
from datetime import datetime, timedelta, timezone

import boto3
import httpx
from mcp.server.fastmcp import FastMCP

mcp = FastMCP("procal-observability", host="0.0.0.0", port=8088)

_secret_cache: dict = {}

def _ai_secret() -> dict:
    if "v" not in _secret_cache:
        sm = boto3.client("secretsmanager", region_name="ap-southeast-3")
        _secret_cache["v"] = json.loads(
            sm.get_secret_value(SecretId="group5-procal-ai-sm")["SecretString"])
    return _secret_cache["v"]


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
            lines = [v[1][:500] for v in s["values"]]
            streams.append({"labels": s["stream"], "lines": lines})
        return {"streams": streams, "truncated_to": limit}
    except Exception as e:
        return {"error": str(e)}

def _parse_ts(ts: str) -> datetime:
    return datetime.fromisoformat(re.sub(r"(\.\d{6})\d+", r"\1", ts.replace("Z", "+00:00")))

REPOS = {
    "maps": "maps-learner-5",
    "dora": "dora-learner-5",
    "boots": "boots-learner-5",
    "infra": "procal-infra-5",
}

def _classify(repo_short: str, target: dict) -> str | None:
    if target.get("type") == "pipeline_pullrequest_target":
        return None
    selector = (target.get("selector") or {})
    if selector.get("type") == "custom":
        name = selector.get("pattern", "?")
        if repo_short == "infra" and name == "prod-deploy":
            return "PROD app deploy"
        if repo_short == "infra" and name == "staging-deploy":
            return "staging provision+deploy"
        if repo_short == "infra" and name in ("shared-deploy", "deploy-playbook"):
            return "provisioning"
        return f"custom:{name}"
    ref = target.get("ref_name", "?")
    if ref == "main":
        return ("infra apply (manual gates)" if repo_short == "infra"
                else "staging deploy (continuous)")
    return f"branch:{ref}"


@mcp.tool()
def get_recent_deploys(repo: str | None = None, hours: int = 24, limit: int = 10) -> dict:
    """What deployed recently? Recent Bitbucket pipeline runs across procal's repos.

    Deploys in procal: every merge to main in an app repo auto-deploys STAGING
    ("staging deploy (continuous)"); prod deploys are the infra repo's
    'prod-deploy' custom pipeline ("PROD app deploy"); infra changes apply via
    the infra repo's main pipeline ("infra apply"). PR test runs are excluded.

    Args:
        repo: one of "maps", "dora", "boots", "infra" — or omit to sweep all four
        hours: how far back to look (default 24)
        limit: max entries per repo after filtering (default 10)

    Returns {"deploys": [{"repo", "build_number", "kind", "ref", "commit",
    "commit_msg", "state", "result", "author", "created_on", "url"}, ...]
    newest-first, "stats": {...}} or {"error": "..."}.
    """
    try:
        creds = _ai_secret()
        auth = (creds["ATLASSIAN_EMAIL"], creds["ATLASSIAN_API_TOKEN"])
    except Exception as e:
        return {"error": f"bitbucket credentials unavailable: {e}", "deploys": []}

    workspace = os.environ.get("BITBUCKET_WORKSPACE", "academytools")
    targets = {repo: REPOS[repo]} if repo in REPOS else REPOS
    cutoff = datetime.now(timezone.utc) - timedelta(hours=max(1, hours))
    deploys, errors = [], {}
    for short, slug in targets.items():
        try:
            r = httpx.get(
                f"https://api.bitbucket.org/2.0/repositories/{workspace}/{slug}/pipelines/",
                params={"sort": "-created_on", "pagelen": 25},
                auth=auth,
                timeout=10,
            )
            r.raise_for_status()
            kept = 0
            for p in r.json().get("values", []):
                created = _parse_ts(p["created_on"])
                if created < cutoff:
                    break
                kind = _classify(short, p.get("target", {}))
                if kind is None or kept >= limit:
                    continue
                commit = (p.get("target", {}).get("commit") or {})
                state = p.get("state", {})
                deploys.append({
                    "repo": short,
                    "build_number": p.get("build_number"),
                    "kind": kind,
                    "ref": (p.get("target", {}).get("selector") or {}).get("pattern")
                           or p.get("target", {}).get("ref_name", "?"),
                    "commit": (commit.get("hash") or "")[:8],
                    "commit_msg": ((commit.get("message") or "").splitlines() or [""])[0][:120],
                    "state": state.get("name"),
                    "result": (state.get("result") or {}).get("name"),
                    "author": (p.get("creator") or {}).get("display_name", "?"),
                    "created_on": p.get("created_on"),
                    "url": f"https://bitbucket.org/{workspace}/{slug}/pipelines/results/{p.get('build_number')}",
                })
                kept += 1
        except Exception as e:
            errors[short] = str(e)
    deploys.sort(key=lambda d: d["created_on"] or "", reverse=True)
    return {"deploys": deploys,
            "stats": {"window_hours": hours, "repos": list(targets),
                      "returned": len(deploys), "errors": errors}}


if __name__ == "__main__":
    mcp.run(transport="streamable-http")
