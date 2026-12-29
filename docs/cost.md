# Cost report

Read on 29 December 2026. All amounts are in US dollars.

**AWS has cost $5.56 so far in December, including tax.** This does not yet include the session on
29 December, because cost pages are one to two days late. The final numbers must be read again after
the last clusters are deleted.

## Cost by cloud

| Cloud | Budget | Estimate per hour | Real total | Paid by credit |
|---|---|---|---|---|
| AWS | 5 | 0.17 | 5.56 so far | to be confirmed |
| Azure | 30 | 0.16 | to be added | to be confirmed |
| Google Cloud | 30 | 0.06 | to be added | to be confirmed |
| Domain | none | none | to be added | no |

The budgets only send e-mails. They do not stop the spending.

## What AWS charged for

| Service | Cost | Why |
|---|---|---|
| AWS Config | 2.43 | It records every change to a resource. Each cluster start and stop makes many changes |
| Key Management Service | 0.91 | A key that was already in the account |
| Tax | 0.90 | |
| Route 53 | 0.64 | The DNS zone and the health checks |
| EKS | 0.36 | The Kubernetes control plane, about 3.6 hours |
| Servers (EC2) | 0.13 | Mostly Spot nodes |
| Load balancer | 0.10 | |
| Public IP addresses, disks, storage | 0.08 | |

Source: AWS Cost Explorer, grouped by service. AWS still marks these numbers as estimates.

## What we learned

- **Running the cluster was cheap.** The control plane, servers, load balancer, addresses and disks cost
  about $0.67 before tax.
- **AWS Config was the surprise.** It was not in our estimate, and it cost more than the cluster. It was
  already on in the account and is not part of our Terraform. Its cost grows with every start and stop,
  not with the hours.
- **We went over the AWS budget of $5.** Our estimate counted only the hours of the cluster.

## What kept the cost low

- Clusters are deleted after every session.
- No NAT gateway on AWS, which saves about $1 a day.
- Spot nodes on AWS and Google Cloud.
- One zone for Google Cloud, so its monthly credit covers the control plane.
- Small standbys, with one copy of most services.
- A free certificate for HTTPS.

## Still to do

- [ ] Add the real totals for Azure and Google Cloud.
- [ ] Add the price of the domain.
- [ ] Read the AWS total again after the last session.
- [ ] Take a screenshot of each cost page, with the account IDs hidden.
