# ADR 4: Postgres runs inside Kubernetes

- Status: accepted. Tested on EKS; the backups are in progress.
- Written: 22 December 2026
- Owner: Niraj Shaikh

## Context

CloudCart keeps its products and orders in a Postgres database. The database must work on
AWS, Azure and Google Cloud, and a backup from one cloud must restore on another
([ADR 1](0001-active-passive.md)).

Each cloud also sells a managed database: Amazon RDS, Azure Database for PostgreSQL and
Google Cloud SQL. The provider then does the backups, updates and repairs, for a higher price.

## Decision

We run **Postgres 16 inside each Kubernetes cluster**, from the same Helm chart as the app.

- It is a StatefulSet: a pod with a fixed name that keeps its own disk.
- The disk is 10 GB and separate from the pod, so data survives when the pod restarts.
- There is one copy of Postgres in each cluster.
- The catalogue and orders services have separate logins and separate schemas.
- A backup job on AWS will copy the data to all three clouds every 15 minutes.

## Alternatives

| Option | Why not |
|---|---|
| A managed database in each cloud | More reliable and less work, but costs more, and needs different Terraform code for each cloud |
| One managed database shared by all clouds | If its cloud fails, every cloud loses the data |
| A Postgres operator, such as CloudNativePG | Can run several copies and replace a failed one, but it is one more tool to learn. Planned with replication |

## Consequences

Good:

- The database is the same on every cloud, so one chart and one restore method work everywhere.
- There is no extra database bill: it uses the nodes we already pay for, plus a small disk.
- It starts and stops together with the cluster, and also runs on a laptop and in CI.

Bad:

- We are responsible for backups, updates and repairs.
- There is only one copy. If it stops, the shop stops until it starts again.
- `aws-down.ps1` deletes the disk with the cluster. Without a backup, the data is lost.
- The disk stays in one availability zone, so Postgres can start only on a node in that zone.

## In production

We would use a managed database with a second copy in another availability zone, because
customer orders are worth more than the money saved.
