# -----------------------------------------------------------------------------
# File:    scripts/gcp-down.ps1
# Author:  Mohini Kashyap (mahidev0)
# Created: 2026-12-26
# -----------------------------------------------------------------------------
# Safely removes CloudCart and GKE infrastructure.
# Preserves the billing budget and separately managed backups.

param(
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
    [string]$Zone = "us-central1-a",
    [switch]$Yes
)

$ErrorActionPreference = "Stop"

Push-Location (Join-Path $PSScriptRoot "..")

try {
    $tf = "infra/live/gcp"

    # 1. Check required configuration.
    if (-not $Bucket) {
        throw "Set CLOUDCART_STATE_BUCKET first."
    }

    if (-not (Test-Path "$tf/terraform.tfvars")) {
        throw "terraform.tfvars not found."
    }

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
        throw "Zone does not match terraform.tfvars."
    }

    # 2. Initialize remote Terraform state.
    terraform "-chdir=$tf" init -input=false `
        "-backend-config=bucket=$Bucket" `
        "-backend-config=profile=cloudcart-state"

    if ($LASTEXITCODE -ne 0) {
        throw "Terraform initialization failed."
    }

    # 3. Confirm destructive operation.
    if (-not $Yes) {
        Write-Host "Project: $project"
        Write-Host "Zone: $Zone"
        Write-Warning "Application and local database data will be deleted."

        $confirmation = Read-Host "Type DESTROY to continue"

        if ($confirmation -cne "DESTROY") {
            Write-Host "Cleanup cancelled."
            exit 1
        }
    }

    # 4. Check whether the GKE cluster exists.
    $clusters = gcloud.cmd container clusters list `
        --project $project --format=json

    if ($LASTEXITCODE -ne 0) {
        throw "Unable to list GKE clusters."
    }

    $cluster = ($clusters | ConvertFrom-Json) |
        Where-Object {
            $_.name -eq "cloudcart-gcp" -and
            $_.location -eq $Zone
        }

    if ($cluster) {

        # 5. Authenticate to the specific GKE cluster.
        gcloud.cmd container clusters get-credentials cloudcart-gcp `
            --zone $Zone --project $project

        if ($LASTEXITCODE -ne 0) {
            throw "GKE authentication failed. Cleanup stopped."
        }

        $context = "gke_${project}_${Zone}_cloudcart-gcp"

        $namespace = kubectl --context $context `
            get namespace cloudcart --ignore-not-found -o name

        if ($LASTEXITCODE -ne 0) {
            throw "Unable to inspect CloudCart namespace."
        }

        if ($namespace) {

            # 6. Delete the public LoadBalancer service.
            Write-Host "Removing CloudCart LoadBalancer..."

            kubectl --context $context delete service traefik `
                -n cloudcart --ignore-not-found `
                --wait=true --timeout=5m

            if ($LASTEXITCODE -ne 0) {
                throw "LoadBalancer cleanup failed."
            }

            # 7. Uninstall the Helm application.
            $releases = helm list -n cloudcart `
                --kube-context $context `
                --filter "^cloudcart$" -o json

            if ($LASTEXITCODE -ne 0) {
                throw "Unable to inspect Helm releases."
            }

            if (($releases | ConvertFrom-Json).name -contains "cloudcart") {

                helm uninstall cloudcart -n cloudcart `
                    --kube-context $context --wait --timeout 5m

                if ($LASTEXITCODE -ne 0) {
                    throw "Helm uninstall failed."
                }
            }

            # 8. Delete application persistent volume claims.
            Write-Host "Removing application persistent volumes..."

            kubectl --context $context delete pvc --all `
                -n cloudcart --wait=true --timeout=5m

            if ($LASTEXITCODE -ne 0) {
                throw "Persistent volume cleanup failed."
            }
        }
    }
    else {
        Write-Host "GKE cluster is already absent."
    }

    # 9. Destroy only the GKE Terraform module.
    # The monthly budget is outside this module.
    Write-Host "Destroying GKE infrastructure..."

    terraform "-chdir=$tf" destroy `
        "-target=module.gke" `
        -input=false -auto-approve

    if ($LASTEXITCODE -ne 0) {
        throw "Terraform destroy failed."
    }

    # 10. Inspect remaining resources.
    Write-Host "Checking remaining GKE clusters..."

    gcloud.cmd container clusters list --project $project

    if ($LASTEXITCODE -ne 0) {
        throw "Cluster verification failed."
    }

    Write-Host "Checking remaining Compute Engine disks..."

    gcloud.cmd compute disks list --project $project

    if ($LASTEXITCODE -ne 0) {
        throw "Disk verification failed."
    }

    Write-Host "Checking remaining forwarding rules..."

    gcloud.cmd compute forwarding-rules list --project $project

    if ($LASTEXITCODE -ne 0) {
        throw "Forwarding rule verification failed."
    }

    Write-Host "Checking remaining reserved IP addresses..."

    gcloud.cmd compute addresses list --project $project

    if ($LASTEXITCODE -ne 0) {
        throw "IP address verification failed."
    }

    Write-Host "Review the resource listings for leftovers."
    Write-Host "GKE destroy completed. Budget preserved."

    exit 0
}
catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
}
finally {
    Pop-Location
}
