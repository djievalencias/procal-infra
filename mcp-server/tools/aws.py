import boto3

from common import mcp

REGION = "ap-southeast-3"


@mcp.tool()
def get_aws_state(service: str | None = None) -> dict:
    """Current AWS state of procal's fleet — is a box RUNNING, STOPPED, or gone?

    This is the GROUND TRUTH a metric alert can't give you. ServerDown /
    AppTargetDown only know a target stopped reporting — they can't tell a
    crashed process from a deliberately stopped instance. Call this right after
    list_active_alerts: if the instance is "stopped" with a "User initiated"
    reason, someone shut it down on purpose — likely NOT an incident.

    Covers EC2 (+ ASG desired/healthy counts and RDS status) in ap-southeast-3.

    Args:
        service: filter EC2 to one Service tag (e.g. "maps", "grafana",
            "atlantis", "dora"); omit to return the whole procal fleet.

    Returns {"instances": [{name, service, state, state_reason, type,
    private_ip, id}], "asgs": [...], "rds": [...], "errors": {...}}
    or {"error": "..."} if the core EC2 call fails.
    """
    try:
        ec2 = boto3.client("ec2", region_name=REGION)
        filters = [{"Name": "tag:Name", "Values": ["group5-procal-*"]}]
        if service:
            filters.append({"Name": "tag:Service", "Values": [service]})
        instances = []
        for res in ec2.describe_instances(Filters=filters).get("Reservations", []):
            for i in res.get("Instances", []):
                tags = {t["Key"]: t["Value"] for t in i.get("Tags", [])}
                instances.append({
                    "name": tags.get("Name", "?"),
                    "service": tags.get("Service"),
                    "state": i["State"]["Name"],
                    "state_reason": i.get("StateTransitionReason") or "",
                    "type": i["InstanceType"],
                    "private_ip": i.get("PrivateIpAddress"),
                    "id": i["InstanceId"],
                })
        instances.sort(key=lambda x: x["name"])
    except Exception as e:
        return {"error": f"ec2 describe failed: {e}"}

    errors = {}
    asgs = []
    try:
        asg = boto3.client("autoscaling", region_name=REGION)
        for g in asg.describe_auto_scaling_groups().get("AutoScalingGroups", []):
            if not g["AutoScalingGroupName"].startswith("group5-procal"):
                continue
            asgs.append({
                "name": g["AutoScalingGroupName"],
                "desired": g["DesiredCapacity"],
                "min": g["MinSize"],
                "max": g["MaxSize"],
                "healthy": sum(1 for inst in g.get("Instances", [])
                               if inst.get("HealthStatus") == "Healthy"),
            })
    except Exception as e:
        errors["asgs"] = str(e)

    rds = []
    try:
        r = boto3.client("rds", region_name=REGION)
        for db in r.describe_db_instances().get("DBInstances", []):
            if not db["DBInstanceIdentifier"].startswith("group5-procal"):
                continue
            rds.append({
                "id": db["DBInstanceIdentifier"],
                "status": db["DBInstanceStatus"],
                "class": db["DBInstanceClass"],
                "multi_az": db["MultiAZ"],
            })
    except Exception as e:
        errors["rds"] = str(e)

    return {"instances": instances, "asgs": asgs, "rds": rds,
            "region": REGION, "returned": len(instances), "errors": errors}
