targetScope = 'subscription'

@minLength(1)
@maxLength(64)
@description('Name of the the environment which is used to generate a short unique hash used in all resources.')
param environmentName string

@minLength(1)
@description('Primary location for Web 1 and Public API resources')
param location string

@minLength(1)
@description('Secondary location for Web 2 (different region)')
param location2 string = 'southindia'

// Optional overrides for resource names
param resourceGroupName string = ''
param webServiceName string = ''
param web2ServiceName string = ''
param apiServiceName string = ''
param appServicePlanName string = ''
param appServicePlan2Name string = ''
param apiServicePlanName string = ''
param trafficManagerProfileName string = ''

var abbrs = loadJsonContent('./abbreviations.json')
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))
var tags = { 'azd-env-name': environmentName }

// Pre-compute resource names/URIs to avoid circular reference issues
var web1Name = !empty(webServiceName) ? webServiceName : '${abbrs.webSitesAppService}web1-${resourceToken}'
var web2Name = !empty(web2ServiceName) ? web2ServiceName : '${abbrs.webSitesAppService}web2-${resourceToken}'
var web1Uri  = 'https://${web1Name}.azurewebsites.net'
var web2Uri  = 'https://${web2Name}.azurewebsites.net'

// ---------------------------------------------------------------
// Resource Group
// ---------------------------------------------------------------
resource rg 'Microsoft.Resources/resourceGroups@2021-04-01' = {
  name: !empty(resourceGroupName) ? resourceGroupName : '${abbrs.resourcesResourceGroups}${environmentName}'
  location: location
  tags: tags
}

// ---------------------------------------------------------------
// App Service Plans
// ---------------------------------------------------------------

// Plan for Web 1 (primary region) – Standard S1 (required for deployment slots)
module appServicePlan './core/host/appserviceplan.bicep' = {
  name: 'appserviceplan-web1'
  scope: rg
  params: {
    name: !empty(appServicePlanName) ? appServicePlanName : '${abbrs.webServerFarms}web1-${resourceToken}'
    location: location
    tags: tags
    sku: { name: 'S1' }
  }
}

// Plan for Web 2 (secondary region) – Basic B1
module appServicePlan2 './core/host/appserviceplan.bicep' = {
  name: 'appserviceplan-web2'
  scope: rg
  params: {
    name: !empty(appServicePlan2Name) ? appServicePlan2Name : '${abbrs.webServerFarms}web2-${resourceToken}'
    location: location2
    tags: tags
    sku: { name: 'B1' }
  }
}

// Plan for Public API – Standard S1 (required for autoscale)
module apiServicePlan './core/host/appserviceplan.bicep' = {
  name: 'appserviceplan-api'
  scope: rg
  params: {
    name: !empty(apiServicePlanName) ? apiServicePlanName : '${abbrs.webServerFarms}api-${resourceToken}'
    location: location
    tags: tags
    sku: { name: 'S1' }
  }
}

// ---------------------------------------------------------------
// Public API App Service
// ---------------------------------------------------------------
module api './core/host/appservice.bicep' = {
  name: 'api'
  scope: rg
  params: {
    name: !empty(apiServiceName) ? apiServiceName : '${abbrs.webSitesAppService}api-${resourceToken}'
    location: location
    tags: union(tags, { 'azd-service-name': 'api' })
    appServicePlanId: apiServicePlan.outputs.id
    runtimeName: 'dotnetcore'
    runtimeVersion: '10.0'
    appSettings: {
      UseOnlyInMemoryDatabase: 'true'
      baseUrls__webBase: web1Uri
    }
    startupCommand: 'dotnet PublicApi.dll'
  }
}

// ---------------------------------------------------------------
// Web App 1 (primary region) – has deployment slot
// ---------------------------------------------------------------
module web './core/host/appservice.bicep' = {
  name: 'web1'
  scope: rg
  params: {
    name: web1Name
    location: location
    tags: union(tags, { 'azd-service-name': 'web' })
    appServicePlanId: appServicePlan.outputs.id
    runtimeName: 'dotnetcore'
    runtimeVersion: '10.0'
    appSettings: {
      UseOnlyInMemoryDatabase: 'true'
      ASPNETCORE_ENVIRONMENT: 'Development'
      baseUrls__apiBase: '${api.outputs.uri}/api/'
    }
    startupCommand: 'dotnet Web.dll'
  }
}

// Staging deployment slot for Web 1
module webStagingSlot './core/host/appservice-slot.bicep' = {
  name: 'web1-staging-slot'
  scope: rg
  params: {
    appName: web.outputs.name
    slotName: 'staging'
    location: location
    tags: tags
    appServicePlanId: appServicePlan.outputs.id
    runtimeName: 'dotnetcore'
    runtimeVersion: '10.0'
    appSettings: {
      UseOnlyInMemoryDatabase: 'true'
      baseUrls__apiBase: '${api.outputs.uri}/api/'
    }
    startupCommand: 'dotnet Web.dll'
  }
}

// ---------------------------------------------------------------
// Web App 2 (secondary region)
// ---------------------------------------------------------------
module web2 './core/host/appservice.bicep' = {
  name: 'web2'
  scope: rg
  params: {
    name: web2Name
    location: location2
    tags: union(tags, { 'azd-service-name': 'web2' })
    appServicePlanId: appServicePlan2.outputs.id
    runtimeName: 'dotnetcore'
    runtimeVersion: '10.0'
    appSettings: {
      UseOnlyInMemoryDatabase: 'true'
      ASPNETCORE_ENVIRONMENT: 'Development'
      baseUrls__apiBase: '${api.outputs.uri}/api/'
    }
    startupCommand: 'dotnet Web.dll'
  }
}

// ---------------------------------------------------------------
// Autoscale for Public API (scale on CPU > 70%)
// ---------------------------------------------------------------
module apiAutoscale './core/host/autoscale.bicep' = {
  name: 'api-autoscale'
  scope: rg
  params: {
    name: 'autoscale-api-${resourceToken}'
    location: location
    tags: tags
    targetResourceId: apiServicePlan.outputs.id
    minInstanceCount: 1
    maxInstanceCount: 5
    defaultInstanceCount: 1
  }
}

// ---------------------------------------------------------------
// Traffic Manager – routes to Web 1 and Web 2
// (hostname only – strip https:// prefix)
// ---------------------------------------------------------------
module trafficManager './core/host/trafficmanager.bicep' = {
  name: 'traffic-manager'
  scope: rg
  params: {
    name: !empty(trafficManagerProfileName) ? trafficManagerProfileName : 'tm-eshoponweb-${resourceToken}'
    tags: tags
    routingMethod: 'Performance'
    endpoints: [
      {
        name: 'web1-endpoint'
        target: replace(web1Uri, 'https://', '')
        location: location
      }
      {
        name: 'web2-endpoint'
        target: replace(web2Uri, 'https://', '')
        location: location2
      }
    ]
  }
}

// ---------------------------------------------------------------
// Outputs
// ---------------------------------------------------------------
output AZURE_LOCATION string = location
output AZURE_TENANT_ID string = tenant().tenantId
output WEB1_URL string = web.outputs.uri
output WEB2_URL string = web2.outputs.uri
output API_URL string = api.outputs.uri
output WEB1_STAGING_SLOT_URL string = webStagingSlot.outputs.uri
output TRAFFIC_MANAGER_URL string = trafficManager.outputs.uri
output TRAFFIC_MANAGER_FQDN string = trafficManager.outputs.fqdn
