# break.ps1 - Inject failure for Scenario 3: AKS Midnight Crash
# Deploys the memory-hungry CronJob that causes resource starvation

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Break"
Write-Status "Scenario 3: AKS Midnight Crash - BREAK" -Type "Break"
Write-Status "========================================" -Type "Break"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "AKS Cluster: $($config.aksClusterName)"

# Ensure we have AKS credentials
az aks get-credentials `
    --resource-group $config.resourceGroupName `
    --name $config.aksClusterName `
    --overwrite-existing `
    --output none

Write-Status ""
Write-Status "Injecting failure..." -Type "Break"
Write-Status "Deploying memory-hungry CronJob..."
Write-Status ""

# Deploy the evil cronjob
$k8sPath = Join-Path $ScenarioDir "k8s"
kubectl apply -f (Join-Path $k8sPath "cronjob-evil.yaml")

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to deploy CronJob" -Type "Error"
    exit 1
}

# Update config
$config.status = "broken"
$config.brokenTimestamp = (Get-Date).ToString("o")
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status ""
Write-Status "========================================" -Type "Break"
Write-Status "FAILURE INJECTED!" -Type "Break"
Write-Status "========================================" -Type "Break"
Write-Status ""
Write-Status "What was deployed:"
Write-Status "  CronJob: data-sync"
Write-Status "  Namespace: batch-jobs"
Write-Status "  Schedule: Every 5 minutes"
Write-Status "  Memory Request: 4GB (NO LIMIT!)"
Write-Status ""
Write-Status "What will happen:"
Write-Status "  1. CronJob triggers every 5 minutes"
Write-Status "  2. Job allocates ~3GB of memory"
Write-Status "  3. Node runs out of memory"
Write-Status "  4. Kubernetes OOM-kills web-api pods (lowest priority)"
Write-Status "  5. web-api pods restart but crash again"
Write-Status "  6. After ~10 minutes, job completes and pods recover"
Write-Status ""
Write-Status "To monitor:"
Write-Status "  kubectl get pods -n production -w"
Write-Status "  kubectl get pods -n batch-jobs -w"
Write-Status ""
Write-Status "Or run:"
Write-Status "  ./status.ps1"
Write-Status ""
Write-Status "Then use SRE Agent to investigate:"
Write-Status "  'Our web-api pods keep crashing periodically. What's causing the restarts?'"
