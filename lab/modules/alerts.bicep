// Alerts for the lab: an email action group, log search alerts on the workspace, and a CPU metric alert.

@description('Azure region.')
param location string

@description('Tags added to every resource.')
param tags object

@description('Resource ID of the Log Analytics workspace.')
param workspaceId string

@description('Resource ID of the lab VM, for the CPU metric alert.')
param vmId string

@description('Email address that receives the alerts.')
param alertEmail string

@description('Also alert when a VM stops sending heartbeats. Off by default, because the lab VM shuts down every evening.')
param enableHeartbeatAlert bool = false

resource actionGroup 'Microsoft.Insights/actionGroups@2023-01-01' = {
  name: 'ag-monitor-lab'
  location: 'global'
  tags: tags
  properties: {
    groupShortName: 'monlab'
    enabled: true
    emailReceivers: [
      {
        name: 'lab-email'
        emailAddress: alertEmail
        useCommonAlertSchema: true
      }
    ]
  }
}

// One rule for every drive on every VM: per drive, not _Total.
resource diskAlert 'Microsoft.Insights/scheduledQueryRules@2022-06-15' = {
  name: 'alert-disk-low-any-drive'
  location: location
  tags: tags
  properties: {
    displayName: 'Disk below 10% free on any drive'
    severity: 2
    enabled: true
    scopes: [ workspaceId ]
    evaluationFrequency: 'PT15M'
    windowSize: 'PT15M'
    criteria: {
      allOf: [
        {
          query: 'Perf | where ObjectName == "LogicalDisk" and CounterName == "% Free Space" | where InstanceName != "_Total" and InstanceName !startswith "HarddiskVolume" | summarize FreePct = min(CounterValue) by Computer, InstanceName | where FreePct < 10'
          timeAggregation: 'Count'
          operator: 'GreaterThan'
          threshold: 0
          dimensions: [
            { name: 'Computer', operator: 'Include', values: [ '*' ] }
            { name: 'InstanceName', operator: 'Include', values: [ '*' ] }
          ]
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    actions: {
      actionGroups: [ actionGroup.id ]
    }
  }
}

// High CPU, from platform metrics: no agent needed. Used by the "Friday-evening change" scenario.
resource cpuAlert 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: 'alert-cpu-high'
  location: 'global'
  tags: tags
  properties: {
    description: 'Average CPU above 85% for 5 minutes'
    severity: 2
    enabled: true
    scopes: [ vmId ]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT5M'
    autoMitigate: true
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'cpu-over-85'
          metricName: 'Percentage CPU'
          metricNamespace: 'Microsoft.Compute/virtualMachines'
          operator: 'GreaterThan'
          threshold: 85
          timeAggregation: 'Average'
        }
      ]
    }
    actions: [
      { actionGroupId: actionGroup.id }
    ]
  }
}

// A VM that stops reporting, for any reason (also a shutdown from inside Windows).
resource heartbeatAlert 'Microsoft.Insights/scheduledQueryRules@2022-06-15' = {
  name: 'alert-vm-not-reporting'
  location: location
  tags: tags
  properties: {
    displayName: 'VM stopped sending heartbeats'
    severity: 1
    enabled: enableHeartbeatAlert
    scopes: [ workspaceId ]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT1H'
    criteria: {
      allOf: [
        {
          query: 'Heartbeat | summarize LastSeen = max(TimeGenerated) by Computer | where LastSeen < ago(10m)'
          timeAggregation: 'Count'
          operator: 'GreaterThan'
          threshold: 0
          dimensions: [
            { name: 'Computer', operator: 'Include', values: [ '*' ] }
          ]
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    actions: {
      actionGroups: [ actionGroup.id ]
    }
  }
}
