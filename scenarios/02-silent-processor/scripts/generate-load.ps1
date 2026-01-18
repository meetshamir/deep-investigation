# generate-load.ps1 - Generate test load for Scenario 2: Silent Processor

#Requires -Version 7.0

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

param(
    [int]$FileCount = 5,
    [int]$DelaySeconds = 2
)

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 2: Silent Processor - LOAD" -Type "Info"
Write-Status "========================================" -Type "Info"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Resource Group: $($config.resourceGroupName)"
Write-Status "Storage Account: $($config.storageAccountName)"
Write-Status "Container: $($config.uploadContainerName)"
Write-Status ""
Write-Status "Uploading $FileCount test files..."

for ($i = 1; $i -le $FileCount; $i++) {
    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $fileName = "test-file-$timestamp-$i.txt"
    $content = @"
Test File #$i
Generated: $(Get-Date)
Purpose: SRE Agent Deep Investigation Demo
Scenario: Silent Processor

This file should be processed by the Function App and recorded in SQL Database.
If you're seeing this in the 'uploads' container but no record in SQL, 
something is wrong!
"@
    
    # Create temp file
    $tempFile = Join-Path $env:TEMP $fileName
    $content | Set-Content $tempFile
    
    # Upload to blob storage using Azure CLI (supports Entra ID auth)
    az storage blob upload `
        --container-name $config.uploadContainerName `
        --account-name $config.storageAccountName `
        --file $tempFile `
        --name $fileName `
        --auth-mode login `
        --output none 2>$null
    
    if ($LASTEXITCODE -eq 0) {
        Write-Status "Uploaded: $fileName" -Type "Success"
    } else {
        Write-Status "Failed to upload: $fileName" -Type "Error"
    }
    
    # Clean up temp file
    Remove-Item $tempFile -Force
    
    # Delay between uploads
    if ($i -lt $FileCount) {
        Start-Sleep -Seconds $DelaySeconds
    }
}

Write-Status ""
Write-Status "========================================"
Write-Status "Upload complete!" -Type "Success"
Write-Status "========================================"
Write-Status ""
Write-Status "What happens next:"
Write-Status "  1. Event Grid triggers the Function App for each file"
Write-Status "  2. Function App processes the file and stores metadata in SQL"
Write-Status ""

if ($config.status -eq "broken") {
    Write-Status "SCENARIO IS BROKEN - files will NOT be processed!" -Type "Warning"
    Write-Status "Wait 1-2 minutes, then run ./status.ps1 to see errors"
    Write-Status ""
    Write-Status "Then use SRE Agent to investigate:"
    Write-Status "  'Files uploaded to blob storage are not being processed'"
} else {
    Write-Status "Wait 1-2 minutes, then run ./status.ps1 to verify processing"
}
