from common import mcp

import tools.loki
import tools.bitbucket
import tools.mimir
import tools.grafana_alerts
import tools.tempo
import tools.aws

if __name__ == "__main__":
    mcp.run(transport="streamable-http")
