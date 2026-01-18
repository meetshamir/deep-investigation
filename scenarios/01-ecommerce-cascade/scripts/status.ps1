# status.ps1 - Check status of Scenario 1: E-Commerce Cascade

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 1: E-Commerce Cascade - STATUS" -Type "Info"
Write-Status "========================================" -Type "Info"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "Scenario Status: $($config.status)"
Write-Status "CosmosDB RU/s: $($config.currentRUs)"
Write-Status ""

# Check CosmosDB throughput
Write-Status "Checking CosmosDB throughput..."
$cosmosRUs = az cosmosdb sql container throughput show `
    --resource-group $config.resourceGroupName `
    --account-name $config.cosmosAccountName `
    --database-name "ecommercedb" `
    --name "products" `
    --query "resource.throughput" -o tsv

Write-Status "  Current throughput: $cosmosRUs RU/s"

if ([int]$cosmosRUs -lt 1000) {
    Write-Status "  WARNING: Low throughput may cause throttling!" -Type "Warning"
}

# Check Container Apps health
Write-Status ""
Write-Status "Checking Container Apps..."

$webUrl = $config.webAppUrl
$apiUrl = $config.apiAppUrl

try {
    $webResponse = Invoke-WebRequest -Uri $webUrl -TimeoutSec 10 -UseBasicParsing
    Write-Status "  Web App: HTTP $($webResponse.StatusCode)" -Type "Success"
} catch {
    Write-Status "  Web App: Error - $($_.Exception.Message)" -Type "Error"
}

try {
    $apiResponse = Invoke-WebRequest -Uri $apiUrl -TimeoutSec 10 -UseBasicParsing
    Write-Status "  API App: HTTP $($apiResponse.StatusCode)" -Type "Success"
} catch {
    Write-Status "  API App: Error - $($_.Exception.Message)" -Type "Error"
}

# Check Application Insights for recent errors
Write-Status ""
Write-Status "Checking Application Insights (last 15 minutes)..."

$appInsightsId = az monitor app-insights component show `
    --resource-group $config.resourceGroupName `
    --app $config.appInsightsName `
    --query "appId" -o tsv

# Query for request performance
$perfQuery = "requests | where timestamp > ago(15m) | summarize avg(duration), percentile(duration, 95), count() by bin(timestamp, 1m) | order by timestamp desc | take 5"

$perfResult = az monitor app-insights query `
    --app $appInsightsId `
    --analytics-query $perfQuery `
    --output json 2>$null | ConvertFrom-Json

if ($perfResult -and $perfResult.tables -and $perfResult.tables[0].rows.Count -gt 0) {
    Write-Status "  Recent request latency (last 5 minutes):"
    foreach ($row in $perfResult.tables[0].rows) {
        $avgMs = [math]::Round($row[1], 0)
        $p95Ms = [math]::Round($row[2], 0)
        $count = $row[3]
        
        $color = if ($avgMs -gt 5000) { "Error" } elseif ($avgMs -gt 1000) { "Warning" } else { "Success" }
        Write-Status "    Avg: ${avgMs}ms, P95: ${p95Ms}ms, Count: $count" -Type $color
    }
}

# Query for 429 errors (throttling)
$throttleQuery = "dependencies | where timestamp > ago(15m) | where resultCode == '429' | summarize count() by target"

$throttleResult = az monitor app-insights query `
    --app $appInsightsId `
    --analytics-query $throttleQuery `
    --output json 2>$null | ConvertFrom-Json

if ($throttleResult -and $throttleResult.tables -and $throttleResult.tables[0].rows.Count -gt 0) {
    Write-Status ""
    Write-Status "  THROTTLING DETECTED (HTTP 429):" -Type "Warning"
    foreach ($row in $throttleResult.tables[0].rows) {
        Write-Status "    $($row[0]): $($row[1]) throttled requests" -Type "Warning"
    }
}

# Summary
Write-Status ""
Write-Status "========================================"
if ($config.status -eq "healthy") {
    Write-Status "SCENARIO IS HEALTHY" -Type "Success"
    Write-Status "Run ./break.ps1 to inject the failure"
} elseif ($config.status -eq "broken") {
    Write-Status "SCENARIO IS BROKEN" -Type "Break"
    Write-Status "Use SRE Agent to investigate!"
    Write-Status "Or run ./fix.ps1 to restore"
}
Write-Status "========================================"
