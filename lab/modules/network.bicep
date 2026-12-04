// The lab network: one VNet, one subnet for the VMs, one NSG. No public IPs.

@description('Azure region.')
param location string

@description('Tags added to every resource.')
param tags object

resource nsg 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: 'nsg-vms'
  location: location
  tags: tags
  properties: {
    securityRules: []   // no inbound rules: you connect with Run Command, not RDP
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: 'vnet-lab'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [ '10.10.0.0/16' ]
    }
    subnets: [
      {
        name: 'snet-vms'
        properties: {
          addressPrefix: '10.10.1.0/24'
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
    ]
  }
}

output vmSubnetId string = vnet.properties.subnets[0].id
