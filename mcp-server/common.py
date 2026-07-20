import json

import boto3
from mcp.server.fastmcp import FastMCP

mcp = FastMCP("procal-observability", host="0.0.0.0", port=8088)

_secret_cache: dict = {}

def _ai_secret() -> dict:
    if "v" not in _secret_cache:
        sm = boto3.client("secretsmanager", region_name="ap-southeast-3")
        _secret_cache["v"] = json.loads(
            sm.get_secret_value(SecretId="group5-procal-ai-sm")["SecretString"])
    return _secret_cache["v"]
