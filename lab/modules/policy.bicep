// "Automated": a built-in Azure Policy initiative on the lab resource group.
// Every new Windows VM here gets the Azure Monitor Agent and is linked to the lab DCR,
// without anyone touching it.

@description('Azure region (needed for the policy identity).')
param location string

@description('Resource ID of the data collection rule new VMs are linked to.')
param dataCollectionRuleId string

// Built-in initiative: "Configure Windows machines to run Azure Monitor Agent
// and associate them to a Data Collection Rule"
var initiativeId = tenantResourceId('Microsoft.Authorization/policySetDefinitions', '9575b8b7-78ab-4281-b53b-d3c1ace2260b')

// Roles the policy needs to install the agent and create the DCR link
var roleIds = [
  '9980e02c-c2be-4d73-94e8-173b1dc7cf3c' // Virtual Machine Contributor
  '749f88d5-cbae-40b8-bcfc-e573ddc772fa' // Monitoring Contributor
  '92aaf0da-9dab-42b6-94a3-d43ce8d16293' // Log Analytics Contributor
]

resource assignment 'Microsoft.Authorization/policyAssignments@2024-04-01' = {
  name: 'monitor-lab-ama-dcr'
  location: location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    displayName: 'Lab: install the Azure Monitor Agent and link the lab DCR (Windows)'
    policyDefinitionId: initiativeId
    parameters: {
      DcrResourceId: {
        value: dataCollectionRuleId
      }
    }
  }
}

resource roles 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for roleId in roleIds: {
  name: guid(resourceGroup().id, assignment.id, roleId)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleId)
    principalId: assignment.identity.principalId
    principalType: 'ServicePrincipal'
  }
}]

output assignmentName string = assignment.name
