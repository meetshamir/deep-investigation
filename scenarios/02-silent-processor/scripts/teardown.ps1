# teardown.ps1 - Delete all resources for Scenario 2: Silent Processor

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Warning"
Write-Status "Scenario 2: Silent Processor - TEARDOWN" -Type "Warning"
Write-Status "========================================" -Type "Warning"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Nothing to tear down." -Type "Warning"
    exit 0
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status ""
Write-Status "This will DELETE all resources in this resource group!" -Type "Warning"
Write-Status ""

$confirmation = Read-Host "Type 'yes' to confirm deletion"

if ($confirmation -ne "yes") {
    Write-Status "Teardown cancelled." -Type "Info"
    exit 0
}

Write-Status ""
Write-Status "Deleting resource group (this may take several minutes)..."

az group delete `
    --name $config.resourceGroupName `
    --yes `
    --no-wait

Write-Status "Deletion initiated (running in background)" -Type "Success"

# Remove config file
Remove-Item $configPath -Force
Write-Status "Configuration file removed"

Write-Status ""
Write-Status "========================================" -Type "Success"
Write-Status "Teardown initiated!" -Type "Success"
Write-Status "========================================" -Type "Success"
Write-Status ""
Write-Status "The resource group is being deleted in the background."
Write-Status "This typically takes 2-5 minutes to complete."
Write-Status ""
Write-Status "To redeploy, run ./deploy.ps1"
