// Scenario 3: AKS Midnight Crash - Main Bicep Template
// Deploys: AKS cluster with Container Insights + Monitoring

targetScope = 'resourceGroup'

@description('Location for all resources')
param location string = 'westus'

@description('Unique suffix for resource names')
param suffix string = uniqueString(resourceGroup().id)

// Resource naming
var baseName = 'sredi3'
var aksClusterName = '${baseName}-aks-${suffix}'
var logAnalyticsName = '${baseName}-logs-${suffix}'

// Deploy monitoring first
module monitoring 'modules/monitoring.bicep' = {
  name: 'monitoring-deployment'
  params: {
    location: location
    logAnalyticsName: logAnalyticsName
  }
}

// Deploy AKS cluster
module aks 'modules/aks.bicep' = {
  name: 'aks-deployment'
  params: {
    location: location
    clusterName: aksClusterName
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

// Outputs
output resourceGroupName string = resourceGroup().name
output aksClusterName string = aks.outputs.clusterName
output aksClusterFqdn string = aks.outputs.clusterFqdn
output logAnalyticsWorkspaceId string = monitoring.outputs.logAnalyticsWorkspaceId
output logAnalyticsWorkspaceName string = monitoring.outputs.logAnalyticsWorkspaceName
