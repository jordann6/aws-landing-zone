"""Unused-resource finder tests. EC2 is a fake that returns canned pages, so each
rule is checked against resources that should and should not be reported."""
import importlib
import os
import sys
from datetime import datetime, timedelta, timezone

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lambda"))

os.environ.update({
    "SNS_TOPIC_ARN": "arn:aws:sns:us-east-1:111122223333:remediation-alerts",
    "AWS_DEFAULT_REGION": "us-east-1",
})

import waste_finder as wf  # noqa: E402

NOW = datetime(2026, 12, 13, 12, 0, tzinfo=timezone.utc)


def days_ago(n):
    return NOW - timedelta(days=n)


class FakeEC2:
    def __init__(self, volumes=(), addresses=(), snapshots=(), images=(), reservations=()):
        self._d = {"volumes": list(volumes), "addresses": list(addresses),
                   "snapshots": list(snapshots), "images": list(images),
                   "reservations": list(reservations)}
        self.calls = []

    def get_paginator(self, name):
        outer = self
        key = {"describe_volumes": "Volumes", "describe_snapshots": "Snapshots",
               "describe_instances": "Reservations"}[name]
        src = {"describe_volumes": "volumes", "describe_snapshots": "snapshots",
               "describe_instances": "reservations"}[name]

        class P:
            def paginate(self, **kwargs):
                outer.calls.append((name, kwargs))
                return [{key: outer._d[src]}]
        return P()

    def describe_addresses(self, **kwargs):
        self.calls.append(("describe_addresses", kwargs))
        return {"Addresses": self._d["addresses"]}

    def describe_images(self, **kwargs):
        self.calls.append(("describe_images", kwargs))
        return {"Images": self._d["images"]}


def vol(vid, state="available", age=30, size=1, tags=None):
    return {"VolumeId": vid, "State": state, "Size": size, "CreateTime": days_ago(age),
            "Tags": [{"Key": k, "Value": v} for k, v in (tags or {}).items()]}


def test_unattached_volume_is_reported_with_an_estimated_cost():
    found = wf.unattached_volumes(FakeEC2(volumes=[vol("vol-1", size=100)]), NOW, min_age_days=7)
    assert [f["resource_id"] for f in found] == ["vol-1"]
    assert found[0]["estimated_monthly_usd"] == 8.0
    assert found[0]["category"] == "unattached_volume"


def test_volume_younger_than_the_grace_period_is_left_alone():
    assert wf.unattached_volumes(FakeEC2(volumes=[vol("vol-new", age=2)]), NOW, min_age_days=7) == []


def test_volume_that_is_attached_is_never_reported():
    ec2 = FakeEC2(volumes=[vol("vol-used", state="in-use")])
    assert wf.unattached_volumes(ec2, NOW, min_age_days=0) == []


def test_keep_tag_exempts_a_volume():
    ec2 = FakeEC2(volumes=[vol("vol-keep", tags={"CostHygiene": "keep"})])
    assert wf.unattached_volumes(ec2, NOW, min_age_days=0) == []


def test_volume_query_asks_for_available_volumes_only():
    ec2 = FakeEC2()
    wf.unattached_volumes(ec2, NOW, min_age_days=0)
    name, kwargs = ec2.calls[0]
    assert kwargs["Filters"] == [{"Name": "status", "Values": ["available"]}]


def test_idle_elastic_ip_is_reported_and_an_associated_one_is_not():
    ec2 = FakeEC2(addresses=[
        {"AllocationId": "eipalloc-idle", "PublicIp": "203.0.113.10"},
        {"AllocationId": "eipalloc-used", "PublicIp": "203.0.113.11", "AssociationId": "eipassoc-1"},
    ])
    found = wf.idle_elastic_ips(ec2)
    assert [f["resource_id"] for f in found] == ["eipalloc-idle"]
    assert found[0]["estimated_monthly_usd"] == 3.65


def test_elastic_ip_report_does_not_carry_the_address_itself():
    found = wf.idle_elastic_ips(FakeEC2(addresses=[{"AllocationId": "eipalloc-idle", "PublicIp": "203.0.113.10"}]))
    assert "203.0.113.10" not in str(found)


def snap(sid, age, size=10, tags=None, desc=""):
    return {"SnapshotId": sid, "StartTime": days_ago(age), "VolumeSize": size, "Description": desc,
            "Tags": [{"Key": k, "Value": v} for k, v in (tags or {}).items()]}


def test_old_snapshot_is_reported_and_a_recent_one_is_not():
    ec2 = FakeEC2(snapshots=[snap("snap-old", 200), snap("snap-new", 10)])
    found = wf.old_snapshots(ec2, NOW, max_age_days=90)
    assert [f["resource_id"] for f in found] == ["snap-old"]
    assert found[0]["estimated_monthly_usd"] == 0.5


def test_snapshot_backing_an_image_is_not_reported():
    ec2 = FakeEC2(snapshots=[snap("snap-ami", 400)],
                  images=[{"ImageId": "ami-1", "BlockDeviceMappings": [{"Ebs": {"SnapshotId": "snap-ami"}}]}])
    assert wf.old_snapshots(ec2, NOW, max_age_days=90) == []


def test_aws_backup_recovery_points_are_not_reported():
    ec2 = FakeEC2(snapshots=[snap("snap-bk", 400, tags={"aws:backup:source-resource": "x"})])
    assert wf.old_snapshots(ec2, NOW, max_age_days=90) == []


def test_snapshot_query_is_limited_to_this_account():
    ec2 = FakeEC2()
    wf.old_snapshots(ec2, NOW, max_age_days=90)
    assert [k for n, k in ec2.calls if n == "describe_snapshots"][0]["OwnerIds"] == ["self"]


def stopped(iid, age, tags=None):
    when = days_ago(age).strftime("%Y-%m-%d %H:%M:%S GMT")
    return {"Instances": [{"InstanceId": iid, "State": {"Name": "stopped"},
                           "StateTransitionReason": f"User initiated ({when})",
                           "Tags": [{"Key": k, "Value": v} for k, v in (tags or {}).items()]}]}


def test_long_stopped_instance_is_reported():
    found = wf.stopped_instances(FakeEC2(reservations=[stopped("i-old", 40)]), NOW, max_age_days=14)
    assert [f["resource_id"] for f in found] == ["i-old"]


def test_recently_stopped_instance_is_not_reported():
    assert wf.stopped_instances(FakeEC2(reservations=[stopped("i-new", 3)]), NOW, max_age_days=14) == []


def test_stopped_instance_with_no_readable_stop_time_is_not_guessed_at():
    res = {"Instances": [{"InstanceId": "i-x", "State": {"Name": "stopped"}, "StateTransitionReason": ""}]}
    assert wf.stopped_instances(FakeEC2(reservations=[res]), NOW, max_age_days=14) == []


def test_instance_query_asks_for_stopped_instances_only():
    ec2 = FakeEC2()
    wf.stopped_instances(ec2, NOW, max_age_days=14)
    assert ec2.calls[0][1]["Filters"] == [{"Name": "instance-state-name", "Values": ["stopped"]}]


def test_report_totals_every_category_and_counts_findings():
    findings = [{"category": "unattached_volume", "resource_id": "v", "estimated_monthly_usd": 8.0},
                {"category": "idle_elastic_ip", "resource_id": "e", "estimated_monthly_usd": 3.65},
                {"category": "stopped_instance", "resource_id": "i", "estimated_monthly_usd": None}]
    r = wf.build_report(findings, NOW)
    assert r["total_findings"] == 3
    assert r["estimated_monthly_usd"] == 11.65
    assert r["by_category"] == {"unattached_volume": 1, "idle_elastic_ip": 1, "stopped_instance": 1}
    assert r["mode"] == "report_only"


def test_the_finder_has_no_code_path_that_changes_resources():
    src = open(os.path.join(os.path.dirname(wf.__file__), "waste_finder.py")).read()
    for verb in ("delete_", "terminate_", "release_address", "stop_instances", "modify_", "detach_"):
        assert verb not in src
