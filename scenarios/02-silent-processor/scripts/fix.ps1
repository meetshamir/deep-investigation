# fix.ps1 - Fix the failure for Scenario 2: Silent Processor
# This script restores the Key Vault Secrets User role to the Function App

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 2: Silent Processor - FIX" -Type "Info"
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

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "Key Vault: $($config.keyVaultName)"
Write-Status "Function App: $($config.functionAppName)"

# The fix: Restore Key Vault Secrets User role
Write-Status ""
Write-Status "Applying fix: Restoring Key Vault Secrets User role..."

$keyVaultId = az keyvault show `
    --resource-group $config.resourceGroupName `
    --name $config.keyVaultName `
    --query "id" -o tsv

# Key Vault Secrets User role ID
$kvSecretsUserRoleId = "4633458b-17de-408a-b874-0445c86b69e6"

az role assignment create `
    --role $kvSecretsUserRoleId `
    --assignee-object-id $config.functionAppPrincipalId `
    --assignee-principal-type ServicePrincipal `
    --scope $keyVaultId `
    --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to restore role assignment" -Type "Error"
    exit 1
}

# Restart Function App to clear any cached failed auth
Write-Status "Restarting Function App..."
az functionapp restart `
    --resource-group $config.resourceGroupName `
    --name $config.functionAppName `
    --output none

# Wait for function to be ready
Write-Status "Waiting for Function App to restart..."
Start-Sleep -Seconds 30

# Update config status
$config.status = "healthy"
$config.fixedTimestamp = (Get-Date).ToString("o")
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status ""
Write-Status "========================================" -Type "Success"
Write-Status "FIX APPLIED!" -Type "Success"
Write-Status "========================================" -Type "Success"
Write-Status ""
Write-Status "The Key Vault access has been restored:"
Write-Status "  1. Key Vault Secrets User role re-assigned to Function App"
Write-Status "  2. Function App restarted to refresh auth tokens"
Write-Status "  3. Function App can now read secrets from Key Vault"
Write-Status ""
Write-Status "To verify the fix:"
Write-Status "  ./generate-load.ps1"
Write-Status "  ./status.ps1"
Write-Status ""
Write-Status "To break it again:"
Write-Status "  ./break.ps1"
