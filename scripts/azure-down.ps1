
# -----------------------------------------------------------------------------
# File:    scripts/azure-down.ps1
# Purpose: Safely remove CloudCart and Azure AKS infrastructure.
# Usage:   .\scripts\azure-down.ps1
# -----------------------------------------------------------------------------

param(
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
    [string]$Context = "cloudcart-azure"
)

# Continue through cleanup checks even if a Kubernetes cleanup command fails.
$ErrorActionPreference = "Continue"

if (-not $Bucket) {
    throw "Set CLOUDCART_STATE_BUCKET first."
}

# Confirm the active Azure subscription.
$env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)

if ($LASTEXITCODE -ne 0 -or -not $env:ARM_SUBSCRIPTION_ID) {
    throw "Azure login not found. Run az login and select the correct subscription."
}

# 1. Remove Kubernetes resources first.
# Connect specifically to the CloudCart Azure AKS cluster.
az aks get-credentials `
    --resource-group cloudcart-azure-rg `
    --name cloudcart-azure `
        --context $Context `
    --overwrite-existing

if ($LASTEXITCODE -eq 0) {

    # Remove the CloudCart Helm release.
    helm uninstall cloudcart -n cloudcart --kube-context $Context --wait

    # Remove persistent volume claims in the CloudCart namespace.
    kubectl --context $Context delete pvc --all -n cloudcart `
        --wait=true --timeout=120s

    # Delete any remaining LoadBalancer services in all namespaces.
    kubectl --context $Context get svc -A -o json |
        ConvertFrom-Json |
        ForEach-Object { $_.items } |
        Where-Object { $_.spec.type -eq "LoadBalancer" } |
        ForEach-Object {
            kubectl --context $Context delete svc $_.metadata.name `
                -n $_.metadata.namespace
        }

    # Allow Azure time to release load balancer resources and public IPs.
    Start-Sleep -Seconds 60

} else {
    Write-Warning "No cluster login: is the cluster already gone? Skipping Kubernetes cleanup."
}

# 2. Destroy only the AKS Terraform module.
# The budget is outside this module and will be preserved.
$tf = "infra/live/azure"

terraform "-chdir=$tf" init -input=false `
    "-backend-config=bucket=$Bucket" `
    "-backend-config=profile=cloudcart-state"

if ($LASTEXITCODE -ne 0) {
    Write-Warning "Terraform init failed. Infrastructure was not destroyed."
    exit 1
}

terraform "-chdir=$tf" destroy "-target=module.aks" `
    -input=false -auto-approve

if ($LASTEXITCODE -ne 0) {
    Write-Warning "Terraform destroy failed. Read the error and investigate before continuing."
    exit 1
}

# 3. Check for remaining Azure resources.
Write-Output "Resource groups with the cloudcart tag (expect only cloudcart-azure-data):"
az group list --tag project=cloudcart -o table

Write-Output "Node resource groups still present (expect none):"
az group list --query "[?starts_with(name, 'MC_')].name" -o tsv

Write-Output "Now check the Azure portal: no leftover load balancers, public IPs or disks."
