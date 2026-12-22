# ADR 1: AWS serves customers, Azure and Google Cloud stand by

- Status: accepted. AWS and the DNS failover are built; the standbys and backups are in progress.
- Written: 22 December 2026
- Owner: Niraj Shaikh

## Context

CloudCart must stay available when a whole cloud provider fails, so it runs on AWS (EKS),
Azure (AKS) and Google Cloud (GKE). We had to decide which clouds serve customers at the
same time.

The hard part is the database. If two clouds accept orders at once, both databases change,
and they must always agree on stock and orders.

## Decision

We use **active-passive**. AWS is active: it serves all customers and holds the main
database. Azure and Google Cloud are passive: they run a smaller copy of the app in
read-only mode.

- If AWS fails, DNS sends customers to Azure, then to Google Cloud. This is automatic.
- Customers can browse on a standby, but not order. A person must allow orders there.
- The standbys get their data from backups that AWS makes every 15 minutes.

## Alternatives

| Option | Why not |
|---|---|
| One cloud only | Simplest and cheapest, but a failure of that cloud stops the shop |
| Active-active: all clouds take orders | Needs a database that accepts writes in several clouds. Too complex and expensive for this project |
| Cold standby: create the other cluster only when AWS fails | Cheaper, but customers wait while the cluster is created and the data is restored. Creating a cluster could also fail during a large outage |
| Standby databases that follow AWS continuously | Loses less data, but takes more work. See future work |

## Consequences

Good:

- The shop can survive the loss of a whole cloud.
- Only one database accepts orders, so the data cannot conflict.
- The standbys run fewer copies of the app, so they need fewer resources.

Bad:

- Up to 15 minutes of orders can be lost if AWS fails.
- Customers cannot order during a failover until a person does the takeover.
- We pay for standby clusters that normally serve no customers.
- Going back to AWS after a takeover is manual work.

Targets, not measured yet: customers can browse again in under 3 minutes, and at most
15 minutes of data is lost.

## Future work

After submission, in this order:

1. **Database replication.** Azure keeps a live, read-only copy of the AWS database
   (proposed tool: CloudNativePG). If AWS fails, a person promotes the copy to be the main
   database. Data loss could drop from 15 minutes to seconds. It needs a secure connection
   between the clouds, and a way to stop the old AWS database so that there are never two
   main databases.
2. **Active-active.** More than one cloud takes orders. The method is not decided yet.

The goal is one script that sets up the strategy the user chooses.
