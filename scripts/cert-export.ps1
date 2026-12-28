# -----------------------------------------------------------------------------
# File:    scripts/cert-export.ps1
# Author:  Niraj Shaikh
# Created: 2026-12-28
# -----------------------------------------------------------------------------
# Creates the free certificate for app.cloudcarts.shop (first run only) and saves
# it in the git-ignored folder "certs". Needs access to the project's AWS account.
# Usage:   .\scripts\cert-export.ps1
# Exit code 0 = success.

param(
    [string]$Bucket = $env:CLOUDCART_STATE_BUCKET
)

$ErrorActionPreference = "Stop"
$certs = Join-Path (Split-Path $PSScriptRoot) "certs"

# openssl removes the password from the exported key. Git for Windows includes it.
$openssl = "openssl"
if (-not (Get-Command openssl -ErrorAction SilentlyContinue)) {
    $openssl = "$env:ProgramFiles\Git\usr\bin\openssl.exe"
    if (-not (Test-Path $openssl)) { throw "openssl was not found. Install Git for Windows." }
}

# If the bucket name was not given, read it from the bootstrap stack.
if (-not $Bucket) { $Bucket = terraform "-chdir=infra/live/bootstrap" output -raw state_bucket }
if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }

# 1. Create the certificate. If it exists already, this changes nothing.
$tf = "infra/live/certificate"
terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket"
if ($LASTEXITCODE -ne 0) { exit 1 }
terraform "-chdir=$tf" apply -input=false -auto-approve
if ($LASTEXITCODE -ne 0) { exit 1 }
$arn = terraform "-chdir=$tf" output -raw certificate_arn
if ($LASTEXITCODE -ne 0 -or -not $arn) { exit 1 }

# 2. Export it. AWS encrypts the key with a password, which is used only here.
$temp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory $temp | Out-Null
try {
    [IO.File]::WriteAllText("$temp\pass", [guid]::NewGuid().ToString("N"))
    $json = aws acm export-certificate --region us-east-1 --certificate-arn $arn --passphrase "fileb://$temp\pass" --output json
    if ($LASTEXITCODE -ne 0) { throw "AWS did not export the certificate." }
    $export = $json | Out-String | ConvertFrom-Json
    [IO.File]::WriteAllText("$temp\key", $export.PrivateKey)

    # 3. Save the certificate with its chain, and the key without a password.
    New-Item -ItemType Directory -Force $certs | Out-Null
    & $openssl pkey -in "$temp\key" -passin "file:$temp\pass" -out "$certs\tls.key"
    if ($LASTEXITCODE -ne 0) { throw "openssl could not read the key." }
    [IO.File]::WriteAllText("$certs\tls.crt", $export.Certificate.Trim() + "`n" + $export.CertificateChain.Trim() + "`n")
}
finally {
    Remove-Item -Recurse -Force $temp
}

Write-Output "Saved certs\tls.crt and certs\tls.key. The key is secret: share it only in private, never on GitHub."
exit 0
