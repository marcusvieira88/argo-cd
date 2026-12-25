# Lesson 10: Production checklist

## Installation
- [ ] HA install: `redis-ha.enabled: true`, `controller.replicas` ≥ 2 (sharding), `server.replicas` ≥ 2, `repoServer.replicas` ≥ 2 (+ autoscaling), PDBs.
- [ ] Pin the chart version and upgrade by PR (one minor version at a time, read the upgrade notes).
- [ ] Resource requests/limits for every component; the repo-server and controller grow with the number of apps.
- [ ] Argo CD manages itself; Terraform only bootstraps.

## Access
- [ ] SSO (OIDC) with group-based RBAC, `admin.enabled: false`.
- [ ] One AppProject per team, least privilege (repos, namespaces, cluster kinds).
- [ ] Repo credentials via GitHub App or deploy keys (read-only), stored as Secrets, not in Git.
- [ ] Argo CD UI not public, or behind SSO + network restrictions.

## Delivery
- [ ] Everything declarative; no `argocd app create` in prod.
- [ ] Config repo separate from application code (CI builds the image, then opens a PR in the config repo).
- [ ] Immutable image tags (or digests), never `latest`.
- [ ] Git webhook to Argo CD instead of polling every 3 minutes.
- [ ] Sync windows for freeze periods; `preserveResourcesOnDeletion` on ApplicationSets.
- [ ] Progressive delivery for critical services (Argo Rollouts: canary / blue-green with analysis).

## Operations
- [ ] Prometheus metrics (`argocd_app_info`, `argocd_app_sync_total`, `argocd_app_reconcile`) + alerts on OutOfSync/Degraded for too long.
- [ ] Notifications (Slack/Teams) on sync failed / health degraded.
- [ ] Backups: `argocd admin export > backup.yaml` (but Git + the bootstrap should be enough to rebuild).
- [ ] Multi-cluster decision: one central Argo CD managing many clusters (hub-and-spoke, simple view, single point of failure) vs. one Argo CD per cluster (isolated, more to operate).

## Notifications example
```yaml
# platform/argocd/values.yaml
notifications:
  secret:
    items:
      slack-token: <from a secret manager>
  notifiers:
    service.slack: |
      token: $slack-token
  subscriptions:
    - recipients: [slack:deployments]
      triggers: [on-sync-failed, on-health-degraded]
```

## Optional: Argo Rollouts
Install `argo-rollouts` (chart `argo/argo-rollouts`) as a platform app, replace the api
`Deployment` with a `Rollout`:
```yaml
strategy:
  canary:
    steps:
      - setWeight: 20
      - pause: {duration: 1m}
      - setWeight: 50
      - pause: {}         # wait for a human: kubectl argo rollouts promote api -n prod
```
