
# -----------------------------------------------------------------------------
# File:    scripts/azure-up.ps1
# Purpose: Create/update Azure AKS and install CloudCart.
# Usage:   .\scripts\azure-up.ps1
# Last line printed: public IP address, or "none".
# -----------------------------------------------------------------------------

param(
    [string]$SecretsFile = "secrets.azure.local.yaml",
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
    [string]$Context = "cloudcart-azure"
)

$ErrorActionPreference = "Stop"

# Check required settings and files.
if (-not $Bucket) {
    throw "Set CLOUDCART_STATE_BUCKET first."
}

if (-not (Test-Path $SecretsFile)) {
    throw "$SecretsFile not found. Create it first."
}

# Confirm Azure login and set the subscription for Terraform.
$subscriptionId = az account show --query id -o tsv
if ($LASTEXITCODE -ne 0 -or -not $subscriptionId) {
    throw "Azure login not found. Run az login and select the correct subscription."
}
$env:ARM_SUBSCRIPTION_ID = $subscriptionId

# 1. Initialise Terraform using the shared S3 backend.
$tf = "infra/live/azure"

terraform "-chdir=$tf" init -input=false `
    "-backend-config=bucket=$Bucket" `
    "-backend-config=profile=cloudcart-state"

if ($LASTEXITCODE -ne 0) { exit 1 }

# 2. Create or update Azure infrastructure.
terraform "-chdir=$tf" apply -input=false -auto-approve
if ($LASTEXITCODE -ne 0) { exit 1 }

# 3. Connect kubectl to the Azure AKS cluster.
az aks get-credentials `
    --resource-group cloudcart-azure-rg `
    --name cloudcart-azure `
    --context $Context `
    --overwrite-existing

if ($LASTEXITCODE -ne 0) { exit 1 }

# Show the real region in the app, whichever one was used.
$region = az aks show --resource-group cloudcart-azure-rg --name cloudcart-azure --query location -o tsv
if ($LASTEXITCODE -ne 0) { exit 1 }

# 4. Install or upgrade CloudCart.
helm upgrade --install cloudcart charts/cloudcart `
    --namespace cloudcart `
    --create-namespace `
    --kube-context $Context `
    -f charts/cloudcart/values-azure.yaml `
    -f $SecretsFile `
    --set "cloud.region=$region" `
    --wait `
    --timeout 10m

if ($LASTEXITCODE -ne 0) { exit 1 }

# 5. Wait up to 5 minutes for the public LoadBalancer IP.
$address = "none"

for ($i = 0; $i -lt 30; $i++) {
    $found = kubectl --context $Context get svc -A `
        -o jsonpath="{.items[?(@.spec.type=='LoadBalancer')].status.loadBalancer.ingress[0].ip}"

    if ($LASTEXITCODE -ne 0) { exit 1 }

    if ($found) {
        $address = ($found -split " ")[0]
        break
    }

    Start-Sleep -Seconds 10
}

# This must remain the final output line.
Write-Output $address
