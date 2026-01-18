# break.ps1 - Inject failure for Scenario 1: E-Commerce Cascade
# Reduces CosmosDB RU/s to trigger throttling cascade

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Break"
Write-Status "Scenario 1: E-Commerce Cascade - BREAK" -Type "Break"
Write-Status "========================================" -Type "Break"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "CosmosDB Account: $($config.cosmosAccountName)"
Write-Status "Current RU/s: $($config.currentRUs)"

$brokenRUs = 400

Write-Status ""
Write-Status "Injecting failure..." -Type "Break"
Write-Status "Reducing CosmosDB RU/s from $($config.currentRUs) to $brokenRUs"
Write-Status ""

# Reduce CosmosDB throughput dramatically
az cosmosdb sql container throughput update `
    --resource-group $config.resourceGroupName `
    --account-name $config.cosmosAccountName `
    --database-name "ecommercedb" `
    --name "products" `
    --throughput $brokenRUs `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to update CosmosDB throughput" -Type "Error"
    exit 1
}

# Update config
$config.currentRUs = $brokenRUs
$config.status = "broken"
$config | Add-Member -NotePropertyName "brokenTimestamp" -NotePropertyValue (Get-Date).ToString("o") -Force
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status ""
Write-Status "========================================" -Type "Break"
Write-Status "FAILURE INJECTED!" -Type "Break"
Write-Status "========================================" -Type "Break"
Write-Status ""
Write-Status "What happened:"
Write-Status "  CosmosDB RU/s reduced from 4000 to 400"
Write-Status "  (Simulating 'cost optimization' gone wrong)"
Write-Status ""
Write-Status "The cascade that will occur:"
Write-Status "  1. CosmosDB starts throttling (HTTP 429)"
Write-Status "  2. API retries with backoff → latency spikes"
Write-Status "  3. API connections held longer → Redis pool exhausted"
Write-Status "  4. Frontend times out waiting for API"
Write-Status ""
Write-Status "To trigger the cascade:"
Write-Status "  ./generate-load.ps1"
Write-Status ""
Write-Status "Then use SRE Agent to investigate:"
Write-Status "  'Checkout is very slow and timing out. What's causing the latency?'"
