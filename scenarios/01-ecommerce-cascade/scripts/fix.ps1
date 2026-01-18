# fix.ps1 - Fix the failure for Scenario 1: E-Commerce Cascade
# Restores CosmosDB RU/s to healthy level

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 1: E-Commerce Cascade - FIX" -Type "Info"
Write-Status "========================================" -Type "Info"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

if ($config.status -ne "broken") {
    Write-Status "Scenario is not currently broken. Run break.ps1 first." -Type "Warning"
    exit 0
}

$healthyRUs = $config.initialRUs

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "CosmosDB Account: $($config.cosmosAccountName)"
Write-Status "Current RU/s: $($config.currentRUs)"
Write-Status "Restoring to: $healthyRUs RU/s"

# Restore CosmosDB throughput
az cosmosdb sql container throughput update `
    --resource-group $config.resourceGroupName `
    --account-name $config.cosmosAccountName `
    --database-name "ecommercedb" `
    --name "products" `
    --throughput $healthyRUs `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to update CosmosDB throughput" -Type "Error"
    exit 1
}

# Update config
$config.currentRUs = $healthyRUs
$config.status = "healthy"
$config.fixedTimestamp = (Get-Date).ToString("o")
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status ""
Write-Status "========================================" -Type "Success"
Write-Status "FIX APPLIED!" -Type "Success"
Write-Status "========================================" -Type "Success"
Write-Status ""
Write-Status "CosmosDB RU/s restored to $healthyRUs"
Write-Status ""
Write-Status "The system should recover automatically:"
Write-Status "  - CosmosDB stops throttling"
Write-Status "  - API latency returns to normal"
Write-Status "  - Redis connections freed up"
Write-Status "  - Frontend latency recovers"
Write-Status ""
Write-Status "To verify:"
Write-Status "  ./generate-load.ps1"
Write-Status "  ./status.ps1"
