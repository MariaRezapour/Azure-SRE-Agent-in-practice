// Azure Monitor in Practice - lab
// Covers both sessions: "Azure Monitoring from Zero to Automated" and "KQL Without Fear".
// A Windows VM sends heartbeats, counters and events to a workspace, plus the Activity Log,
// alerts on low disk space and high CPU, and a Policy that onboards new VMs automatically.

targetScope = 'subscription'

@description('Azure region for all lab resources.')
param location string = 'swedencentral'

@description('Name of the resource group the lab lives in.')
param resourceGroupName string = 'rg-monitor-lab'

@description('Admin user name for the VM.')
param adminUsername string = 'labadmin'

@description('Admin password for the VM (12+ characters, upper, lower, number, symbol).')
@secure()
param adminPassword string

@description('VM size. D2s_v5 is widely available and has no CPU credits, so the CPU scenario behaves the same every time. Cheaper B-series sizes are often out of capacity or not allowed on Visual Studio subscriptions.')
param vmSize string = 'Standard_D2s_v5'

@description('Send the subscription Activity Log to the lab workspace. Set to false if your subscription already sends it somewhere you can query.')
param connectActivityLog bool = true

@description('Email address for the lab alerts. Leave empty to skip the alerts.')
param alertEmail string = ''

@description('Assign the Azure Policy that installs the agent on new VMs (needs Owner or User Access Administrator).')
param deployPolicy bool = true

@description('Time the VM shuts down every day (24h, HHmm).')
param shutdownTime string = '1900'

@description('Time zone for the daily shutdown.')
param shutdownTimeZone string = 'W. Europe Standard Time'

var tags = {
  lab: 'azure-monitor-in-practice'
}

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

module monitoring 'modules/monitoring.bicep' = {
  name: 'monitoring'
  scope: rg
  params: {
    location: location
    tags: tags
  }
}

module network 'modules/network.bicep' = {
  name: 'network'
  scope: rg
  params: {
    location: location
    tags: tags
  }
}

module vm 'modules/vm-windows.bicep' = {
  name: 'vm-windows'
  scope: rg
  params: {
    location: location
    tags: tags
    subnetId: network.outputs.vmSubnetId
    adminUsername: adminUsername
    adminPassword: adminPassword
    vmSize: vmSize
    dataCollectionRuleId: monitoring.outputs.dataCollectionRuleId
    shutdownTime: shutdownTime
    shutdownTimeZone: shutdownTimeZone
  }
}

module alerts 'modules/alerts.bicep' = if (!empty(alertEmail)) {
  name: 'alerts'
  scope: rg
  params: {
    location: location
    tags: tags
    workspaceId: monitoring.outputs.workspaceId
    vmId: vm.outputs.vmId
    alertEmail: alertEmail
  }
}

module policy 'modules/policy.bicep' = if (deployPolicy) {
  name: 'policy'
  scope: rg
  params: {
    location: location
    dataCollectionRuleId: monitoring.outputs.dataCollectionRuleId
  }
}

// The Activity Log belongs to the subscription, so its diagnostic setting is set here.
resource activityLog 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (connectActivityLog) {
  name: 'activity-log-to-lab-workspace'
  properties: {
    workspaceId: monitoring.outputs.workspaceId
    logs: [
      { category: 'Administrative', enabled: true }
      { category: 'Security', enabled: true }
      { category: 'ServiceHealth', enabled: true }
      { category: 'Alert', enabled: true }
      { category: 'Recommendation', enabled: true }
      { category: 'Policy', enabled: true }
      { category: 'Autoscale', enabled: true }
      { category: 'ResourceHealth', enabled: true }
    ]
  }
}

output workspaceName string = monitoring.outputs.workspaceName
output vmName string = vm.outputs.vmName
