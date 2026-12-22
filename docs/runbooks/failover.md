# Runbook: DNS failover

Owner: Niraj Shaikh. Last tested: not tested yet.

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

The address of the cluster changes. Put the new one in `infra/live/dns/terraform.tfvars`, then:

```powershell
terraform "-chdir=infra/live/dns" apply
```

Do not run this during a takeover: it releases the hold described below.

## AWS is down: what to do

### Short outage: do nothing

DNS moves to the standby by itself. Customers can browse. Orders come back when AWS does.

### Long outage: takeover

Decide this as a team: going back to AWS afterwards is manual work. The example uses Azure. For Google Cloud, use the context `cloudcart-gcp` and `-Cloud gcp`.

1. Hold AWS out of DNS. Otherwise customers go back to AWS as soon as it recovers, and the new orders are missing there. Nothing listens on port 81, so the check keeps failing:

   ```powershell
   $id = aws route53 list-health-checks --query "HealthChecks[?HealthCheckConfig.FullyQualifiedDomainName].Id | [0]" --output text
   aws route53 update-health-check --health-check-id $id --port 81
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

1. Start AWS if needed (`.\scripts\aws-up.ps1`). Do not start the backup job yet.
2. Block orders on the standby, so that no order is lost during the copy:

   ```powershell
   helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-azure --reuse-values --set orders.readOnly=true --wait
   ```

3. Dump the standby database and restore it on AWS. This is manual in phase 1. Compare the number of orders on both sides.
4. Test AWS on its own address: `python scripts/smoke_test.py http://AWS-ADDRESS`
5. Put the AWS address in `terraform.tfvars` and apply. This also releases the hold (port 81 goes back to 80):

   ```powershell
   terraform "-chdir=infra/live/dns" apply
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
| AWS to Azure | | | not tested yet |
| AWS and Azure down, Google Cloud answers | | | not tested yet |
| Back to AWS after the repair | | | not tested yet |
| Full takeover with restore | | | not tested yet |

Expected for the first test: 2 to 3 minutes.

## Known limits

- DNS is a single provider. If Route 53 changes are unavailable, the hold cannot be set.
- There is no HTTPS yet.
- Some resolvers keep an old answer longer than 60 seconds.
- A standby can lose up to 15 minutes of orders, the time between two backups.
- Orders placed on a standby are not copied back to AWS automatically.