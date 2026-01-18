// Event Grid Subscription module (created after Function App)

@description('Storage Account name')
param storageAccountName string

@description('Function App name')
param functionAppName string

@description('Function App resource ID')
param functionAppId string

// Reference existing resources
resource storageAccount 'Microsoft.Storage/storageAccounts@2023-01-01' existing = {
  name: storageAccountName
}

resource eventGridSystemTopic 'Microsoft.EventGrid/systemTopics@2023-12-15-preview' existing = {
  name: '${storageAccountName}-topic'
}

// Event Grid Subscription to Function App
// Note: NO dead-letter destination configured - events disappear on failure (intentional for demo)
resource eventGridSubscription 'Microsoft.EventGrid/systemTopics/eventSubscriptions@2023-12-15-preview' = {
  parent: eventGridSystemTopic
  name: 'blob-created-subscription'
  properties: {
    destination: {
      endpointType: 'AzureFunction'
      properties: {
        resourceId: '${functionAppId}/functions/ProcessBlob'
        maxEventsPerBatch: 1
        preferredBatchSizeInKilobytes: 64
      }
    }
    filter: {
      includedEventTypes: [
        'Microsoft.Storage.BlobCreated'
      ]
      subjectBeginsWith: '/blobServices/default/containers/uploads/'
    }
    eventDeliverySchema: 'EventGridSchema'
    retryPolicy: {
      maxDeliveryAttempts: 3 // Low retry count - events fail fast
      eventTimeToLiveInMinutes: 5 // Short TTL
    }
    // NO deadLetterDestination - this is intentional for the demo!
    // Events that fail delivery will be lost silently.
  }
}

output eventGridSubscriptionName string = eventGridSubscription.name
