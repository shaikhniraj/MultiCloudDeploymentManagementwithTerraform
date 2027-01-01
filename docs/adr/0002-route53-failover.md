# ADR 2: Route 53 moves customers to a healthy cloud

- Status: accepted. Tested from AWS to Azure and back on 23 December 2026, and from AWS to Google Cloud and back on 29 December 2026.
- Written: 22 December 2026
- Owner: Niraj Shaikh

## Context

CloudCart runs on AWS, with Azure and Google Cloud as standbys ([ADR 1](0001-active-passive.md)).
Customers use one address, `app.cloudcarts.shop`. Something must notice that a cloud has
failed and send customers to the next one, without waiting for a person.

## Decision

We use **DNS failover with Amazon Route 53**.

- Route 53 checks each cloud every 30 seconds. It asks for `/api/products/categories`,
  which works only if the catalogue service and its database work.
- After 3 failed checks, about 90 seconds, the cloud counts as unhealthy.
- DNS then answers with the next healthy cloud: AWS, then Azure, then Google Cloud.
- DNS answers for the standbys may be kept for 60 seconds, so changes spread quickly.
- When AWS is healthy again, customers go back to it automatically. During a takeover we put
  AWS on hold to stop this.

Terraform creates all of it, in `infra/live/dns`.

## Alternatives

| Option | Why not |
|---|---|
| Change the DNS by hand | Slow, and somebody must be awake to do it |
| A global load balancer or proxy, such as Cloudflare | Can switch faster, but adds another provider and all traffic passes through it |
| Azure Traffic Manager | Also does DNS failover, but our main cloud and Terraform state are already on AWS |

## Consequences

Good:

- The switch is automatic.
- It works with any cloud, because it needs only an address to check.
- It is cheap: under 3 USD a month for the zone and three health checks.
- The check tests the real app and its database, not only the server.

Bad:

- The switch is not instant. In the test on 29 December, products loaded again after about 5 minutes.
- Some networks and browsers keep the old address for longer.
- Route 53 belongs to AWS, so we still depend on one provider for DNS. We accept this: AWS
  promises 100% availability for Route 53 DNS answers, and failover needs no manual DNS change.
- Cluster addresses change after each restart, so a script must update the DNS.

## Future work

- Measure the switching time to the second, with a script that runs as a customer.
  Results so far are in the [failover runbook](../runbooks/failover.md).
- Add a second DNS provider, to remove the dependency on Route 53.
