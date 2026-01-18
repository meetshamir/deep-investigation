# break.ps1 - Inject failure for Scenario 2: Silent Processor
# This script removes the Function App's Key Vault access, breaking secret retrieval

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Break"
Write-Status "Scenario 2: Silent Processor - BREAK" -Type "Break"
Write-Status "========================================" -Type "Break"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "Key Vault: $($config.keyVaultName)"
Write-Status "Function App: $($config.functionAppName)"

Write-Status ""
Write-Status "Injecting failure..." -Type "Break"
Write-Status ""

# Step 1: Get the Key Vault Secrets User role assignment
Write-Status "Step 1: Finding Key Vault role assignment for Function App..."

$keyVaultId = az keyvault show `
    --resource-group $config.resourceGroupName `
    --name $config.keyVaultName `
    --query "id" -o tsv

# Key Vault Secrets User role ID
$kvSecretsUserRoleId = "4633458b-17de-408a-b874-0445c86b69e6"

$roleAssignment = az role assignment list `
    --scope $keyVaultId `
    --assignee $config.functionAppPrincipalId `
    --role $kvSecretsUserRoleId `
    --query "[0].id" -o tsv

if (-not $roleAssignment) {
    Write-Status "Could not find Key Vault role assignment" -Type "Error"
    exit 1
}

# Step 2: Remove the role assignment
Write-Status "Step 2: Removing Key Vault Secrets User role from Function App..."

az role assignment delete --ids $roleAssignment --output none

if ($LASTEXITCODE -ne 0) {
    Write-Status "Failed to remove role assignment" -Type "Error"
    exit 1
}

# Step 3: DO NOT restart the Function App - let it fail on next invocation
Write-Status "Step 3: NOT restarting Function App (cached tokens will expire)"
Write-Status "         Next function execution will fail to read Key Vault secrets."

# Update config status
$config.status = "broken"
$config.brokenTimestamp = (Get-Date).ToString("o")
$config.removedRoleAssignmentId = $roleAssignment
$config | ConvertTo-Json -Depth 10 | Set-Content $configPath

Write-Status ""
Write-Status "========================================" -Type "Break"
Write-Status "FAILURE INJECTED!" -Type "Break"
Write-Status "========================================" -Type "Break"
Write-Status ""
Write-Status "What happened:"
Write-Status "  1. Key Vault Secrets User role was removed from Function App"
Write-Status "  2. Function App can no longer read SQL connection string from Key Vault"
Write-Status "  3. Cached access tokens will expire within minutes"
Write-Status ""
Write-Status "What will happen now:"
Write-Status "  - Blobs uploaded to storage will trigger Event Grid"
Write-Status "  - Event Grid will deliver events to Function App"
Write-Status "  - Function App will try to read secret from Key Vault"
Write-Status "  - Key Vault access will FAIL (403 Forbidden)"
Write-Status "  - Error will be logged to Application Insights"
Write-Status "  - Activity Log will show the role assignment deletion!"
Write-Status ""
Write-Status "To trigger the failure:"
Write-Status "  ./generate-load.ps1"
Write-Status ""
Write-Status "Then use SRE Agent to investigate:"
Write-Status "  'Files uploaded to blob storage are not being processed'"
