# deploy.ps1 - Deploy Scenario 3: AKS Midnight Crash
# Deploys AKS cluster with Container Insights and production workloads

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 3: AKS Midnight Crash - Deploy" -Type "Info"
Write-Status "========================================" -Type "Info"

# Check Azure login
$account = Test-AzureLogin

# Check kubectl
Write-Status "Checking kubectl..."
$kubectlVersion = kubectl version --client 2>$null
if ($LASTEXITCODE -ne 0) {
    # Try Docker's kubectl
    $dockerKubectl = "C:\Program Files\Docker\Docker\resources\bin\kubectl.exe"
    if (Test-Path $dockerKubectl) {
        $env:PATH = "$env:PATH;C:\Program Files\Docker\Docker\resources\bin"
        $kubectlVersion = kubectl version --client 2>$null
    }
    if ($LASTEXITCODE -ne 0) {
        Write-Status "kubectl not found. Please install kubectl first." -Type "Error"
        Write-Status "Run: winget install --id Kubernetes.kubectl" -Type "Info"
        exit 1
    }
}
Write-Status "  kubectl found"

# Configuration
$location = "eastus2"
$suffix = -join ((97..122) | Get-Random -Count 6 | ForEach-Object { [char]$_ })
$resourceGroupName = "sredi-scenario3-$suffix"

Write-Status "Configuration:"
Write-Status "  Location: $location"
Write-Status "  Resource Group: $resourceGroupName"
Write-Status "  Suffix: $suffix"

# Create resource group
$rg = Get-OrCreateResourceGroup -Name $resourceGroupName -Location $location

# Deploy Bicep template with real-time progress monitoring
Write-Status "Deploying AKS cluster (this may take 10-15 minutes)..."
Write-Status "Resources to deploy: AKS Cluster, Log Analytics, Container Insights"
$infraPath = Join-Path $ScenarioDir "infra" "main.bicep"
$deploymentName = "main-$(Get-Date -Format 'yyyyMMddHHmmss')"

# Start deployment in background
$deployJob = Start-Job -ScriptBlock {
    param($rg, $template, $loc, $depName)
    az deployment group create `
        --resource-group $rg `
        --template-file $template `
        --parameters location=$loc `
        --name $depName `
        --query "properties.outputs" `
        --output json 2>&1
} -ArgumentList $resourceGroupName, $infraPath, $location, $deploymentName

# Monitor deployment progress
Write-Status ""
Write-Host "  📊 Deployment Progress:" -ForegroundColor Cyan
$spinChars = @('⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏')
$spinIdx = 0
$startTime = Get-Date

while ($deployJob.State -eq 'Running') {
    Start-Sleep -Seconds 5
    $spinIdx = ($spinIdx + 1) % $spinChars.Count
    $elapsed = [math]::Round(((Get-Date) - $startTime).TotalMinutes, 1)
    
    # Get current deployment status
    $deployments = az deployment group list `
        --resource-group $resourceGroupName `
        --query "[].{Name:name, State:properties.provisioningState}" `
        --output json 2>$null | ConvertFrom-Json
    
    if ($deployments) {
        $statusLine = "  $($spinChars[$spinIdx]) [$($elapsed)m] "
        
        foreach ($dep in $deployments | Sort-Object Name) {
            $icon = switch ($dep.State) {
                "Succeeded" { "✅" }
                "Running"   { "🔄" }
                "Failed"    { "❌" }
                default     { "⏳" }
            }
            
            $shortName = switch -Regex ($dep.Name) {
                "monitoring" { "Monitor" }
                "aks"        { "AKS" }
                "log"        { "Logs" }
                "main"       { "Main" }
                "Failure"    { "Alert" }
                default      { $dep.Name.Substring(0, [Math]::Min(8, $dep.Name.Length)) }
            }
            
            $statusLine += "$icon$shortName "
        }
        
        Write-Host "`r$statusLine" -NoNewline
    }
}

Write-Host ""  # New line after progress

# Get job result
$result = Receive-Job -Job $deployJob
Remove-Job -Job $deployJob

# Check if deployment succeeded
$finalStatus = az deployment group show `
    --resource-group $resourceGroupName `
    --name $deploymentName `
    --query "properties.provisioningState" `
    --output tsv 2>$null

if ($finalStatus -ne "Succeeded") {
    Write-Status "Infrastructure deployment failed!" -Type "Error"
    Write-Status "Run 'az deployment group show -g $resourceGroupName -n $deploymentName' for details" -Type "Error"
    exit 1
}

# Parse outputs
$deployment = az deployment group show `
    --resource-group $resourceGroupName `
    --name $deploymentName `
    --query "properties.outputs" `
    --output json | ConvertFrom-Json

Write-Status "AKS cluster deployed successfully!" -Type "Success"

$aksClusterName = $deployment.aksClusterName.value

Write-Status "AKS Cluster: $aksClusterName"

# Get AKS credentials
Write-Status "Getting AKS credentials..."
az aks get-credentials `
    --resource-group $resourceGroupName `
    --name $aksClusterName `
    --overwrite-existing `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to get AKS credentials" -Type "Error"
    exit 1
}

# Deploy Kubernetes resources
Write-Status "Deploying Kubernetes workloads..."

$k8sPath = Join-Path $ScenarioDir "k8s"

# Deploy priority classes and production namespace
kubectl apply -f (Join-Path $k8sPath "production" "namespace.yaml")
kubectl apply -f (Join-Path $k8sPath "production" "web-api.yaml")
kubectl apply -f (Join-Path $k8sPath "production" "worker.yaml")
kubectl apply -f (Join-Path $k8sPath "production" "redis.yaml")

# Deploy batch-jobs namespace (but NOT the cronjob yet - that's break.ps1)
kubectl apply -f (Join-Path $k8sPath "batch-jobs" "namespace.yaml")

Write-Status "Waiting for pods to be ready..."
kubectl wait --for=condition=ready pod -l app=web-api -n production --timeout=120s
kubectl wait --for=condition=ready pod -l app=worker -n production --timeout=120s
kubectl wait --for=condition=ready pod -l app=redis -n production --timeout=120s

Write-Status "All pods are ready!" -Type "Success"

# Get web-api service IP
$serviceIp = kubectl get svc web-api -n production -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>$null
if (-not $serviceIp) {
    Write-Status "Waiting for LoadBalancer IP..."
    Start-Sleep -Seconds 30
    $serviceIp = kubectl get svc web-api -n production -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
}

# Save configuration
$config = @{
    resourceGroupName = $resourceGroupName
    location = $location
    suffix = $suffix
    aksClusterName = $aksClusterName
    logAnalyticsWorkspaceName = $deployment.logAnalyticsWorkspaceName.value
    webApiServiceIp = $serviceIp
    deploymentTimestamp = (Get-Date).ToString("o")
    status = "healthy"
}

$configPath = Join-Path $ScenarioDir "config.json"
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status "Configuration saved to config.json"

Write-Status "========================================" -Type "Success"
Write-Status "Deployment Complete!" -Type "Success"
Write-Status "========================================" -Type "Success"
Write-Status ""
Write-Status "Resources deployed:"
Write-Status "  AKS Cluster: $aksClusterName"
Write-Status "  Web API: http://$serviceIp"
Write-Status ""
Write-Status "Deployed pods:"
kubectl get pods -A --selector 'app in (web-api, worker, redis)' --no-headers
Write-Status ""
Write-Status "Next steps:"
Write-Status "  1. Run ./status.ps1 to verify health"
Write-Status "  2. Run ./break.ps1 to inject the evil CronJob"
Write-Status "  3. Wait 5 minutes for crash to occur"
Write-Status "  4. Use SRE Agent to investigate!"
