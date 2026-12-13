"""Unused-resource finder. Report only.

Walks one account and reports resources that cost money and look abandoned:
unattached EBS volumes, idle Elastic IPs, old snapshots and long-stopped instances.
It never changes anything. The role it runs as holds Describe calls and a publish
permission, so even a code mistake cannot delete a resource. Anything tagged
CostHygiene=keep is skipped. The report goes to the log, to CloudWatch metrics and,
when there are findings, to the alerts topic.
"""
import json
import os
import re
from datetime import datetime, timedelta, timezone

import boto3

SNS_TOPIC_ARN = os.environ.get("SNS_TOPIC_ARN", "")
METRIC_NAMESPACE = os.environ.get("METRIC_NAMESPACE", "Remediation")
VOLUME_MIN_AGE_DAYS = int(os.environ.get("VOLUME_MIN_AGE_DAYS", "7"))
SNAPSHOT_MAX_AGE_DAYS = int(os.environ.get("SNAPSHOT_MAX_AGE_DAYS", "90"))
STOPPED_MAX_AGE_DAYS = int(os.environ.get("STOPPED_MAX_AGE_DAYS", "14"))

KEEP_TAG = ("CostHygiene", "keep")
BACKUP_TAG = "aws:backup:source-resource"

# List prices for us-east-1, used for a rough monthly figure. They are estimates.
GP3_USD_PER_GB_MONTH = 0.08
SNAPSHOT_USD_PER_GB_MONTH = 0.05
IDLE_EIP_USD_PER_MONTH = 3.65  # $0.005 an hour, 730 hours

_STOP_TIME = re.compile(r"\((\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) GMT\)")


def _tags(resource: dict) -> dict:
    return {t["Key"]: t["Value"] for t in resource.get("Tags", [])}


def _kept(resource: dict) -> bool:
    return _tags(resource).get(KEEP_TAG[0]) == KEEP_TAG[1]


def _finding(category: str, resource_id: str, reason: str, usd, **extra) -> dict:
    return {"category": category, "resource_id": resource_id, "reason": reason,
            "estimated_monthly_usd": usd, **extra}


def unattached_volumes(ec2, now: datetime, min_age_days: int) -> list[dict]:
    found = []
    pages = ec2.get_paginator("describe_volumes").paginate(
        Filters=[{"Name": "status", "Values": ["available"]}])
    for page in pages:
        for v in page["Volumes"]:
            age = (now - v["CreateTime"]).days
            if v.get("State") != "available" or _kept(v) or age < min_age_days:
                continue
            found.append(_finding("unattached_volume", v["VolumeId"],
                                  f"not attached to any instance, {age} days old",
                                  round(v["Size"] * GP3_USD_PER_GB_MONTH, 2), size_gib=v["Size"]))
    return found


def idle_elastic_ips(ec2) -> list[dict]:
    found = []
    for a in ec2.describe_addresses()["Addresses"]:
        if a.get("AssociationId") or a.get("InstanceId") or a.get("NetworkInterfaceId") or _kept(a):
            continue
        # The address itself is left out of the report on purpose.
        found.append(_finding("idle_elastic_ip", a["AllocationId"], "allocated but not associated",
                              IDLE_EIP_USD_PER_MONTH))
    return found


def _image_snapshot_ids(ec2) -> set[str]:
    ids = set()
    for image in ec2.describe_images(Owners=["self"])["Images"]:
        for mapping in image.get("BlockDeviceMappings", []):
            snap = mapping.get("Ebs", {}).get("SnapshotId")
            if snap:
                ids.add(snap)
    return ids


def old_snapshots(ec2, now: datetime, max_age_days: int) -> list[dict]:
    in_use = _image_snapshot_ids(ec2)
    found = []
    for page in ec2.get_paginator("describe_snapshots").paginate(OwnerIds=["self"]):
        for s in page["Snapshots"]:
            age = (now - s["StartTime"]).days
            tags = _tags(s)
            if (age < max_age_days or s["SnapshotId"] in in_use or BACKUP_TAG in tags or _kept(s)):
                continue
            found.append(_finding("old_snapshot", s["SnapshotId"], f"{age} days old and backs no image",
                                  round(s.get("VolumeSize", 0) * SNAPSHOT_USD_PER_GB_MONTH, 2)))
    return found


def _stopped_since(instance: dict):
    match = _STOP_TIME.search(instance.get("StateTransitionReason", ""))
    if not match:
        return None
    return datetime.strptime(match.group(1), "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc)


def stopped_instances(ec2, now: datetime, max_age_days: int) -> list[dict]:
    found = []
    pages = ec2.get_paginator("describe_instances").paginate(
        Filters=[{"Name": "instance-state-name", "Values": ["stopped"]}])
    for page in pages:
        for reservation in page["Reservations"]:
            for i in reservation["Instances"]:
                since = _stopped_since(i)
                # No readable stop time means no claim about how long it has been stopped.
                if since is None or _kept(i) or now - since < timedelta(days=max_age_days):
                    continue
                found.append(_finding("stopped_instance", i["InstanceId"],
                                      f"stopped for {(now - since).days} days", None))
    return found


def build_report(findings: list[dict], now: datetime) -> dict:
    by_category: dict[str, int] = {}
    for f in findings:
        by_category[f["category"]] = by_category.get(f["category"], 0) + 1
    total = round(sum(f["estimated_monthly_usd"] or 0 for f in findings), 2)
    return {"mode": "report_only", "generated_at": now.isoformat(), "total_findings": len(findings),
            "estimated_monthly_usd": total, "by_category": by_category, "findings": findings}


def find_waste(ec2, now: datetime) -> dict:
    findings = (unattached_volumes(ec2, now, VOLUME_MIN_AGE_DAYS)
                + idle_elastic_ips(ec2)
                + old_snapshots(ec2, now, SNAPSHOT_MAX_AGE_DAYS)
                + stopped_instances(ec2, now, STOPPED_MAX_AGE_DAYS))
    return build_report(findings, now)


def lambda_handler(event, context):
    now = datetime.now(timezone.utc)
    report = find_waste(boto3.client("ec2"), now)
    print(json.dumps({"level": "info", "message": "waste report", **report}, default=str))

    cw = boto3.client("cloudwatch")
    metrics = [{"MetricName": "WasteFindings", "Dimensions": [{"Name": "Category", "Value": c}],
                "Value": n, "Unit": "Count"} for c, n in report["by_category"].items()]
    metrics.append({"MetricName": "WasteFindingsTotal", "Value": report["total_findings"], "Unit": "Count"})
    cw.put_metric_data(Namespace=METRIC_NAMESPACE, MetricData=metrics)

    if report["total_findings"] and SNS_TOPIC_ARN:
        boto3.client("sns").publish(
            TopicArn=SNS_TOPIC_ARN,
            Subject=f"[Cost hygiene] {report['total_findings']} unused resources, about "
                    f"${report['estimated_monthly_usd']} a month",
            Message=json.dumps(report, indent=2, default=str))
    return {k: v for k, v in report.items() if k != "findings"}
