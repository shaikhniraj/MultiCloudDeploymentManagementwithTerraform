# -----------------------------------------------------------------------------
# File:    scripts/aws-up.ps1
# Author:  Niraj Shaikh
# Created: 2026-12-21
# -----------------------------------------------------------------------------
# Creates the EKS cluster and installs CloudCart.
# Usage:   .\scripts\aws-up.ps1                          (Spot nodes, the cheap default)
#          .\scripts\aws-up.ps1 -CapacityType ON_DEMAND  (if Spot capacity is refused)
# Exit code 0 = success. The LAST line printed is the public address (or "none").

param(
    [string]$SecretsFile = "secrets.aws.local.yaml", #git-ignored file with the database passwords
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET, #state bucket name, set in YOUR window only
    [string]$Region = "us-east-1",
    [string]$Context = "cloudcart-aws",                # short name: the default one contains the account ID
    [ValidateSet("SPOT", "ON_DEMAND")]
    [string]$CapacityType = "SPOT"                     # SPOT is cheaper; ON_DEMAND is always available

)

$ErrorActionPreference = "Stop"   # stop at the first error

# If the bucket name was not given, read it from the bootstrap stack (works on the laptop that ran bootstrap).
if (-not $Bucket) {
    $Bucket = terraform "-chdir=infra/live/bootstrap" output -raw state_bucket 2>$null
}
if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }
if (-not (Test-Path $SecretsFile)) { throw "$SecretsFile not found. Create it first." }

$tf = "infra/live/aws"
terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket"
if ($LASTEXITCODE -ne 0) { exit 1 }
terraform "-chdir=$tf" apply -input=false -auto-approve "-var=capacity_type=$CapacityType"
if ($LASTEXITCODE -ne 0) { exit 1 }

aws eks update-kubeconfig --region $Region --name cloudcart-aws --alias $Context
if ($LASTEXITCODE -ne 0) { exit 1 }
kubectl --context $Context apply -f k8s/platform/storage/gp3.yaml
if ($LASTEXITCODE -ne 0) { exit 1 }

helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace --kube-context $Context `
    -f charts/cloudcart/values-aws.yaml -f $SecretsFile --wait --timeout 10m
if ($LASTEXITCODE -ne 0) { exit 1 }

# Wait up to 5 minutes for the public address. On AWS it is a host name, not an IP.
$address = "none"
for ($i = 0; $i -lt 30; $i++) {
    $found = kubectl --context $Context get svc -A -o jsonpath="{.items[?(@.spec.type=='LoadBalancer')].status.loadBalancer.ingress[0].hostname}"
    if ($found) { $address = ($found -split " ")[0]; break }
    Start-Sleep -Seconds 10
}
# Put the new address in the DNS. If that fails the cluster still runs, so warn and end with exit code 1.
$dnsOk = $false
if ($address -ne "none") {
    & "$PSScriptRoot\dns-update.ps1" -Cloud aws -Address $address -Bucket $Bucket
    $dnsOk = ($LASTEXITCODE -eq 0)
}
if (-not $dnsOk) { Write-Warning "The DNS was NOT updated. The cluster is running: run dns-update.ps1 by hand." }

Write-Output $address
if (-not $dnsOk) { exit 1 }
