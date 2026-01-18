# status.ps1 - Check status of Scenario 3: AKS Midnight Crash

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 3: AKS Midnight Crash - STATUS" -Type "Info"
Write-Status "========================================" -Type "Info"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "AKS Cluster: $($config.aksClusterName)"
Write-Status "Scenario Status: $($config.status)"
Write-Status ""

# Ensure we have AKS credentials
az aks get-credentials `
    --resource-group $config.resourceGroupName `
    --name $config.aksClusterName `
    --overwrite-existing `
    --output none 2>$null

# Check production pods
Write-Status "Production Pods:"
Write-Status "---------------"
$pods = kubectl get pods -n production -o json | ConvertFrom-Json

foreach ($pod in $pods.items) {
    $name = $pod.metadata.name
    $status = $pod.status.phase
    $restarts = ($pod.status.containerStatuses | ForEach-Object { $_.restartCount } | Measure-Object -Sum).Sum
    
    $color = "Success"
    if ($status -ne "Running") {
        $color = "Error"
    } elseif ($restarts -gt 0) {
        $color = "Warning"
    }
    
    Write-Status "  $name - $status (Restarts: $restarts)" -Type $color
}

# Check for OOMKilled events
Write-Status ""
Write-Status "Recent OOMKilled Events:"
Write-Status "------------------------"
$events = kubectl get events -n production --field-selector reason=OOMKilled -o json 2>$null | ConvertFrom-Json

if ($events -and $events.items.Count -gt 0) {
    foreach ($event in $events.items | Select-Object -Last 5) {
        $time = $event.lastTimestamp
        $pod = $event.involvedObject.name
        Write-Status "  $time - $pod was OOMKilled" -Type "Warning"
    }
} else {
    Write-Status "  No OOMKilled events found"
}

# Check batch-jobs namespace
Write-Status ""
Write-Status "Batch Jobs Namespace:"
Write-Status "--------------------"

$cronjob = kubectl get cronjob -n batch-jobs -o json 2>$null | ConvertFrom-Json
if ($cronjob -and $cronjob.items.Count -gt 0) {
    foreach ($cj in $cronjob.items) {
        $name = $cj.metadata.name
        $schedule = $cj.spec.schedule
        $lastSchedule = $cj.status.lastScheduleTime
        Write-Status "  CronJob: $name (Schedule: $schedule)" -Type "Warning"
        Write-Status "  Last run: $lastSchedule"
    }
    
    # Check running jobs
    $jobs = kubectl get jobs -n batch-jobs -o json 2>$null | ConvertFrom-Json
    if ($jobs -and $jobs.items.Count -gt 0) {
        Write-Status ""
        Write-Status "  Running Jobs:"
        foreach ($job in $jobs.items) {
            $jobName = $job.metadata.name
            $active = $job.status.active
            $succeeded = $job.status.succeeded
            Write-Status "    $jobName - Active: $active, Succeeded: $succeeded" -Type "Break"
        }
    }
} else {
    Write-Status "  No CronJobs found (scenario not broken)"
}

# Check node memory
Write-Status ""
Write-Status "Node Memory Usage:"
Write-Status "-----------------"
$nodes = kubectl top nodes 2>$null
if ($nodes) {
    $nodes | ForEach-Object { Write-Status "  $_" }
} else {
    Write-Status "  (metrics not available yet - try again in a minute)"
}

# Summary
Write-Status ""
Write-Status "========================================"
if ($config.status -eq "healthy") {
    Write-Status "SCENARIO IS HEALTHY" -Type "Success"
    Write-Status "Run ./break.ps1 to inject the failure"
} elseif ($config.status -eq "broken") {
    Write-Status "SCENARIO IS BROKEN" -Type "Break"
    Write-Status "Wait for CronJob to trigger (every 5 minutes)"
    Write-Status "Watch for pod crashes with: kubectl get pods -n production -w"
    Write-Status ""
    Write-Status "Use SRE Agent to investigate!"
    Write-Status "Or run ./fix.ps1 to restore"
}
Write-Status "========================================"
