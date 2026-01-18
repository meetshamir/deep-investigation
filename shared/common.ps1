# Common functions for SRE Agent Deep Investigation Demo
# This file is dot-sourced by scenario scripts

#Requires -Version 7.0

$ErrorActionPreference = "Stop"

# Colors for output
function Write-Status {
    param([string]$Message, [string]$Type = "Info")
    
    $color = switch ($Type) {
        "Info"    { "Cyan" }
        "Success" { "Green" }
        "Warning" { "Yellow" }
        "Error"   { "Red" }
        "Break"   { "Magenta" }
        default   { "White" }
    }
    
    $prefix = switch ($Type) {
        "Info"    { "ℹ️ " }
        "Success" { "✅" }
        "Warning" { "⚠️ " }
        "Error"   { "❌" }
        "Break"   { "💥" }
        default   { "  " }
    }
    
    Write-Host "$prefix $Message" -ForegroundColor $color
}

function Test-AzureLogin {
    Write-Status "Checking Azure CLI login status..."
    
    $account = az account show 2>$null | ConvertFrom-Json
    if (-not $account) {
        Write-Status "Not logged in to Azure CLI. Running 'az login'..." -Type "Warning"
        az login
        $account = az account show | ConvertFrom-Json
    }
    
    Write-Status "Logged in as: $($account.user.name)" -Type "Success"
    Write-Status "Subscription: $($account.name) ($($account.id))"
    
    return $account
}

function Get-OrCreateResourceGroup {
    param(
        [Parameter(Mandatory)]
        [string]$Name,
        
        [Parameter(Mandatory)]
        [string]$Location
    )
    
    $rg = az group show --name $Name 2>$null | ConvertFrom-Json
    
    if (-not $rg) {
        Write-Status "Creating resource group '$Name' in '$Location'..."
        $rg = az group create --name $Name --location $Location | ConvertFrom-Json
        Write-Status "Resource group created" -Type "Success"
    } else {
        Write-Status "Resource group '$Name' already exists"
    }
    
    return $rg
}

function Deploy-BicepTemplate {
    param(
        [Parameter(Mandatory)]
        [string]$ResourceGroupName,
        
        [Parameter(Mandatory)]
        [string]$TemplateFile,
        
        [hashtable]$Parameters = @{},
        
        [string]$DeploymentName = "deployment-$(Get-Date -Format 'yyyyMMddHHmmss')"
    )
    
    Write-Status "Deploying Bicep template: $TemplateFile"
    
    $paramString = ""
    foreach ($key in $Parameters.Keys) {
        $value = $Parameters[$key]
        $paramString += " $key=$value"
    }
    
    $cmd = "az deployment group create --resource-group $ResourceGroupName --template-file `"$TemplateFile`" --name $DeploymentName"
    if ($paramString) {
        $cmd += " --parameters$paramString"
    }
    
    Write-Status "Running: $cmd"
    $result = Invoke-Expression $cmd | ConvertFrom-Json
    
    if ($LASTEXITCODE -ne 0) {
        Write-Status "Deployment failed!" -Type "Error"
        throw "Bicep deployment failed"
    }
    
    Write-Status "Deployment completed successfully" -Type "Success"
    return $result
}

function Wait-ForResourceHealth {
    param(
        [Parameter(Mandatory)]
        [string]$ResourceId,
        
        [int]$TimeoutSeconds = 300,
        
        [int]$IntervalSeconds = 10
    )
    
    Write-Status "Waiting for resource to be healthy: $ResourceId"
    
    $elapsed = 0
    while ($elapsed -lt $TimeoutSeconds) {
        $health = az resource show --ids $ResourceId --query "properties.provisioningState" -o tsv 2>$null
        
        if ($health -eq "Succeeded") {
            Write-Status "Resource is healthy" -Type "Success"
            return $true
        }
        
        Start-Sleep -Seconds $IntervalSeconds
        $elapsed += $IntervalSeconds
        Write-Host "." -NoNewline
    }
    
    Write-Status "Timeout waiting for resource health" -Type "Warning"
    return $false
}

function Watch-DeploymentProgress {
    <#
    .SYNOPSIS
    Monitors Azure deployment progress with real-time status updates.
    
    .PARAMETER ResourceGroupName
    The resource group where deployment is running.
    
    .PARAMETER DeploymentName
    The name of the deployment to monitor.
    
    .PARAMETER TimeoutMinutes
    Maximum time to wait for deployment (default: 30 minutes).
    #>
    param(
        [Parameter(Mandatory)]
        [string]$ResourceGroupName,
        
        [Parameter(Mandatory)]
        [string]$DeploymentName,
        
        [int]$TimeoutMinutes = 30
    )
    
    $spinChars = @('⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏')
    $spinIdx = 0
    $startTime = Get-Date
    $timeoutTime = $startTime.AddMinutes($TimeoutMinutes)
    
    Write-Host "  📊 Deployment Progress:" -ForegroundColor Cyan
    
    while ((Get-Date) -lt $timeoutTime) {
        Start-Sleep -Seconds 5
        $spinIdx = ($spinIdx + 1) % $spinChars.Count
        $elapsed = [math]::Round(((Get-Date) - $startTime).TotalMinutes, 1)
        
        # Get main deployment status
        $mainStatus = az deployment group show `
            --resource-group $ResourceGroupName `
            --name $DeploymentName `
            --query "properties.provisioningState" `
            --output tsv 2>$null
        
        if ($mainStatus -eq "Succeeded") {
            Write-Host "`r  ✅ Deployment completed in $elapsed minutes                    "
            return $true
        }
        
        if ($mainStatus -eq "Failed") {
            Write-Host "`r  ❌ Deployment failed after $elapsed minutes                    "
            return $false
        }
        
        # Get all sub-deployment statuses
        $deployments = az deployment group list `
            --resource-group $ResourceGroupName `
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
                
                # Show condensed deployment name
                $shortName = switch -Regex ($dep.Name) {
                    "monitoring" { "Monitor" }
                    "redis"      { "Redis" }
                    "cosmos"     { "Cosmos" }
                    "container"  { "Apps" }
                    "storage"    { "Storage" }
                    "function"   { "Func" }
                    "keyvault"   { "KV" }
                    "sql"        { "SQL" }
                    "aks"        { "AKS" }
                    "main"       { "Main" }
                    "Failure"    { "Alert" }
                    default      { $dep.Name.Substring(0, [Math]::Min(8, $dep.Name.Length)) }
                }
                
                $statusLine += "$icon$shortName "
            }
            
            Write-Host "`r$statusLine" -NoNewline
        }
    }
    
    Write-Host "`r  ⏰ Deployment timed out after $TimeoutMinutes minutes              "
    return $false
}

function Get-ScenarioConfig {
    param(
        [Parameter(Mandatory)]
        [string]$ScenarioPath
    )
    
    $configFile = Join-Path $ScenarioPath "config.json"
    
    if (Test-Path $configFile) {
        return Get-Content $configFile | ConvertFrom-Json
    }
    
    # Default config
    return @{
        resourceGroupName = ""
        location = "eastus2"
        deploymentTimestamp = ""
        status = "not-deployed"
    }
}

function Save-ScenarioConfig {
    param(
        [Parameter(Mandatory)]
        [string]$ScenarioPath,
        
        [Parameter(Mandatory)]
        [object]$Config
    )
    
    $configFile = Join-Path $ScenarioPath "config.json"
    $Config | ConvertTo-Json -Depth 10 | Set-Content $configFile
    Write-Status "Configuration saved to $configFile"
}

function Test-ResourceExists {
    param(
        [Parameter(Mandatory)]
        [string]$ResourceId
    )
    
    $result = az resource show --ids $ResourceId 2>$null
    return $null -ne $result
}

function Get-RandomSuffix {
    param([int]$Length = 6)
    
    $chars = "abcdefghijklmnopqrstuvwxyz0123456789"
    $suffix = ""
    for ($i = 0; $i -lt $Length; $i++) {
        $suffix += $chars[(Get-Random -Maximum $chars.Length)]
    }
    return $suffix
}

# Export functions only when loaded as a module
if ($MyInvocation.Line -match 'Import-Module') {
    Export-ModuleMember -Function @(
        'Write-Status',
        'Test-AzureLogin',
        'Get-OrCreateResourceGroup',
        'Deploy-BicepTemplate',
        'Wait-ForResourceHealth',
        'Get-ScenarioConfig',
        'Save-ScenarioConfig',
        'Test-ResourceExists',
        'Get-RandomSuffix'
    )
}
