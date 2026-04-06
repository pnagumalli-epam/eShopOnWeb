<#
.SYNOPSIS
  Delete all Azure resources created by deploy.ps1.

.PARAMETER ResourceGroup
  Name of the resource group to delete (default: rg-eshoponweb).

.EXAMPLE
  .\cleanup.ps1 -ResourceGroup rg-eshoponweb
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ResourceGroup = "rg-Az204-eShoponweb"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ($PSCmdlet.ShouldProcess($ResourceGroup, "Delete resource group and all contained resources")) {
    Write-Host "Deleting resource group '$ResourceGroup' and all resources inside it..." -ForegroundColor Yellow
    az group delete --name $ResourceGroup --yes --no-wait
    Write-Host "Deletion initiated. Resources will be removed within a few minutes." -ForegroundColor Green
}
