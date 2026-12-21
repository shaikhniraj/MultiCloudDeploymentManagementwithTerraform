# -----------------------------------------------------------------------------
# File:    scripts/aws-down.ps1
# Author:  Niraj Shaikh
# Created: 2026-12-21
# -----------------------------------------------------------------------------
# Safe destroy: Kubernetes things first, then Terraform, then check for leftovers.
# The VPC stays (it is free). Usage: .\scripts\aws-down.ps1

param(
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
    [string]$Region = "us-east-1",
    [string]$Context = "cloudcart-aws"
)

$ErrorActionPreference = "Continue"   # keep going so that we always reach the checks

# If the bucket name was not given, read it from the bootstrap stack.
if (-not $Bucket) {
    $Bucket = terraform "-chdir=infra/live/bootstrap" output -raw state_bucket 2>$null
}
if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }

# 1. Remove everything that makes AWS resources (load balancers, disks).
aws eks update-kubeconfig --region $Region --name cloudcart-aws --alias $Context
if ($LASTEXITCODE -eq 0) {
    helm uninstall cloudcart -n cloudcart --kube-context $Context --wait
    kubectl --context $Context delete pvc --all -n cloudcart --wait=true --timeout=120s
    kubectl --context $Context get svc -A -o json | ConvertFrom-Json | ForEach-Object { $_.items } |
        Where-Object { $_.spec.type -eq "LoadBalancer" } |
        ForEach-Object { kubectl --context $Context delete svc $_.metadata.name -n $_.metadata.namespace }
    Start-Sleep -Seconds 60   # give AWS time to remove the load balancer and the disk
} else {
    Write-Warning "No cluster login: is the cluster already gone? Skipping the Kubernetes clean-up."
}

# 2. Destroy the cluster. -target keeps the VPC. The quotes are needed (PowerShell splits at the dot).
$tf = "infra/live/aws"
terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket"
terraform "-chdir=$tf" destroy "-target=module.eks" -input=false -auto-approve
if ($LASTEXITCODE -ne 0) { Write-Warning "terraform destroy failed. Do NOT walk away: read the error."; exit 1 }

# 3. Check for leftovers. Every list must be empty.
Write-Output "Load balancers (classic):"
aws elb describe-load-balancers --region $Region --query "LoadBalancerDescriptions[].LoadBalancerName" --output text
Write-Output "Load balancers (application/network):"
aws elbv2 describe-load-balancers --region $Region --query "LoadBalancers[].LoadBalancerName" --output text
Write-Output "Disks:"
aws ec2 describe-volumes --region $Region --query "Volumes[].VolumeId" --output text
Write-Output "Elastic IPs:"
aws ec2 describe-addresses --region $Region --query "Addresses[].AllocationId" --output text
Write-Output "Running servers:"
aws ec2 describe-instances --region $Region --filters "Name=instance-state-name,Values=running" --query "Reservations[].Instances[].InstanceId" --output text



