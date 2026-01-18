// CosmosDB RBAC role assignment module

@description('CosmosDB account name')
param cosmosAccountName string

@description('Principal ID to grant access')
param principalId string

@description('Role assignment name (GUID)')
param roleAssignmentName string

// CosmosDB Data Contributor role ID
var cosmosDbDataContributorRoleId = '00000000-0000-0000-0000-000000000002'

resource cosmosAccount 'Microsoft.DocumentDB/databaseAccounts@2023-11-15' existing = {
  name: cosmosAccountName
}

resource cosmosRoleAssignment 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2023-11-15' = {
  name: roleAssignmentName
  parent: cosmosAccount
  properties: {
    roleDefinitionId: '${cosmosAccount.id}/sqlRoleDefinitions/${cosmosDbDataContributorRoleId}'
    principalId: principalId
    scope: cosmosAccount.id
  }
}
