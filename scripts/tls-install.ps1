# -----------------------------------------------------------------------------
# File:    scripts/tls-install.ps1
# Author:  Niraj Shaikh
# Created: 2026-12-28
# -----------------------------------------------------------------------------
# Turns on HTTPS in ONE running cluster, with the files made by cert-export.ps1.
# Run it again after every aws-up.ps1, azure-up.ps1 or gcp-up.ps1: they turn HTTPS off.
# Usage:   .\scripts\tls-install.ps1 -Context cloudcart-aws
# Exit code 0 = success.

param(
    [Parameter(Mandatory = $true)]
    [string]$Context, # the kubectl context of the cluster
    [string]$CertFile = "certs/tls.crt",
    [string]$KeyFile = "certs/tls.key"
)

$ErrorActionPreference = "Stop"

foreach ($file in $CertFile, $KeyFile) {
    if (-not (Test-Path $file)) { throw "$file is missing. Run cert-export.ps1, or ask Niraj for the file." }
}

# 1. Store the certificate in the cluster, or replace the old one.
$old = kubectl --context $Context -n cloudcart get secret cloudcart-tls --ignore-not-found -o name
if ($LASTEXITCODE -ne 0) { exit 1 }
$secret = kubectl create secret tls cloudcart-tls "--cert=$CertFile" "--key=$KeyFile" --dry-run=client -o yaml
if ($LASTEXITCODE -ne 0) { exit 1 }
$secret | kubectl --context $Context -n cloudcart apply -f -
if ($LASTEXITCODE -ne 0) { exit 1 }

# 2. Open port 443. All the other settings of the cluster stay as they are.
helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context $Context `
    --reset-then-reuse-values --set traefik.tls.enabled=true --wait --timeout 5m
if ($LASTEXITCODE -ne 0) { exit 1 }

# 3. Traefik reads the certificate only when it starts, so restart it after a replacement.
if ($old) {
    kubectl --context $Context -n cloudcart rollout restart deployment/traefik
    if ($LASTEXITCODE -ne 0) { exit 1 }
    kubectl --context $Context -n cloudcart rollout status deployment/traefik --timeout=120s
    if ($LASTEXITCODE -ne 0) { exit 1 }
}

Write-Output "HTTPS is on in $Context. The load balancer can need a few minutes to open port 443."
exit 0
