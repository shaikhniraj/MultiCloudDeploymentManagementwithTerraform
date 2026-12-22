# ADR 3: Public subnets and Spot nodes on AWS

- Status: accepted and tested on EKS
- Written: 22 December 2026
- Owner: Niraj Shaikh

## Context

The EKS cluster needs a network and worker nodes (the servers that run the app). The nodes
must reach the internet, for example to download the container images. This is a student
project with a small budget, and the cluster runs only during work sessions.

The usual production design puts nodes in private subnets, behind a NAT gateway, on
On-Demand servers. That is safer and more stable, but it costs more.

## Decision

1. **Public subnets, no NAT gateway.** The nodes have public IP addresses and reach the
   internet directly. Security groups (firewall rules) control what can connect to them.
2. **Spot nodes.** Two small nodes use spare AWS servers at a lower price. AWS can take them
   back with a two-minute warning.

To reduce the Spot risk:

- We allow two server types, `t3.medium` and `t3a.medium`, so AWS refuses us less often.
- If a node is taken back, the node group asks AWS for a new one.
- The website, catalogue and orders services run two copies each on AWS.
- One setting, `capacity_type`, changes the nodes to On-Demand, for example for a demo.

## Alternatives

| Option | Why not |
|---|---|
| Private subnets with a NAT gateway | Safer, but the gateway costs about 1 USD a day, even with no traffic |
| Private subnets with VPC endpoints | Several endpoints cost money too, and our images are on GitHub, which they do not reach |
| On-Demand nodes only | AWS does not take them back, but they cost more. We estimated that Spot saves 60 to 70% |

## Consequences

Good:

- We save about 1 USD a day on the NAT gateway, and more on the nodes.
- The network is simple, with fewer parts to create and destroy.
- Changing to On-Demand takes one setting, with no code change.

Bad:

- Nodes with public addresses are easier to attack. A wrong firewall rule could expose them.
- AWS can take back a node at any time, or have no Spot servers when we start.
- Postgres has only one copy. If its node is taken back, the shop stops until Postgres
  starts again. Its disk stays in one availability zone, so it needs a node in that zone.
- Both nodes could be taken back together. Then the DNS moves customers to a standby
  ([ADR 2](0002-route53-failover.md)), if one is running.

## In production

We would use private subnets, a NAT gateway in each availability zone, On-Demand nodes for
the database, and Spot only for services that can stop safely.
