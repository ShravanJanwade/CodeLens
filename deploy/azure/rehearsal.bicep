// ============================================================
// A throwaway environment to rehearse the express switch on
// ============================================================
// An express environment with a copy of each app in it, next to
// the real one. A student subscription can have one standard
// environment, and the real one is it; express ones do not count.
//
// Created and removed by express.sh. The copies sleep at zero
// replicas, so the whole thing costs nothing that shows on a bill.
// ============================================================

param name string
param location string
param tags object = {}

@description('What the real apps run, as express.sh reads it from Azure: name, port, image, cpu, memory, env and probes.')
param apps array

module environment 'environment.bicep' = {
  name: '${name}-environment'
  params: {
    name: name
    location: location
    tags: tags
    mode: 'Express'
  }
}

resource copies 'Microsoft.App/containerApps@2025-01-01' = [
  for app in apps: {
    name: 'rehearsal-${app.name}'
    location: location
    tags: tags
    properties: {
      environmentId: environment.outputs.id
      configuration: {
        activeRevisionsMode: 'Single'
        ingress: {
          external: true
          targetPort: app.port
          transport: 'auto'
          allowInsecure: false
        }
      }
      template: {
        containers: [
          {
            name: app.name
            image: app.image
            resources: {
              cpu: json(app.cpu)
              memory: app.memory
            }
            env: app.env
            probes: app.probes
          }
        ]
        scale: {
          minReplicas: 0
          maxReplicas: 1
        }
      }
    }
  }
]
