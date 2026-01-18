# fix.ps1 - Fix the failure for Scenario 3: AKS Midnight Crash
# Deletes the problematic CronJob and any running jobs

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 3: AKS Midnight Crash - FIX" -Type "Info"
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

# Ensure we have AKS credentials
az aks get-credentials `
    --resource-group $config.resourceGroupName `
    --name $config.aksClusterName `
    --overwrite-existing `
    --output none

Write-Status "Applying fix: Deleting problematic CronJob..."

# Delete the cronjob
kubectl delete cronjob data-sync -n batch-jobs --ignore-not-found

# Delete any running jobs
kubectl delete jobs -n batch-jobs --all

Write-Status "CronJob and jobs deleted" -Type "Success"

# Wait for pods to recover
Write-Status "Waiting for web-api pods to recover..."
Start-Sleep -Seconds 10
kubectl wait --for=condition=ready pod -l app=web-api -n production --timeout=120s

# Update config
$config.status = "healthy"
$config.fixedTimestamp = (Get-Date).ToString("o")
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status ""
Write-Status "========================================" -Type "Success"
Write-Status "FIX APPLIED!" -Type "Success"
Write-Status "========================================" -Type "Success"
Write-Status ""
Write-Status "The problematic CronJob has been deleted."
Write-Status "web-api pods should now be stable."
Write-Status ""
Write-Status "Current pod status:"
kubectl get pods -n production
Write-Status ""
Write-Status "To break it again:"
Write-Status "  ./break.ps1"
