<#
.SYNOPSIS
  Deploy eShopOnWeb to Azure App Service (2 x Web + 1 x PublicApi).

.DESCRIPTION
  This script:
  1. Deploys Bicep infrastructure (Resource Group, App Service Plans, App Services,
     Staging slot, Traffic Manager, Autoscale).
  2. Builds and publishes the Web and PublicApi projects.
  3. Deploys the ZIP packages to the respective App Services.
  4. Swaps the staging slot to production for Web 1.

.PARAMETER ResourceGroup
  Name of the Azure resource group (created if it doesn't exist).

.PARAMETER Location
  Primary Azure region  (default: eastus).

.PARAMETER Location2
  Secondary Azure region for Web 2  (default: westeurope).

.PARAMETER EnvironmentName
  Short name used to generate unique resource names (default: eshoponweb).

.EXAMPLE
  .\deploy.ps1 -ResourceGroup rg-Az204-eShoponweb -Location centralindia -Location2 southindia
#>
[CmdletBinding()]
param(
    [string]$ResourceGroup  = "rg-Az204-eShoponweb",
    [string]$Location       = "centralindia",
    [string]$Location2      = "southindia",
    [string]$EnvironmentName = "eshoponweb"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptDir  = $PSScriptRoot
$publishDir = Join-Path $scriptDir ".publish"

# Ensure k6 is on PATH (winget installs to C:\k6\k6-v*-windows-amd64)
if (-not (Get-Command k6 -ErrorAction SilentlyContinue)) {
    $k6Dir = Get-ChildItem "C:\k6" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($k6Dir) { $env:PATH += ";$($k6Dir.FullName)" }
}

# ---------------------------------------------------------------
# Helper
# ---------------------------------------------------------------
function Step([string]$msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

# ---------------------------------------------------------------
# 1. Deploy Bicep infrastructure
# ---------------------------------------------------------------
Step "Deploying Bicep infrastructure..."

az group create --name $ResourceGroup --location $Location --output none

$deployOutput = az deployment sub create `
    --name "eshoponweb-$(Get-Date -Format 'yyyyMMddHHmm')" `
    --location $Location `
    --template-file "$scriptDir/infra/main.bicep" `
    --parameters environmentName=$EnvironmentName location=$Location location2=$Location2 resourceGroupName=$ResourceGroup `
    --query "properties.outputs" -o json | ConvertFrom-Json

if ($LASTEXITCODE -ne 0) { throw "Bicep deployment failed." }

$web1Url     = $deployOutput.WEB1_URL.value
$web2Url     = $deployOutput.WEB2_URL.value
$apiUrl      = $deployOutput.API_URL.value
$stagingUrl  = $deployOutput.WEB1_STAGING_SLOT_URL.value
$tmUrl       = $deployOutput.TRAFFIC_MANAGER_URL.value
$tmFqdn      = $deployOutput.TRAFFIC_MANAGER_FQDN.value

# Derive App Service names from URIs (strip https:// and .azurewebsites.net)
$web1Name = $web1Url -replace 'https://' -replace '\.azurewebsites\.net'
$web2Name = $web2Url -replace 'https://' -replace '\.azurewebsites\.net'
$apiName  = $apiUrl  -replace 'https://' -replace '\.azurewebsites\.net'

Write-Host "  Web 1   : $web1Url  (name: $web1Name)"
Write-Host "  Web 2   : $web2Url  (name: $web2Name)"
Write-Host "  API     : $apiUrl   (name: $apiName)"
Write-Host "  Staging : $stagingUrl"
Write-Host "  TM URL  : $tmUrl"

# ---------------------------------------------------------------
# 1b. Bind Traffic Manager hostname to both Web Apps
#     App Service returns 404 otherwise because the Host header
#     arriving from TM DNS is *.trafficmanager.net, not *.azurewebsites.net
# ---------------------------------------------------------------
Step "Binding Traffic Manager hostname '$tmFqdn' to Web Apps..."
az webapp config hostname add `
    --resource-group $ResourceGroup --webapp-name $web1Name `
    --hostname $tmFqdn --output none
if ($LASTEXITCODE -ne 0) { Write-Warning "Could not bind TM hostname to Web 1 – may already exist." }

az webapp config hostname add `
    --resource-group $ResourceGroup --webapp-name $web2Name `
    --hostname $tmFqdn --output none
if ($LASTEXITCODE -ne 0) { Write-Warning "Could not bind TM hostname to Web 2 – may already exist." }

# ---------------------------------------------------------------
# 2. Build & publish projects
# ---------------------------------------------------------------
Step "Publishing Web project..."
$webOut = Join-Path $publishDir "web"
dotnet publish "$scriptDir/src/Web/Web.csproj" -c Release -o $webOut --nologo
if ($LASTEXITCODE -ne 0) { throw "Web publish failed." }

Step "Publishing PublicApi project..."
$apiOut = Join-Path $publishDir "api"
dotnet publish "$scriptDir/src/PublicApi/PublicApi.csproj" -c Release -o $apiOut --nologo
if ($LASTEXITCODE -ne 0) { throw "PublicApi publish failed." }

# ---------------------------------------------------------------
# 3. Create ZIP packages
# ---------------------------------------------------------------
Step "Creating ZIP packages..."
$webZip = Join-Path $publishDir "web.zip"
$apiZip = Join-Path $publishDir "api.zip"

if (Test-Path $webZip) { Remove-Item $webZip }
if (Test-Path $apiZip) { Remove-Item $apiZip }

Compress-Archive -Path "$webOut/*" -DestinationPath $webZip
Compress-Archive -Path "$apiOut/*" -DestinationPath $apiZip

# ---------------------------------------------------------------
# 4. Deploy PublicApi
# ---------------------------------------------------------------
Step "Deploying PublicApi to Azure App Service '$apiName'..."
az webapp deploy --resource-group $ResourceGroup --name $apiName `
    --src-path $apiZip --type zip --output none
if ($LASTEXITCODE -ne 0) { throw "API deployment failed." }

# ---------------------------------------------------------------
# 5. Deploy Web to staging slot of Web 1
# ---------------------------------------------------------------
Step "Deploying Web to STAGING slot of '$web1Name'..."
az webapp deploy --resource-group $ResourceGroup --name $web1Name `
    --slot staging --src-path $webZip --type zip --output none
if ($LASTEXITCODE -ne 0) { throw "Web staging deployment failed." }

# ---------------------------------------------------------------
# 6. Swap staging -> production for Web 1
# ---------------------------------------------------------------
Step "Swapping staging -> production for '$web1Name'..."
az webapp deployment slot swap `
    --resource-group $ResourceGroup --name $web1Name `
    --slot staging --target-slot production --output none
if ($LASTEXITCODE -ne 0) { throw "Slot swap failed." }

# ---------------------------------------------------------------
# 7. Deploy Web directly to Web 2
# ---------------------------------------------------------------
Step "Deploying Web to Web 2 '$web2Name'..."
az webapp deploy --resource-group $ResourceGroup --name $web2Name `
    --src-path $webZip --type zip --output none
if ($LASTEXITCODE -ne 0) { throw "Web 2 deployment failed." }

# ---------------------------------------------------------------
# Summary
# ---------------------------------------------------------------
Write-Host ""
Write-Host "======================================================" -ForegroundColor Green
Write-Host " Deployment complete!" -ForegroundColor Green
Write-Host "======================================================" -ForegroundColor Green
Write-Host "  Web 1 (production)  : $web1Url"
Write-Host "  Web 1 (staging)     : $stagingUrl"
Write-Host "  Web 2               : $web2Url"
Write-Host "  Public API          : $apiUrl"
Write-Host "  Traffic Manager     : $tmUrl"
Write-Host ""
Write-Host "  Sign in via Traffic Manager: http://$tmFqdn"
Write-Host ""
Write-Host "  Load-test the API with k6:"
Write-Host "    k6 run --vus 50 --duration 2m -e API_URL=$apiUrl scripts/k6-load-test.js"
Write-Host ""
