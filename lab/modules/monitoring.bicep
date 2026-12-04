// The monitoring side of the lab: the workspace and the data collection rule (DCR).

@description('Azure region.')
param location string

@description('Tags added to every resource.')
param tags object

@description('Name of the Log Analytics workspace.')
param workspaceName string = 'law-monitor-lab'

@description('Name of the data collection rule.')
param dataCollectionRuleName string = 'dcr-monitor-lab'

resource law 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: workspaceName
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

// What the agent collects inside the VM, and where it sends it.
resource dcr 'Microsoft.Insights/dataCollectionRules@2023-03-11' = {
  name: dataCollectionRuleName
  location: location
  tags: tags
  kind: 'Windows'
  properties: {
    dataSources: {
      performanceCounters: [
        {
          name: 'perf-baseline'
          streams: [ 'Microsoft-Perf' ]
          samplingFrequencyInSeconds: 60
          counterSpecifiers: [
            '\\Processor Information(_Total)\\% Processor Time'
            '\\Memory\\Available Bytes'
            '\\Memory\\% Committed Bytes In Use'
            '\\LogicalDisk(*)\\% Free Space'   // (*) = every drive, plus _Total
            '\\LogicalDisk(*)\\Free Megabytes'
            '\\Process(*)\\% Processor Time'   // which process uses the CPU (per process, can exceed 100 on several cores)
          ]
        }
      ]
      windowsEventLogs: [
        {
          name: 'events-errors'
          streams: [ 'Microsoft-Event' ]
          xPathQueries: [
            'System!*[System[(Level=1 or Level=2 or Level=3)]]'
            'Application!*[System[(Level=1 or Level=2)]]'
            // Shutdown events: 1074 = who shut it down and why, 6006 = clean shutdown, 6008 = unexpected
            'System!*[System[(EventID=1074 or EventID=6006 or EventID=6008)]]'
          ]
        }
      ]
    }
    destinations: {
      logAnalytics: [
        {
          name: 'lab-workspace'
          workspaceResourceId: law.id
        }
      ]
    }
    dataFlows: [
      {
        streams: [ 'Microsoft-Perf', 'Microsoft-Event' ]
        destinations: [ 'lab-workspace' ]
      }
    ]
  }
}

output workspaceName string = law.name
output workspaceId string = law.id
output dataCollectionRuleId string = dcr.id
