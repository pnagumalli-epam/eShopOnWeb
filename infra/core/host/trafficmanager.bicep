param name string
param tags object = {}

@description('Routing method: Performance, Priority, Weighted, Geographic')
@allowed(['Performance', 'Priority', 'Weighted', 'Geographic'])
param routingMethod string = 'Performance'

@description('DNS TTL in seconds')
param ttl int = 30

@description('Array of endpoints. Each item: { name, target, location, priority? }')
param endpoints array = []

resource trafficManager 'Microsoft.Network/trafficManagerProfiles@2022-04-01' = {
  name: name
  location: 'global'
  tags: tags
  properties: {
    profileStatus: 'Enabled'
    trafficRoutingMethod: routingMethod
    dnsConfig: {
      relativeName: name
      ttl: ttl
    }
    monitorConfig: {
      protocol: 'HTTP'
      port: 80
      path: '/'
      intervalInSeconds: 30
      timeoutInSeconds: 10
      toleratedNumberOfFailures: 3
    }
    endpoints: [for ep in endpoints: {
      name: ep.name
      type: 'Microsoft.Network/trafficManagerProfiles/externalEndpoints'
      properties: {
        target: ep.target
        endpointStatus: 'Enabled'
        endpointLocation: ep.location
      }
    }]
  }
}

output id string = trafficManager.id
output name string = trafficManager.name
output uri string = 'http://${trafficManager.properties.dnsConfig.fqdn}'
output fqdn string = trafficManager.properties.dnsConfig.fqdn
