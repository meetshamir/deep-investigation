// Scenario 1: E-Commerce Cascade - Main Bicep Template
// Deploys: Container Apps + CosmosDB + Redis + ACR + Monitoring

targetScope = 'resourceGroup'

@description('Location for all resources')
param location string = 'westus'

@description('Unique suffix for resource names')
param suffix string = uniqueString(resourceGroup().id)

@description('API container image (full path)')
param apiImage string = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'

@description('Web container image (full path)')
param webImage string = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'

@description('ACR login server (optional, for ACR images)')
param acrLoginServer string = ''

@description('ACR username (optional)')
@secure()
param acrUsername string = ''

@description('ACR password (optional)')
@secure()
param acrPassword string = ''

// Resource naming
var baseName = 'sredi1'
var containerAppsEnvName = '${baseName}-env-${suffix}'
var webAppName = '${baseName}-web-${suffix}'
var apiAppName = '${baseName}-api-${suffix}'
var cosmosAccountName = '${baseName}cosmos${suffix}'
var redisName = '${baseName}-redis-${suffix}'
var logAnalyticsName = '${baseName}-logs-${suffix}'
var appInsightsName = '${baseName}-ai-${suffix}'
var acrName = '${baseName}acr${suffix}'

// Generate a deterministic GUID for the role assignment
var roleAssignmentName = guid(resourceGroup().id, apiAppName, 'cosmos-data-contributor')

// Deploy monitoring first
module monitoring 'modules/monitoring.bicep' = {
  name: 'monitoring-deployment'
  params: {
    location: location
    logAnalyticsName: logAnalyticsName
    appInsightsName: appInsightsName
  }
}

// Deploy ACR
module acr 'modules/acr.bicep' = {
  name: 'acr-deployment'
  params: {
    location: location
    acrName: acrName
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

// Deploy CosmosDB
module cosmosdb 'modules/cosmosdb.bicep' = {
  name: 'cosmosdb-deployment'
  params: {
    location: location
    accountName: cosmosAccountName
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

// Deploy Redis
module redis 'modules/redis.bicep' = {
  name: 'redis-deployment'
  params: {
    location: location
    redisName: redisName
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

// Deploy Container Apps (with managed identity)
module containerApps 'modules/container-apps.bicep' = {
  name: 'container-apps-deployment'
  params: {
    location: location
    environmentName: containerAppsEnvName
    webAppName: webAppName
    apiAppName: apiAppName
    logAnalyticsCustomerId: monitoring.outputs.logAnalyticsCustomerId
    logAnalyticsWorkspaceKey: monitoring.outputs.logAnalyticsWorkspaceKey
    appInsightsConnectionString: monitoring.outputs.appInsightsConnectionString
    cosmosEndpoint: cosmosdb.outputs.endpoint
    cosmosDatabaseName: cosmosdb.outputs.databaseName
    cosmosContainerName: cosmosdb.outputs.containerName
    redisHostName: redis.outputs.hostName
    redisKey: redis.outputs.primaryKey
    apiImage: apiImage
    webImage: webImage
    acrLoginServer: acrLoginServer
    acrUsername: acrUsername
    acrPassword: acrPassword
  }
}

// Assign CosmosDB Data Contributor role to API App managed identity
module cosmosRbac 'modules/cosmosdb-rbac.bicep' = {
  name: 'cosmosdb-rbac-deployment'
  params: {
    cosmosAccountName: cosmosAccountName
    principalId: containerApps.outputs.apiAppPrincipalId
    roleAssignmentName: roleAssignmentName
  }
}

// Outputs
output resourceGroupName string = resourceGroup().name
output webAppUrl string = containerApps.outputs.webAppUrl
output apiAppUrl string = containerApps.outputs.apiAppUrl
output cosmosAccountName string = cosmosdb.outputs.accountName
output redisName string = redis.outputs.redisName
output logAnalyticsWorkspaceId string = monitoring.outputs.logAnalyticsWorkspaceId
output appInsightsName string = monitoring.outputs.appInsightsName
output containerAppsEnvName string = containerApps.outputs.environmentName
output acrName string = acr.outputs.acrName
output acrLoginServer string = acr.outputs.acrLoginServer
