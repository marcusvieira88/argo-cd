# Lesson 3: Drift, self-heal and prune

`dev` apps have `automated: {prune: true, selfHeal: true}`; `prod` apps don't (see `appsets/team-apps.yaml`).

## Exercise 1: self-heal
```bash
kubectl -n dev scale deploy/api --replicas=5
kubectl -n dev get deploy api -w          # back to 1 within seconds
kubectl -n prod scale deploy/api --replicas=5
argocd app get api-prod                   # OutOfSync, but NOT reverted
argocd app diff api-prod
argocd app sync api-prod                  # you decide
```

## Exercise 2: prune
Delete `apps/web/base/ingress.yaml` from `kustomization.yaml`, push.
- `web-dev`: the Ingress is deleted automatically.
- `web-prod`: shows the Ingress as "requires pruning"; `argocd app sync web-prod --prune`.
Revert the commit afterwards.

## Exercise 3: things that legitimately change
An HPA changes `replicas`; a mutating webhook adds fields. Tell Argo to ignore them:
```yaml
spec:
  ignoreDifferences:
    - group: apps
      kind: Deployment
      jsonPointers: [/spec/replicas]
  syncPolicy:
    syncOptions: [RespectIgnoreDifferences=true]
```

**Production:** self-heal everywhere is fine *if* the only way to change things is Git.
Many teams keep prod on auto-sync too and gate changes with PR reviews instead of manual sync.
Both are valid; the point is that a human approval happens somewhere.
