// Container Apps module

@description('Location for resources')
param location string

@description('Container Apps Environment name')
param environmentName string

@description('Web app name')
param webAppName string

@description('API app name')
param apiAppName string

@description('Log Analytics Workspace Customer ID')
param logAnalyticsCustomerId string

@description('Log Analytics Workspace Key')
@secure()
param logAnalyticsWorkspaceKey string

@description('Application Insights connection string')
param appInsightsConnectionString string

@description('CosmosDB endpoint')
param cosmosEndpoint string

@description('CosmosDB database name')
param cosmosDatabaseName string

@description('CosmosDB container name')
param cosmosContainerName string

@description('Redis hostname')
param redisHostName string

@description('Redis key')
@secure()
param redisKey string

@description('API container image')
param apiImage string = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'

@description('Web container image')
param webImage string = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'

@description('ACR login server')
param acrLoginServer string = ''

@description('ACR username')
@secure()
param acrUsername string = ''

@description('ACR password')
@secure()
param acrPassword string = ''

// Build secrets array conditionally
var baseSecrets = [
  {
    name: 'redis-key'
    value: redisKey
  }
]

var acrSecrets = !empty(acrPassword) ? [
  {
    name: 'acr-password'
    value: acrPassword
  }
] : []

var allSecrets = concat(baseSecrets, acrSecrets)

// Build registries array conditionally
var registries = !empty(acrLoginServer) ? [
  {
    server: acrLoginServer
    username: acrUsername
    passwordSecretRef: 'acr-password'
  }
] : []

// Container Apps Environment
resource containerAppsEnv 'Microsoft.App/managedEnvironments@2023-05-01' = {
  name: environmentName
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalyticsCustomerId
        sharedKey: logAnalyticsWorkspaceKey
      }
    }
  }
}

// API Container App with Managed Identity
resource apiApp 'Microsoft.App/containerApps@2023-05-01' = {
  name: apiAppName
  location: location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    managedEnvironmentId: containerAppsEnv.id
    configuration: {
      secrets: allSecrets
      registries: !empty(registries) ? registries : null
      ingress: {
        external: true
        targetPort: 3000
        transport: 'http'
      }
    }
    template: {
      containers: [
        {
          name: 'api'
          image: apiImage
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
          env: [
            {
              name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
              value: appInsightsConnectionString
            }
            {
              name: 'COSMOS_ENDPOINT'
              value: cosmosEndpoint
            }
            {
              name: 'COSMOS_DATABASE'
              value: cosmosDatabaseName
            }
            {
              name: 'COSMOS_CONTAINER'
              value: cosmosContainerName
            }
            {
              name: 'REDIS_HOST'
              value: redisHostName
            }
            {
              name: 'REDIS_KEY'
              secretRef: 'redis-key'
            }
            {
              name: 'PORT'
              value: '3000'
            }
            {
              name: 'USE_MANAGED_IDENTITY'
              value: 'true'
            }
          ]
        }
      ]
      scale: {
        minReplicas: 1
        maxReplicas: 3
      }
    }
  }
}

// Web Container App
resource webApp 'Microsoft.App/containerApps@2023-05-01' = {
  name: webAppName
  location: location
  properties: {
    managedEnvironmentId: containerAppsEnv.id
    configuration: {
      secrets: !empty(acrSecrets) ? acrSecrets : null
      registries: !empty(registries) ? registries : null
      ingress: {
        external: true
        targetPort: 3000
        transport: 'http'
      }
    }
    template: {
      containers: [
        {
          name: 'web'
          image: webImage
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
          env: [
            {
              name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
              value: appInsightsConnectionString
            }
            {
              name: 'API_URL'
              value: 'https://${apiAppName}.${containerAppsEnv.properties.defaultDomain}'
            }
            {
              name: 'PORT'
              value: '3000'
            }
          ]
        }
      ]
      scale: {
        minReplicas: 1
        maxReplicas: 3
      }
    }
  }
  dependsOn: [apiApp]
}

// Outputs
output environmentName string = containerAppsEnv.name
output environmentId string = containerAppsEnv.id
output webAppUrl string = 'https://${webApp.properties.configuration.ingress.fqdn}'
output apiAppUrl string = 'https://${apiApp.properties.configuration.ingress.fqdn}'
output apiAppPrincipalId string = apiApp.identity.principalId
