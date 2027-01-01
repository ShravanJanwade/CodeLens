// ============================================================
// A throwaway environment to rehearse the express switch on
// ============================================================
// A standard environment like the real one, with one small app in
// it. Created and removed by express.sh. The app sleeps at zero
// replicas, so the whole thing costs nothing that shows on a bill.
// ============================================================

param name string
param location string
param tags object = {}

module environment 'environment.bicep' = {
  name: '${name}-environment'
  params: {
    name: name
    location: location
    tags: tags
    mode: 'WorkloadProfiles'
  }
}

resource app 'Microsoft.App/containerApps@2025-01-01' = {
  name: 'rehearsal'
  location: location
  tags: tags
  properties: {
    environmentId: environment.outputs.id
    workloadProfileName: 'Consumption'
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: true
        targetPort: 80
      }
    }
    template: {
      containers: [
        {
          name: 'rehearsal'
          image: 'mcr.microsoft.com/k8se/quickstart:latest'
          resources: {
            cpu: json('0.25')
            memory: '0.5Gi'
          }
        }
      ]
      scale: {
        minReplicas: 0
        maxReplicas: 1
      }
    }
  }
}
