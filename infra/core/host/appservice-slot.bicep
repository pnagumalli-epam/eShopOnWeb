param appName string
param slotName string = 'staging'
param location string = resourceGroup().location
param tags object = {}

param appServicePlanId string

@allowed([
  'dotnet', 'dotnetcore', 'dotnet-isolated', 'node', 'python', 'java', 'powershell', 'custom'
])
param runtimeName string
param runtimeVersion string
param runtimeNameAndVersion string = '${toUpper(runtimeName)}|${runtimeVersion}'

param appSettings object = {}
param startupCommand string = ''
param appCommandLine string = ''
param linuxFxVersion string = runtimeNameAndVersion
param alwaysOn bool = true
param ftpsState string = 'FtpsOnly'

resource appService 'Microsoft.Web/sites@2022-03-01' existing = {
  name: appName
}

resource slot 'Microsoft.Web/sites/slots@2022-03-01' = {
  parent: appService
  name: slotName
  location: location
  tags: tags
  kind: 'app,linux'
  properties: {
    serverFarmId: appServicePlanId
    siteConfig: {
      linuxFxVersion: linuxFxVersion
      alwaysOn: alwaysOn
      ftpsState: ftpsState
      minTlsVersion: '1.2'
      appCommandLine: !empty(startupCommand) ? startupCommand : appCommandLine
    }
    httpsOnly: true
  }

  resource configAppSettings 'config' = {
    name: 'appsettings'
    properties: union(appSettings, {
      SCM_DO_BUILD_DURING_DEPLOYMENT: 'false'
      ENABLE_ORYX_BUILD: 'false'
    })
  }

  resource configLogs 'config' = {
    name: 'logs'
    properties: {
      applicationLogs: { fileSystem: { level: 'Verbose' } }
      detailedErrorMessages: { enabled: true }
      failedRequestsTracing: { enabled: true }
      httpLogs: { fileSystem: { enabled: true, retentionInDays: 1, retentionInMb: 35 } }
    }
    dependsOn: [
      configAppSettings
    ]
  }
}

output name string = slot.name
output uri string = 'https://${slot.properties.defaultHostName}'
