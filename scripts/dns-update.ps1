# -----------------------------------------------------------------------------
# File:    scripts/dns-update.ps1
# Author:  Niraj Shaikh
# Created: 2026-12-22
# -----------------------------------------------------------------------------
# Puts the address of ONE cloud in the DNS and keeps the other clouds as they are.
# aws-up.ps1 calls it, so you normally do not run it yourself.
# Usage:   .\scripts\dns-update.ps1 -Cloud aws -Address HOST_NAME
#          .\scripts\dns-update.ps1 -AwsTraffic hold      (takeover: keep users away from AWS)
#          .\scripts\dns-update.ps1 -AwsTraffic release   (let users go back to AWS)
# Exit code 0 = success.

param(
    [ValidateSet("aws", "azure", "gcp")]
    [string]$Cloud,
    [string]$Address,
    [ValidateSet("keep", "hold", "release")]
    [string]$AwsTraffic = "keep",
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET
)

$ErrorActionPreference = "Stop"

# 1. Check the input, so that a wrong address never reaches the DNS.
if (-not $Cloud -and $AwsTraffic -eq "keep") { throw "Nothing to do: give -Cloud and -Address, or -AwsTraffic." }
if ($Cloud -eq "aws" -and $Address -notmatch '^[a-z0-9.-]+\.us-east-1\.elb\.amazonaws\.com$') {
    throw "'$Address' is not a load balancer host name of us-east-1."
}
if ($Cloud -in "azure", "gcp" -and $Address -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
    throw "'$Address' is not an IP address."
}

# If the bucket name was not given, read it from the bootstrap stack.
if (-not $Bucket) { $Bucket = terraform "-chdir=infra/live/bootstrap" output -raw state_bucket }
if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }

$tf = "infra/live/dns"
terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket"
if ($LASTEXITCODE -ne 0) { exit 1 }

# 2. Read what is in the DNS now. If this fails, stop: guessing could delete the other clouds.
$json = terraform "-chdir=$tf" output -json
if ($LASTEXITCODE -ne 0) { exit 1 }
$now = ($json | Out-String | ConvertFrom-Json).settings.value

$aws = "$($now.aws_lb_hostname)"
$azure = "$($now.azure_ip)"
$gcp = "$($now.gcp_ip)"
$hold = [bool]$now.hold_aws

# 3. Change only what was asked.
if ($Cloud -eq "aws") { $aws = $Address }
if ($Cloud -eq "azure") { $azure = $Address }
if ($Cloud -eq "gcp") { $gcp = $Address }
if ($AwsTraffic -eq "hold") { $hold = $true }
if ($AwsTraffic -eq "release") { $hold = $false }

terraform "-chdir=$tf" apply -input=false -auto-approve "-var=aws_lb_hostname=$aws" "-var=azure_ip=$azure" `
    "-var=gcp_ip=$gcp" "-var=hold_aws=$("$hold".ToLower())"
if ($LASTEXITCODE -ne 0) { exit 1 }

if ($hold) { Write-Warning "AWS is on hold: users stay on the standby until you run -AwsTraffic release." }
Write-Output "DNS updated: aws=$aws azure=$azure gcp=$gcp hold=$hold"
exit 0
