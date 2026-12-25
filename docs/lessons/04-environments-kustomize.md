# Lesson 4: Environments and promotion with Kustomize

```
apps/api/base/              common Deployment, Service, hook
apps/api/overlays/dev/      namespace dev, 1 replica, message "DEV"
apps/api/overlays/prod/     namespace prod, 2 replicas, PDB, stricter limits
```

Render locally exactly what Argo CD will apply:
```bash
kubectl kustomize apps/api/overlays/prod
```

## Exercise: promote a new version
1. In `apps/api/overlays/dev/kustomization.yaml` change `newTag: 7.1.0` to `7.0.0`, PR, merge.
2. Watch `api-dev` roll out (`http://dev.localhost:8000` shows the version).
3. Happy? Same change in `overlays/prod`, PR, merge, then **Sync** `api-prod` (manual in this lab).
4. Rollback = `git revert` of the commit.

**Production notes**
- One folder per environment on the same branch ("environment per folder") beats one branch per environment: no merge conflicts, easy diff between envs.
- Image bumps usually come from CI opening a PR (or Argo CD Image Updater writing back to Git).
- Never use `latest`: Argo CD can't see a change if the tag string doesn't change.
