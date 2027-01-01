// ============================================================
// CodeLens on Azure Container Apps
// ============================================================
// Deployed by .github/workflows/deploy-azure.yml on every push to
// master. The shared environment, the storage account and the
// deployment identity are created once by deploy/azure/setup.sh;
// this template owns the container app and the blob container its
// database snapshots are kept in.
//
// Cost model: the app scales to zero replicas when nobody has used
// it for a while and is billed nothing while it is at zero. The
// next visit starts it again. In an express environment that takes
// a few seconds and the app goes back to sleep after about five
// idle minutes; a standard environment needs about half a minute
// and waits idleShutdownSeconds.
// ============================================================

@description('Container image to run, for example ghcr.io/owner/codelens:<commit sha>.')
param image string

@description('Name of the existing Container Apps environment.')
param environmentName string

@description('Region of that environment; the app must be in the same one.')
param location string = resourceGroup().location

@description('Name of the container app; also the first label of its public hostname.')
param appName string = 'codelens'

@description('Mode of that environment. Express wakes apps faster and accepts fewer settings.')
param environmentMode string = 'WorkloadProfiles'

@description('Storage account that holds the database snapshots, created by setup.sh.')
param storageAccountName string

@description('Blob container for the snapshots; created here.')
param snapshotContainer string = 'codelens-data'

@description('When the signed URL the app reads and writes its snapshots with expires. Every deploy issues a new one.')
param snapshotAccessUntil string = dateTimeAdd(utcNow('yyyy-MM-ddTHH:mm:ssZ'), 'P3Y', 'yyyy-MM-ddTHH:mm:ssZ')

@description('Seconds without a request before the app scales to zero. An express environment decides this itself.')
@minValue(300)
param idleShutdownSeconds int = 1800

@description('Tags the subscription\'s policies require, set by setup.sh as the AZURE_TAGS repository variable.')
param tags object = {}

@secure()
param jwtSecret string

@secure()
@description('Encrypts stored GitHub tokens. Changing it requires reconnecting GitHub accounts.')
param tokenEncryptionKey string

@description('Optional GitHub OAuth app. Callback: <app URL>/api/v1/auth/github/callback')
param githubClientId string = ''

@secure()
param githubClientSecret string = ''

@allowed([
  'demo'
  'gemini'
])
param aiProvider string = 'demo'

@secure()
param geminiApiKey string = ''

param geminiModel string = ''

@description('Optional read-only GitHub token for the live example: GitHub serves Actions logs only to authenticated requests.')
@secure()
param githubSyncToken string = ''

resource environment 'Microsoft.App/managedEnvironments@2025-01-01' existing = {
  name: environmentName
}

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: storageAccountName

  resource blobs 'blobServices' existing = {
    name: 'default'

    resource snapshots 'containers' = {
      name: snapshotContainer
      properties: {
        publicAccess: 'None'
      }
    }
  }
}

// Opens this one container to the app, for reading and replacing blobs in it.
var snapshotAccess = storage.listServiceSas('2023-05-01', {
  canonicalizedResource: '/blob/${storageAccountName}/${snapshotContainer}'
  signedResource: 'c'
  signedPermission: 'rcw'
  signedProtocol: 'https'
  signedExpiry: snapshotAccessUntil
  keyToSign: 'key1'
}).serviceSasToken

var express = toLower(environmentMode) == 'express'

// Known before the app exists, so APP_ORIGIN is right on the first deploy.
var origin = 'https://${appName}.${environment.properties.defaultDomain}'
var githubOAuth = !empty(githubClientId) && !empty(githubClientSecret)
var gemini = aiProvider == 'gemini'

var secrets = concat(
  [
    { name: 'jwt-secret', value: jwtSecret }
    { name: 'token-encryption-key', value: tokenEncryptionKey }
    {
      name: 'snapshot-url'
      value: '${storage.properties.primaryEndpoints.blob}${snapshotContainer}?${snapshotAccess}'
    }
  ],
  githubOAuth ? [{ name: 'github-client-secret', value: githubClientSecret }] : [],
  gemini ? [{ name: 'gemini-api-key', value: geminiApiKey }] : [],
  !empty(githubSyncToken) ? [{ name: 'github-sync-token', value: githubSyncToken }] : []
)

var settings = concat(
  [
    { name: 'NODE_ENV', value: 'production' }
    { name: 'PORT', value: '4000' }
    { name: 'APP_ORIGIN', value: origin }
    // Local disk, which is empty on every start. persist-sqlite.sh restores the
    // database from Blob Storage and snapshots it back.
    { name: 'DATABASE_URL', value: '/data/codelens.db' }
    { name: 'PERSIST_URL', secretRef: 'snapshot-url' }
    { name: 'JWT_SECRET', secretRef: 'jwt-secret' }
    { name: 'TOKEN_ENCRYPTION_KEY', secretRef: 'token-encryption-key' }
    { name: 'AI_PROVIDER', value: aiProvider }
    { name: 'SEED_DEMO', value: 'true' }
  ],
  githubOAuth
    ? [
        { name: 'GITHUB_CLIENT_ID', value: githubClientId }
        { name: 'GITHUB_CLIENT_SECRET', secretRef: 'github-client-secret' }
      ]
    : [],
  gemini
    ? [
        { name: 'GEMINI_API_KEY', secretRef: 'gemini-api-key' }
        { name: 'GEMINI_MODEL', value: geminiModel }
      ]
    : [],
  !empty(githubSyncToken) ? [{ name: 'GITHUB_SYNC_TOKEN', secretRef: 'github-sync-token' }] : []
)

resource app 'Microsoft.App/containerApps@2025-01-01' = {
  name: appName
  location: location
  tags: union(tags, { project: 'codelens' })
  dependsOn: [
    storage::blobs::snapshots
  ]
  properties: {
    environmentId: environment.id
    // A standard environment's only profile: per-second billing, scale to zero.
    ...(express ? {} : { workloadProfileName: 'Consumption' })
    configuration: {
      activeRevisionsMode: 'Single'
      ...(express ? {} : { maxInactiveRevisions: 3 })
      ingress: {
        external: true
        targetPort: 4000
        transport: 'auto'
        allowInsecure: false
      }
      secrets: secrets
    }
    template: {
      containers: [
        {
          name: 'codelens'
          image: image
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
          env: settings
          probes: [
            {
              // The server listens once the database is restored and the demo
              // is seeded. Looking every second lets a waiting visitor in as
              // soon as it does; these are the values Azure uses by default.
              type: 'Startup'
              tcpSocket: {
                port: 4000
              }
              initialDelaySeconds: 1
              periodSeconds: 1
              timeoutSeconds: 3
              failureThreshold: 240
            }
            {
              type: 'Readiness'
              httpGet: {
                path: '/health'
                port: 4000
              }
              periodSeconds: 2
              timeoutSeconds: 5
              failureThreshold: 5
            }
            {
              type: 'Liveness'
              httpGet: {
                path: '/health'
                port: 4000
              }
              periodSeconds: 30
              timeoutSeconds: 5
              failureThreshold: 3
            }
          ]
        }
      ]
      scale: {
        // One replica at most: SQLite has a single writer.
        minReplicas: 0
        maxReplicas: 1
        ...(express ? {} : { cooldownPeriod: idleShutdownSeconds, pollingInterval: 30 })
        rules: [
          {
            name: 'http'
            http: {
              metadata: {
                concurrentRequests: '50'
              }
            }
          }
        ]
      }
    }
  }
}

output url string = origin
output latestRevision string = app.properties.latestRevisionName
