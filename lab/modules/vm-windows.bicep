// A small Windows VM with the Azure Monitor Agent, linked to the lab DCR.
// C: is small (30 GB) and there is a larger, empty data disk (E:).
// That makes the "_Total" trap visible: C: can fill up while _Total still looks fine.

@description('Azure region.')
param location string

@description('Tags added to every resource.')
param tags object

@description('Subnet for the VM.')
param subnetId string

@description('Name of the VM.')
param vmName string = 'vm-win'

param adminUsername string

@secure()
param adminPassword string

param vmSize string

@description('Resource ID of the data collection rule.')
param dataCollectionRuleId string

param shutdownTime string
param shutdownTimeZone string

resource nic 'Microsoft.Network/networkInterfaces@2023-11-01' = {
  name: 'nic-${vmName}'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: subnetId
          }
          privateIPAllocationMethod: 'Dynamic'
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-03-01' = {
  name: vmName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'   // the agent uses this identity
  }
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    osProfile: {
      computerName: vmName
      adminUsername: adminUsername
      adminPassword: adminPassword
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-azure-edition-smalldisk'   // 30 GB C: drive
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
      dataDisks: [
        {
          lun: 0
          name: '${vmName}-data'
          createOption: 'Empty'
          diskSizeGB: 128
          managedDisk: {
            storageAccountType: 'Standard_LRS'
          }
        }
      ]
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

// Format the empty data disk as E: so it counts in _Total.
resource initDataDisk 'Microsoft.Compute/virtualMachines/runCommands@2024-03-01' = {
  parent: vm
  name: 'init-data-disk'
  location: location
  properties: {
    source: {
      script: 'Get-Disk | Where-Object PartitionStyle -eq "RAW" | Initialize-Disk -PartitionStyle GPT -PassThru | New-Partition -DriveLetter E -UseMaximumSize | Format-Volume -FileSystem NTFS -NewFileSystemLabel data -Confirm:$false'
    }
  }
}

// Turn on the Windows logs the agent needs to find a cause without logging in:
// the Task Scheduler log (off by default) and process-creation auditing with the
// command line. The DCR then sends these events to the workspace.
resource enableAuditLogs 'Microsoft.Compute/virtualMachines/runCommands@2024-03-01' = {
  parent: vm
  name: 'enable-audit-logs'
  location: location
  properties: {
    source: {
      script: 'wevtutil sl Microsoft-Windows-TaskScheduler/Operational /e:true; auditpol /set /subcategory:"Process Creation" /success:enable; auditpol /set /subcategory:"Other Object Access Events" /success:enable; reg add HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Policies\\System\\Audit /v ProcessCreationIncludeCmdLine_Enabled /t REG_DWORD /d 1 /f'
    }
  }
  dependsOn: [
    initDataDisk
  ]
}

// The Azure Monitor Agent.
resource ama 'Microsoft.Compute/virtualMachines/extensions@2024-03-01' = {
  parent: vm
  name: 'AzureMonitorWindowsAgent'
  location: location
  properties: {
    publisher: 'Microsoft.Azure.Monitor'
    type: 'AzureMonitorWindowsAgent'
    typeHandlerVersion: '1.0'
    autoUpgradeMinorVersion: true
    enableAutomaticUpgrade: true
  }
  dependsOn: [
    initDataDisk
    enableAuditLogs
  ]
}

// Link the VM to the DCR: this tells the agent what to collect.
resource dcrAssociation 'Microsoft.Insights/dataCollectionRuleAssociations@2023-03-11' = {
  name: 'dcra-${vmName}'
  scope: vm
  properties: {
    dataCollectionRuleId: dataCollectionRuleId
  }
}

// Shut down every evening so a forgotten lab doesn't cost money all night.
resource shutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = {
  name: 'shutdown-computevm-${vmName}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: {
      time: shutdownTime
    }
    timeZoneId: shutdownTimeZone
    targetResourceId: vm.id
  }
}

output vmName string = vm.name
output vmId string = vm.id
