#!/usr/bin/env python3
"""Render s2-security.png, the S2 detection flow, with official AWS icons.

Install diagrams and Graphviz, then run python3 docs/s2-security.py.
"""

from pathlib import Path

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import EC2ContainerRegistry
from diagrams.aws.integration import SNS, StepFunctions
from diagrams.aws.management import Organizations
from diagrams.aws.security import Detective, Guardduty, IAMAccessAnalyzer, Inspector, Macie, SecurityHub
from diagrams.aws.storage import S3

RETAINED = {"bgcolor": "#eef6ff", "color": "#7299bd", "fontsize": "17"}
EXTERNAL = {"bgcolor": "#f3f3f3", "color": "#8c8c8c", "fontsize": "17"}

with Diagram(
    "S2 security services | delegated to the security account",
    filename=str(Path(__file__).resolve().with_name("s2-security")),
    show=False,
    direction="LR",
    graph_attr={"fontsize": "22", "labelloc": "t", "bgcolor": "white", "pad": "0.5", "nodesep": "0.8", "ranksep": "1.0"},
    node_attr={"fontsize": "13"},
    edge_attr={"fontsize": "11"},
):
    with Cluster("Management account", graph_attr=RETAINED):
        org = Organizations("Organization root\nS3 policy block-public-access-all\ndeny-disable-detective SCP")

    with Cluster("Member accounts, sandbox shown", graph_attr=EXTERNAL):
        bucket = S3("Buckets\naccount-level Block\nPublic Access on")
        ecr = EC2ContainerRegistry("ECR\nInspector scanning")

    with Cluster("Security account | delegated administrator", graph_attr=RETAINED):
        guardduty = Guardduty("GuardDuty\nS3, EKS, EBS, RDS,\nLambda plans")
        inspector = Inspector("Inspector\nEC2, ECR, Lambda")
        macie = Macie("Macie")
        analyzer = IAMAccessAnalyzer("Access Analyzer\norganization zone")
        detective = Detective("Detective")
        sechub = SecurityHub("Security Hub central\nconfiguration policy lz-baseline\nCIS 3.0, CIS 1.4.0, FSBP")
        topic = SNS("security-findings\nemail subscription")

    with Cluster("Forensics account", graph_attr=RETAINED):
        runbook = StepFunctions("Forensics runbook")

    org >> Edge(label="enforces") >> bucket
    org >> Edge(style="dotted", label="auto-enable") >> guardduty
    ecr >> Edge(label="images") >> inspector
    for svc in (guardduty, inspector):
        svc >> Edge(style="dashed") >> sechub
    guardduty >> Edge(label="high and critical") >> topic
    sechub >> Edge(label="high and critical") >> topic
    topic >> Edge(label="one-way subscribe") >> runbook
