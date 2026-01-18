# deploy.ps1 - Deploy Scenario 1: E-Commerce Cascade
# Deploys ACR + Container Apps + CosmosDB + Redis + Monitoring
# Then builds and pushes Docker images

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"
$AppsDir = Join-Path $ScenarioDir "apps"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 1: E-Commerce Cascade - Deploy" -Type "Info"
Write-Status "========================================" -Type "Info"

# Check prerequisites
Write-Status "Checking prerequisites..."

# Check Azure login
$account = Test-AzureLogin

# Configuration
$location = "eastus2"
$suffix = -join ((97..122) | Get-Random -Count 6 | ForEach-Object { [char]$_ })
$resourceGroupName = "sredi-scenario1-$suffix"
$deploymentName = "main-$(Get-Date -Format 'yyyyMMddHHmmss')"

Write-Status "Configuration:"
Write-Status "  Location: $location"
Write-Status "  Resource Group: $resourceGroupName"
Write-Status "  Suffix: $suffix"

# Create resource group
$rg = Get-OrCreateResourceGroup -Name $resourceGroupName -Location $location

# Phase 1: Deploy infrastructure (synchronously - more reliable)
Write-Status ""
Write-Status "Phase 1: Deploying infrastructure (15-25 minutes)..."
Write-Status "Resources: ACR, Monitoring, Redis, CosmosDB, Container Apps"
Write-Status "This will take a while. Redis Cache alone takes ~15 minutes."
Write-Status ""

$infraPath = Join-Path $ScenarioDir "infra" "main.bicep"

# Run deployment synchronously for reliability
$startTime = Get-Date
az deployment group create `
    --resource-group $resourceGroupName `
    --template-file $infraPath `
    --parameters location=$location `
    --name $deploymentName `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Infrastructure deployment failed!" -Type "Error"
    Write-Status "Run: az deployment group show -g $resourceGroupName -n $deploymentName" -Type "Error"
    exit 1
}

$elapsed = [math]::Round(((Get-Date) - $startTime).TotalMinutes, 1)
Write-Status "Infrastructure deployed in $elapsed minutes!" -Type "Success"

$deployment = az deployment group show `
    --resource-group $resourceGroupName `
    --name $deploymentName `
    --query "properties.outputs" `
    --output json | ConvertFrom-Json

# Extract values
$webAppName = $deployment.webAppUrl.value -replace 'https://' -replace '\..*',''
$apiAppName = $deployment.apiAppUrl.value -replace 'https://' -replace '\..*',''
$acrName = $deployment.acrName.value
$acrLoginServer = $deployment.acrLoginServer.value
$redisName = $deployment.redisName.value
$cosmosAccountName = $deployment.cosmosAccountName.value

# Phase 2: Build Docker images using ACR Tasks (no local Docker needed!)
Write-Status ""
Write-Status "Phase 2: Building container images in ACR..."

$apiImageTag = "$acrLoginServer/ecommerce-api:latest"
$webImageTag = "$acrLoginServer/ecommerce-web:latest"

Write-Status "Building API image in ACR (this may take 2-3 minutes)..."
az acr build `
    --registry $acrName `
    --image ecommerce-api:latest `
    (Join-Path $AppsDir "api") `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to build API image" -Type "Error"
    exit 1
}

Write-Status "Building Web image in ACR..."
az acr build `
    --registry $acrName `
    --image ecommerce-web:latest `
    (Join-Path $AppsDir "web") `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to build Web image" -Type "Error"
    exit 1
}

Write-Status "Images built in ACR!" -Type "Success"

# Phase 3: Update Container Apps
Write-Status ""
Write-Status "Phase 3: Updating Container Apps with custom images..."

$acrCredentials = az acr credential show --name $acrName --output json | ConvertFrom-Json
$acrUsername = $acrCredentials.username
$acrPassword = $acrCredentials.passwords[0].value

# Configure ACR registry for API app
Write-Status "Configuring ACR access for API app..."
az containerapp registry set `
    --name $apiAppName `
    --resource-group $resourceGroupName `
    --server $acrLoginServer `
    --username $acrUsername `
    --password $acrPassword `
    --output none

# Update API app image
az containerapp update `
    --name $apiAppName `
    --resource-group $resourceGroupName `
    --image $apiImageTag `
    --output none

# Configure ACR registry for Web app
Write-Status "Configuring ACR access for Web app..."
az containerapp registry set `
    --name $webAppName `
    --resource-group $resourceGroupName `
    --server $acrLoginServer `
    --username $acrUsername `
    --password $acrPassword `
    --output none

# Update Web app image
az containerapp update `
    --name $webAppName `
    --resource-group $resourceGroupName `
    --image $webImageTag `
    --output none

Write-Status "Container Apps updated!" -Type "Success"

# Phase 4: Wait and seed data
Write-Status ""
Write-Status "Phase 4: Waiting for apps and seeding data..."
Start-Sleep -Seconds 30

$apiAppUrl = $deployment.apiAppUrl.value
$webAppUrl = $deployment.webAppUrl.value

# Wait for API
$retries = 0
$ready = $false
while (-not $ready -and $retries -lt 12) {
    try {
        $health = Invoke-RestMethod -Uri "$apiAppUrl/health" -TimeoutSec 10 -ErrorAction Stop
        $ready = $true
        Write-Status "API ready: $($health.status)" -Type "Success"
    } catch {
        $retries++
        Write-Host "." -NoNewline
        Start-Sleep -Seconds 10
    }
}
Write-Host ""

# Seed data
try {
    $seed = Invoke-RestMethod -Uri "$apiAppUrl/seed" -Method POST -TimeoutSec 30
    Write-Status "Seeded $($seed.seeded.Count) products" -Type "Success"
} catch {
    Write-Status "Seed failed - call POST $apiAppUrl/seed manually" -Type "Warning"
}

# Save config
$config = @{
    resourceGroupName = $resourceGroupName
    location = $location
    suffix = $suffix
    webAppUrl = $webAppUrl
    apiAppUrl = $apiAppUrl
    webAppName = $webAppName
    apiAppName = $apiAppName
    cosmosAccountName = $cosmosAccountName
    redisName = $redisName
    acrName = $acrName
    acrLoginServer = $acrLoginServer
    appInsightsName = $deployment.appInsightsName.value
    containerAppsEnvName = $deployment.containerAppsEnvName.value
    initialRUs = 4000
    currentRUs = 4000
    deploymentTimestamp = (Get-Date).ToString("o")
    status = "healthy"
}

$configPath = Join-Path $ScenarioDir "config.json"
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status "========================================" -Type "Success"
Write-Status "Deployment Complete!" -Type "Success"
Write-Status "========================================" -Type "Success"
Write-Status ""
Write-Status "🌐 Web: $webAppUrl"
Write-Status "🔌 API: $apiAppUrl"
Write-Status ""
Write-Status "Next steps:"
Write-Status "  1. Open the Web App in a browser"
Write-Status "  2. Run ./generate-load.ps1 to simulate traffic"
Write-Status "  3. Run ./break.ps1 to inject the failure"
Write-Status "  4. Use SRE Agent to investigate!"
