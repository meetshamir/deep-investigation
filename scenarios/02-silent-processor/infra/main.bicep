// Scenario 2: Silent Processor - Main Bicep Template
// Deploys: Storage + Event Grid + Function App + SQL + Key Vault + Monitoring

targetScope = 'resourceGroup'

@description('Location for all resources')
param location string = 'westus'

@description('Unique suffix for resource names')
param suffix string = uniqueString(resourceGroup().id)

@description('Entra ID admin object ID for SQL Server')
param entraAdminObjectId string

@description('Entra ID admin login name for SQL Server')
param entraAdminLoginName string

// Resource naming
var baseName = 'sredi2'
var storageAccountName = '${baseName}${suffix}'
var functionAppName = '${baseName}-func-${suffix}'
var sqlServerName = '${baseName}-sql-${suffix}'
var keyVaultName = '${baseName}-kv-${suffix}'
var logAnalyticsName = '${baseName}-logs-${suffix}'
var appInsightsName = '${baseName}-ai-${suffix}'

// Deploy monitoring first (other resources depend on it)
module monitoring 'modules/monitoring.bicep' = {
  name: 'monitoring-deployment'
  params: {
    location: location
    logAnalyticsName: logAnalyticsName
    appInsightsName: appInsightsName
  }
}

// Deploy Key Vault
module keyVault 'modules/keyvault.bicep' = {
  name: 'keyvault-deployment'
  params: {
    location: location
    keyVaultName: keyVaultName
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

// Deploy SQL Database (with Entra-only authentication)
module sql 'modules/sql.bicep' = {
  name: 'sql-deployment'
  params: {
    location: location
    sqlServerName: sqlServerName
    keyVaultName: keyVault.outputs.keyVaultName
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
    entraAdminObjectId: entraAdminObjectId
    entraAdminLoginName: entraAdminLoginName
  }
}

// Deploy Storage and Event Grid
module storage 'modules/storage.bicep' = {
  name: 'storage-deployment'
  params: {
    location: location
    storageAccountName: storageAccountName
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

// Deploy Function App
module functionApp 'modules/function-app.bicep' = {
  name: 'functionapp-deployment'
  params: {
    location: location
    functionAppName: functionAppName
    storageAccountName: storage.outputs.storageAccountName
    storageAccountId: storage.outputs.storageAccountId
    appInsightsConnectionString: monitoring.outputs.appInsightsConnectionString
    appInsightsInstrumentationKey: monitoring.outputs.appInsightsInstrumentationKey
    keyVaultName: keyVault.outputs.keyVaultName
    sqlConnectionStringSecretUri: sql.outputs.connectionStringSecretUri
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

// Create Event Grid subscription (after Function App is ready)
module eventGridSubscription 'modules/eventgrid-subscription.bicep' = {
  name: 'eventgrid-subscription-deployment'
  params: {
    storageAccountName: storage.outputs.storageAccountName
    functionAppName: functionApp.outputs.functionAppName
    functionAppId: functionApp.outputs.functionAppId
  }
}

// Outputs for scripts
output resourceGroupName string = resourceGroup().name
output storageAccountName string = storage.outputs.storageAccountName
output functionAppName string = functionApp.outputs.functionAppName
output functionAppPrincipalId string = functionApp.outputs.functionAppPrincipalId
output sqlServerName string = sql.outputs.sqlServerName
output keyVaultName string = keyVault.outputs.keyVaultName
output logAnalyticsWorkspaceId string = monitoring.outputs.logAnalyticsWorkspaceId
output appInsightsName string = monitoring.outputs.appInsightsName
output uploadContainerName string = storage.outputs.uploadContainerName
