# deploy.ps1 - Deploy Scenario 2: Silent Processor
# This script deploys all infrastructure and the Function App code

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 2: Silent Processor - Deploy" -Type "Info"
Write-Status "========================================" -Type "Info"

# Check Azure login
$account = Test-AzureLogin

# Configuration
$location = "eastus2"
$suffix = -join ((97..122) | Get-Random -Count 6 | ForEach-Object { [char]$_ })
$resourceGroupName = "sredi-scenario2-$suffix"

Write-Status "Configuration:"
Write-Status "  Location: $location"
Write-Status "  Resource Group: $resourceGroupName"
Write-Status "  Suffix: $suffix"

# Create resource group
$rg = Get-OrCreateResourceGroup -Name $resourceGroupName -Location $location

# Deploy Bicep template with real-time progress monitoring
Write-Status "Deploying infrastructure (this may take 5-10 minutes)..."
Write-Status "Resources to deploy: Storage, SQL, Function App, Key Vault, Monitoring"
$infraPath = Join-Path $ScenarioDir "infra" "main.bicep"
$deploymentName = "main-$(Get-Date -Format 'yyyyMMddHHmmss')"

# Get current user's Entra ID info for SQL Server admin
Write-Status "Getting current user's Entra ID info..."
$currentUserObjectId = az ad signed-in-user show --query "id" -o tsv
$currentUserUpn = az ad signed-in-user show --query "userPrincipalName" -o tsv
Write-Status "  SQL Admin: $currentUserUpn"

# Start deployment in background
$deployJob = Start-Job -ScriptBlock {
    param($rg, $template, $loc, $depName, $objectId, $upn)
    az deployment group create `
        --resource-group $rg `
        --template-file $template `
        --parameters location=$loc entraAdminObjectId=$objectId entraAdminLoginName=$upn `
        --name $depName `
        --query "properties.outputs" `
        --output json 2>&1
} -ArgumentList $resourceGroupName, $infraPath, $location, $deploymentName, $currentUserObjectId, $currentUserUpn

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
                "storage"    { "Storage" }
                "function"   { "Func" }
                "keyvault"   { "KeyVault" }
                "sql"        { "SQL" }
                "eventgrid"  { "EventGrid" }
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

Write-Status "Infrastructure deployed successfully!" -Type "Success"

# Extract outputs
$storageAccountName = $deployment.storageAccountName.value
$functionAppName = $deployment.functionAppName.value
$keyVaultName = $deployment.keyVaultName.value

Write-Status "Deployed resources:"
Write-Status "  Storage Account: $storageAccountName"
Write-Status "  Function App: $functionAppName"
Write-Status "  Key Vault: $keyVaultName"

# Deploy Function App code
Write-Status "Deploying Function App code..."
$appPath = Join-Path $ScenarioDir "apps" "blob-processor"

# Create a zip of the function app
$zipPath = Join-Path $env:TEMP "blob-processor.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath }

# Install npm dependencies first
Push-Location $appPath
npm install --production 2>$null
Pop-Location

Compress-Archive -Path "$appPath\*" -DestinationPath $zipPath -Force

# Deploy the zip
az functionapp deployment source config-zip `
    --resource-group $resourceGroupName `
    --name $functionAppName `
    --src $zipPath `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Function App code deployment failed!" -Type "Error"
    exit 1
}

Write-Status "Function App code deployed successfully!" -Type "Success"

# Wait for function to be ready
Write-Status "Waiting for Function App to be ready..."
Start-Sleep -Seconds 30

# Save configuration for other scripts
$config = @{
    resourceGroupName = $resourceGroupName
    location = $location
    suffix = $suffix
    storageAccountName = $storageAccountName
    functionAppName = $functionAppName
    functionAppPrincipalId = $deployment.functionAppPrincipalId.value
    keyVaultName = $keyVaultName
    sqlServerName = $deployment.sqlServerName.value
    appInsightsName = $deployment.appInsightsName.value
    uploadContainerName = $deployment.uploadContainerName.value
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
Write-Status "Next steps:"
Write-Status "  1. Run ./generate-load.ps1 to upload test files"
Write-Status "  2. Run ./status.ps1 to verify processing works"
Write-Status "  3. Run ./break.ps1 to inject the failure"
Write-Status "  4. Use SRE Agent to investigate!"
Write-Status ""
Write-Status "Resource Group: $resourceGroupName"
