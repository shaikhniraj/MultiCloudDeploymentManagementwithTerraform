# Runbook: DNS failover

Owner: Niraj Shaikh. Last tested: 29 December 2026, AWS to Google Cloud and back.

## How it works

`app.cloudcarts.shop` answers from the first healthy cloud: AWS, then Azure, then Google Cloud.

- Route 53 requests `/api/products/categories` from each cloud every 30 seconds. This needs the catalogue service and its database.
- After 3 failures (about 90 seconds) the cloud is unhealthy and DNS gives the next one. Resolvers may keep the old answer for another 60 seconds.
- The standbys are read-only: customers can browse, but not order, until a person does the takeover.
- When AWS is healthy again, DNS goes back to AWS by itself.

The code is in `infra/live/dns`.

## Which cloud answers now?

```powershell
Clear-DnsClientCache
Invoke-RestMethod http://app.cloudcarts.shop/api/info
```

`cloud` is the cloud that answers. `read_only` shows whether orders are blocked.

## After every cluster restart

The address of the cluster changes. `aws-up.ps1` puts the new AWS address in the DNS by itself. For the other clouds, run this once with the last line of their start script:

```powershell
.\scripts\dns-update.ps1 -Cloud azure -Address IP_ADDRESS
```

It changes one cloud and keeps the others. Do not run `terraform apply` in `infra/live/dns` by hand: without the addresses it removes the records.

## AWS is down: what to do

### Short outage: do nothing

DNS moves to the standby by itself. Customers can browse. Orders come back when AWS does.

### Long outage: takeover

Decide this as a team: going back to AWS afterwards is manual work. The example uses Azure. For Google Cloud, use the context `cloudcart-gcp` and `-Cloud gcp`.

1. Hold AWS out of DNS. Otherwise customers go back to AWS as soon as it recovers, and the new orders are missing there. This moves the AWS health check to port 81, where nothing listens, so it keeps failing:

   ```powershell
   .\scripts\dns-update.ps1 -AwsTraffic hold
   ```

2. If the AWS cluster still answers, stop its backup job, so that it cannot overwrite the newest backup:

   ```powershell
   kubectl --context cloudcart-aws -n cloudcart delete cronjob postgres-backup
   ```

3. If the data on the standby is old, Mueen restores the newest backup. The app on the standby stops during the restore:

   ```powershell
   .\scripts\dr-restore.ps1 -Cloud azure -Context cloudcart-azure-admin
   ```

4. Allow orders on the standby:

   ```powershell
   helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-azure --reuse-values --set orders.readOnly=false --wait
   ```

5. Test. It must end with `All checks passed.` This places a test order:

   ```powershell
   python scripts/smoke_test.py http://app.cloudcarts.shop
   ```

## Going back to AWS

1. Start AWS if needed (`.\scripts\aws-up.ps1`). It updates the address, but the hold stays. Do not start the backup job yet.
2. Block orders on the standby, so that no order is lost during the copy:

   ```powershell
   helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-azure --reuse-values --set orders.readOnly=true --wait
   ```

3. Dump the standby database and restore it on AWS. This is manual in phase 1. Compare the number of orders on both sides.
4. Test AWS on its own address: `python scripts/smoke_test.py http://AWS-ADDRESS`
5. Release the hold:

   ```powershell
   .\scripts\dns-update.ps1 -AwsTraffic release
   ```

6. Wait about 3 minutes and check that `cloud` is `aws` and `read_only` is `False`.
7. Start the backup job again.

## Failover test

AWS to the first healthy standby. The script repairs AWS at the end:

```powershell
.\scripts\failover-test.ps1 -Domain cloudcarts.shop
```

AWS and Azure both down, so Google Cloud must answer:

```powershell
kubectl --context cloudcart-aws -n cloudcart scale deploy catalog-service --replicas=0
kubectl --context cloudcart-azure -n cloudcart scale deploy catalog-service --replicas=0
```

Wait 3 minutes and check which cloud answers. Then always repair both:

```powershell
kubectl --context cloudcart-aws -n cloudcart scale deploy catalog-service --replicas=2
kubectl --context cloudcart-azure -n cloudcart scale deploy catalog-service --replicas=1
```

## Measured times

| Test | Date | Time | Result |
|---|---|---|---|
| AWS to Azure | 23 Dec 2026 | about 2 to 3 minutes (estimated) | passed |
| AWS and Azure down, Google Cloud answers | 29 Dec 2026 | about 3 minutes for the site, about 5 minutes for the products | passed |
| Back to AWS after the repair | 23 Dec 2026 | about 2 to 3 minutes until AWS was healthy | passed |
| Back to AWS after the repair | 29 Dec 2026 | about 3 to 4 minutes until AWS was healthy | passed |
| Full takeover with restore | | | not tested yet |

### 23 December: AWS to Azure

How the test was done: we stopped the catalogue service on AWS by hand with `kubectl`,
not with `failover-test.ps1`. Azure ran in `southindia` as a read-only standby.

| Time | What happened |
|---|---|
| 11:59:51 | Catalogue service stopped on AWS |
| between 12:01 and 12:02 | Route 53 marked AWS as unhealthy; customers then moved to Azure |
| 12:06:40 | Catalogue service started again on AWS |
| about 12:09 | AWS healthy again; customers went back to AWS |

We did not note the exact moment when customers reached Azure, so that time is an estimate.

### 29 December: AWS to Google Cloud

How the test was done: the Azure cluster was already deleted, so its health check was failing. We then
stopped the catalogue service on AWS by hand with `kubectl`. Google Cloud ran in `us-central1` as a
read-only standby. Mahi watched the site as a customer.

| Time | What happened |
|---|---|
| 19:34:00 | Catalogue service stopped on AWS |
| between 19:35 and 19:36 | Route 53 marked AWS as unhealthy |
| 19:37 | Site reached on Google Cloud, but the products did not load yet |
| 19:39 | Products load on Google Cloud |
| 19:40:59 | Catalogue service started again on AWS |
| between 19:44 and 19:45 | AWS healthy again |
| 19:52 | Products confirmed on AWS in Chrome |

The 19:37, 19:39 and 19:52 times are when we saw the change, to the nearest minute. It may have happened
a little earlier. Customers saw errors until the products loaded, so there was downtime. More details are
in the [Google Cloud runbook](gcp.md).

Not tested yet: the hold and release of AWS, and `failover-test.ps1`.

## A problem we met: the database did not start

On 29 December, AWS took back one Spot node while `aws-up.ps1` was installing the app. The new node
started in another zone. An AWS disk cannot move between zones, so the database pod stayed `Pending`
and the script waited.

The database was new and empty, so we deleted its disk and its pod. Kubernetes made a new disk in the
right zone and the script finished:

```powershell
kubectl --context cloudcart-aws -n cloudcart delete pvc data-postgres-0
kubectl --context cloudcart-aws -n cloudcart delete pod postgres-0
```

**This deletes all data in the database.** Do it only on a new cluster. To avoid the problem, for example
before a demo, use nodes that AWS does not take back:

```powershell
.\scripts\aws-up.ps1 -CapacityType ON_DEMAND
```

## Known limits

- DNS is a single provider. If Route 53 changes are unavailable, the hold cannot be set.
- HTTPS is off until you turn it on in each cluster: see [https.md](https.md). HTTP always stays open.
- Some resolvers keep an old answer longer than 60 seconds.
- A standby can lose up to 15 minutes of orders, the time between two backups.
- Orders placed on a standby are not copied back to AWS automatically.