# Lesson 1: What Argo CD is

**GitOps** in one sentence: the desired state of the cluster lives in Git, and an agent inside
the cluster keeps pulling it and making the cluster match.

| Push (classic CI/CD) | Pull (GitOps / Argo CD) |
|---|---|
| CI runs `kubectl apply` / `helm upgrade` | Argo CD in the cluster pulls Git |
| CI needs cluster credentials | Cluster credentials never leave the cluster |
| Manual changes go unnoticed | Drift is detected and can be reverted |
| Rollback = re-run an old pipeline | Rollback = `git revert` |

## The components (look at them)

```bash
kubectl -n argocd get deploy,sts
```

| Component | Job |
|---|---|
| `argocd-server` | UI, API, CLI endpoint, SSO login |
| `argocd-repo-server` | Clones Git, renders Kustomize/Helm into plain manifests (stateless, scale it out) |
| `argocd-application-controller` | Compares desired vs live state, syncs, computes health (StatefulSet, can be sharded) |
| `argocd-applicationset-controller` | Generates Applications from templates |
| `argocd-dex-server` | SSO broker (GitHub, LDAP, SAML, OIDC...) |
| `argocd-redis` | Cache only, no persistent state |
| `argocd-notifications-controller` | Sends Slack/webhook/email on events |

Everything Argo CD knows is stored as Kubernetes objects: `Application`, `AppProject`,
`ApplicationSet` (CRDs) plus ConfigMaps/Secrets (`argocd-cm`, `argocd-rbac-cm`, ...).

## Two statuses you must not confuse

- **Sync status**: does the live state match Git? `Synced` / `OutOfSync`.
- **Health status**: is it working? `Healthy` / `Progressing` / `Degraded` / `Missing`.

An app can be `Synced` and `Degraded` (Git is applied but the pod crashes).

## Exercise

```bash
make up && make login
argocd app list
kubectl -n argocd get applications
```
Open https://localhost:8080, click `root`, and follow the tree down to a Pod.
