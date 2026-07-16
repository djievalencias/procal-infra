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

@mcp.tool()
def get_pipeline_logs(repo: str, build_number: int, step: str | None = None,
                      tail_lines: int = 100) -> dict:
    """Fetch the log of a Bitbucket pipeline step — answers "WHY did this build fail?".

    Use get_recent_deploys first to find the repo and build_number, then call
    this. Without `step`, picks the FAILED step automatically (or the last
    step if none failed). Returns the log tail only — pipeline logs can be
    huge, so ask for more lines rather than assuming you saw everything.

    Args:
        repo: one of "maps", "dora", "boots", "infra"
        build_number: the pipeline's build number (from get_recent_deploys)
        step: optional step-name filter, case-insensitive substring
              (e.g. "molecule", "sonar", "release")
        tail_lines: how many lines from the END of the log (default 100)

    Returns {"repo", "build_number", "step", "step_result", "steps_available",
    "log_tail": [...], "truncated": bool} or {"error": "..."}.
    """
    try:
        creds = _ai_secret()
        auth = (creds["ATLASSIAN_EMAIL"], creds["ATLASSIAN_API_TOKEN"])
    except Exception as e:
        return {"error": f"bitbucket credentials unavailable: {e}"}

    workspace = os.environ.get("BITBUCKET_WORKSPACE", "academytools")
    if repo not in REPOS:
        return {"error": f"unknown repo '{repo}' — one of {list(REPOS)}"}
    base = f"https://api.bitbucket.org/2.0/repositories/{workspace}/{REPOS[repo]}/pipelines/{build_number}"
    try:
        r = httpx.get(f"{base}/steps/", auth=auth, timeout=15)
        r.raise_for_status()
        steps = r.json().get("values", [])
        if not steps:
            return {"error": f"build {build_number} has no steps (does it exist?)"}

        names = [(s.get("name") or "?") for s in steps]
        chosen = None
        if step:  # explicit name filter, case-insensitive substring
            chosen = next((s for s in steps
                           if step.lower() in (s.get("name") or "").lower()), None)
            if chosen is None:
                return {"error": f"no step matching '{step}'", "steps_available": names}
        else:     # default: the failed step, else the last one
            chosen = next((s for s in steps
                           if ((s.get("state") or {}).get("result") or {}).get("name") == "FAILED"),
                          steps[-1])

        lr = httpx.get(f"{base}/steps/{chosen['uuid']}/log", auth=auth, timeout=20)
        if lr.status_code in (301, 302, 307, 308):
            # Bitbucket stores step logs in S3 and redirects to a presigned URL.
            # Follow it WITHOUT our Basic auth — S3 rejects a second auth mechanism.
            lr = httpx.get(lr.headers["location"], timeout=30)
        lr.raise_for_status()
        lines = lr.text.splitlines()
        tail = [ln[:500] for ln in lines[-max(1, tail_lines):]]
        return {
            "repo": repo,
            "build_number": build_number,
            "step": chosen.get("name"),
            "step_result": ((chosen.get("state") or {}).get("result") or {}).get("name")
                           or (chosen.get("state") or {}).get("name"),
            "steps_available": names,
            "log_tail": tail,
            "truncated": len(lines) > len(tail),
            "total_lines": len(lines),
        }
    except Exception as e:
        return {"error": str(e)}


if __name__ == "__main__":
    mcp.run(transport="streamable-http")
