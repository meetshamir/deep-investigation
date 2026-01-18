# status.ps1 - Check status of Scenario 2: Silent Processor

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 2: Silent Processor - STATUS" -Type "Info"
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
Write-Status ""

# Check blob count in uploads container
Write-Status "Checking blob storage..."

$blobCount = az storage blob list `
    --container-name $config.uploadContainerName `
    --account-name $config.storageAccountName `
    --auth-mode login `
    --query "length(@)" -o tsv 2>$null

Write-Status "  Blobs in 'uploads' container: $blobCount"

# Check Function App health
Write-Status ""
Write-Status "Checking Function App..."
$functionState = az functionapp show `
    --resource-group $config.resourceGroupName `
    --name $config.functionAppName `
    --query "state" -o tsv

Write-Status "  Function App state: $functionState"

# Check recent function executions from Application Insights
Write-Status ""
Write-Status "Checking Application Insights (last 15 minutes)..."

$appInsightsId = az monitor app-insights component show `
    --resource-group $config.resourceGroupName `
    --app $config.appInsightsName `
    --query "appId" -o tsv

# Query for function executions
$query = "requests | where timestamp > ago(15m) | where name contains 'ProcessBlob' | summarize total=count(), succeeded=countif(success==true), failed=countif(success==false)"

$result = az monitor app-insights query `
    --app $appInsightsId `
    --analytics-query $query `
    --output json 2>$null | ConvertFrom-Json

if ($result -and $result.tables -and $result.tables[0].rows.Count -gt 0) {
    $row = $result.tables[0].rows[0]
    $total = $row[0]
    $succeeded = $row[1]
    $failed = $row[2]
    
    Write-Status "  Total executions: $total"
    if ($succeeded -gt 0) {
        Write-Status "  Succeeded: $succeeded" -Type "Success"
    }
    if ($failed -gt 0) {
        Write-Status "  Failed: $failed" -Type "Error"
    }
} else {
    Write-Status "  No function executions in the last 15 minutes"
}

# Query for exceptions
$exceptionQuery = "exceptions | where timestamp > ago(15m) | summarize count() by type | order by count_ desc | take 5"

$exceptionResult = az monitor app-insights query `
    --app $appInsightsId `
    --analytics-query $exceptionQuery `
    --output json 2>$null | ConvertFrom-Json

if ($exceptionResult -and $exceptionResult.tables -and $exceptionResult.tables[0].rows.Count -gt 0) {
    Write-Status ""
    Write-Status "Recent exceptions:" -Type "Warning"
    foreach ($row in $exceptionResult.tables[0].rows) {
        Write-Status "  $($row[0]): $($row[1]) occurrences" -Type "Warning"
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
} else {
    Write-Status "SCENARIO STATUS: $($config.status)" -Type "Warning"
}
Write-Status "========================================"
