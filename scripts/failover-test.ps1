# -----------------------------------------------------------------------------
# File:    scripts/failover-test.ps1
# Author:  Niraj Shaikh
# Created: 2026-12-22
# -----------------------------------------------------------------------------
# Measures the DNS failover time. Usage: .\scripts\failover-test.ps1 -Domain example.com
param(
    [Parameter(Mandatory)][string]$Domain,
    [string]$Contect = "cloudcart-aws",
    [int]$TimeoutSeconds = 600
)

$ErrorActionPreference = "Stop"
$url = "http://app.$Domain/api/info"

[Net.ServicePointManager]::DnsRefreshTimeout = 0 #Windows powershell ask DNS again every request

#Which cloud answers now ? Clear the DNS cache first, so that we see the real answers/

Function Get-Cloud {
    Clear-DnsClientCache
    try {
        (Invoke-RestMethod -Uri $url -TimeoutSec 5 -DisableKeepAlive).Cloud
    } 
    Catch { "no answer"}
}

$Before = Get-Cloud 
Write-Output "Before: $Before"
If ($Before -ne "aws") 
{throw "The test must start on AWS. Is AWS up and healthy, and does the DNS point it?" 
}


$timer = [Diagnostics.Stopwatch]::StartNew()
kubectl --context $Context -n cloudcart scale deploy catalog-service --replicas=0
if ($LASTEXITCODE -ne 0) {exit 1}
$now = $Before
Try {
    while ($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds)
    {
        $now = Get-Cloud
        Write-Output ("{0,4} s {1}" -f [int]$timer.Elapsed.TotalSeconds, $now)
        if ($now -ne "aws" -and $now -ne "no answer") { break }
           Start-Sleep -Seconds 5
    }
  }
 finally {
       kubectl --context $Context -n cloudcart scale deploy catalog-service --replicas=2   # always repair AWS
   }
   if ($now -ne "aws" -and $now -ne "no answer") {
       Write-Output "FAILOVER OK: $now answered after $([int]$timer.Elapsed.TotalSeconds) s"
   } else {
       Write-Output "FAILOVER FAILED: still '$now' after $TimeoutSeconds s"
       exit 1
   }
