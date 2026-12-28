# -----------------------------------------------------------------------------
# File:    scripts/gcp-up.ps1
# Author:  Mohini Kashyap (mahidev0)
# Created: 2026-12-26
# -----------------------------------------------------------------------------
# Creates the GKE cluster and deploys CloudCart.
# Exit code 0 = success. Last output line = public IP.

param(
    [string]$SecretsFile = "secrets.gcp.local.yaml",
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
    [string]$Zone = "us-central1-a",
    [string]$Context = "cloudcart-gcp"
)

$ErrorActionPreference = "Stop"

Push-Location (Join-Path $PSScriptRoot "..")

try {
    $tf = "infra/live/gcp"

    # 1. Check prerequisites.
    if (-not $Bucket) {
        throw "Set CLOUDCART_STATE_BUCKET first."
    }

    if (-not (Test-Path $SecretsFile)) {
        throw "Database secrets file not found."
    }

    if (-not (Test-Path "$tf/terraform.tfvars")) {
        throw "terraform.tfvars not found."
    }

    # 2. Verify the selected Google Cloud project.
    $project = gcloud.cmd config get-value project

    if ($LASTEXITCODE -ne 0 -or -not $project) {
        throw "Unable to identify GCP project."
    }

    $project = $project.Trim()

    $config = Get-Content "$tf/terraform.tfvars" -Raw

    if ($config -notmatch '(?m)^\s*project_id\s*=\s*"([^"]+)"') {
        throw "Project ID not found in terraform.tfvars."
    }

    if ($Matches[1] -ne $project) {
        throw "Active GCP project does not match terraform.tfvars."
    }

    if ($config -notmatch '(?m)^\s*zone\s*=\s*"([^"]+)"') {
        throw "Zone not found in terraform.tfvars."
    }

    if ($Matches[1] -ne $Zone) {
        throw "Requested zone does not match terraform.tfvars."
    }

    # Read the deployment region from Terraform configuration.
    if ($config -notmatch '(?m)^\s*region\s*=\s*"([^"]+)"') {
        throw "Region not found in terraform.tfvars."
    }

    $region = $Matches[1]

    if ($Zone -notmatch ("^" + [regex]::Escape($region) + "-[a-z]$")) {
        throw "Zone does not belong to the configured region."
    }

    # 3. Initialize Terraform with shared S3 state.
    terraform "-chdir=$tf" init -input=false `
        "-backend-config=bucket=$Bucket" `
        "-backend-config=profile=cloudcart-state"

    if ($LASTEXITCODE -ne 0) {
        throw "Terraform initialization failed."
    }

    # 4. Create infrastructure.
    terraform "-chdir=$tf" apply -input=false -auto-approve

    if ($LASTEXITCODE -ne 0) {
        throw "Terraform apply failed."
    }

    # 5. Configure Kubernetes access.
    gcloud.cmd container clusters get-credentials cloudcart-gcp `
        --zone $Zone --project $project

    if ($LASTEXITCODE -ne 0) {
        throw "GKE authentication failed."
    }

    $fullContext = "gke_${project}_${Zone}_cloudcart-gcp"

    $kubeConfig = kubectl config view -o json

    if ($LASTEXITCODE -ne 0) {
        throw "Unable to read Kubernetes configuration."
    }

    $existing = ($kubeConfig | ConvertFrom-Json).contexts |
        Where-Object { $_.name -eq $Context }

    if ($existing -and $existing.context.cluster -ne $fullContext) {
        throw "Context points to a different cluster."
    }

    kubectl config set-context $Context `
        --cluster $fullContext `
        --user $fullContext

    if ($LASTEXITCODE -ne 0) {
        throw "Kubernetes context configuration failed."
    }

    # 6. Deploy CloudCart in standby mode.
    helm upgrade --install cloudcart charts/cloudcart `
        -n cloudcart --create-namespace `
        --kube-context $Context `
        -f charts/cloudcart/values-gcp.yaml `
        -f $SecretsFile `
        --set orders.readOnly=true `
        --set "cloud.region=$region" `
        --wait --timeout 10m

    if ($LASTEXITCODE -ne 0) {
        throw "Helm deployment failed."
    }

    # 7. Wait for the public LoadBalancer IP.
    $ip = "none"

    for ($i = 0; $i -lt 30; $i++) {
        $found = kubectl --context $Context `
            get svc traefik -n cloudcart `
            -o "jsonpath={.status.loadBalancer.ingress[0].ip}"

        if ($LASTEXITCODE -ne 0) {
            throw "Unable to retrieve LoadBalancer IP."
        }

        if ($found) {
            $ip = $found.Trim()
            break
        }

        Start-Sleep -Seconds 10
    }

    if ($ip -eq "none") {
        Write-Warning "Public IP is not ready. Cluster is running."
        Write-Output "none"
        exit 1
    }

    Write-Output $ip
    exit 0
}
catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
}
finally {
    Pop-Location
}