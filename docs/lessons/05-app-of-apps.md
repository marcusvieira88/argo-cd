# Lesson 5: App of Apps (bootstrapping a cluster)

Terraform creates exactly one Application: `root`. It points to `bootstrap/apps/`, which contains
more Applications:

```
root ──► projects   (wave -2) ──► AppProjects
     ├─► platform   (wave -1) ──► argocd (itself), traefik, sealed-secrets
     └─► appsets    (wave  0) ──► ApplicationSet ──► 6 apps
```

`argocd.argoproj.io/sync-wave` on the child Applications orders them (lower first).

## Exercise
1. `argocd app get root --show-operation`, then look at the tree in the UI.
2. Delete the platform app: `kubectl -n argocd delete application platform`. Root recreates it.
3. `make down && make up`: the entire cluster comes back from Git. This is disaster recovery.

## Argo CD manages itself
`platform/argocd/application.yaml` installs the same chart Terraform installed, with the same
`values.yaml`. Terraform has `ignore_changes = all`, so from now on an Argo CD upgrade is a PR that
changes `targetRevision`. Note `prune: false` there: never let a bad commit delete Argo CD.
