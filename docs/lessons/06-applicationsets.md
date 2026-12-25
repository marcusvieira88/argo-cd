# Lesson 6: ApplicationSets

`appsets/team-apps.yaml` uses a **matrix** generator:
- git directories `apps/*` → `web`, `api`, `cache`
- list → `dev`, `prod`

= 6 Applications. `templatePatch` adds auto-sync only when `env == dev`.

## Exercise: add a 4th service with zero Argo config
```bash
cp -r apps/web apps/docs
# rename "web" -> "docs" in apps/docs/** (names, labels, ingress host e.g. docs-dev.localhost)
git add apps/docs && git commit -m "add docs service" && git push
kubectl -n argocd get applications -w   # docs-dev and docs-prod appear
```

## Other generators worth knowing
| Generator | Use |
|---|---|
| `list` | fixed list |
| `clusters` | one app per registered cluster (multi-cluster) |
| `git` (directories/files) | one app per folder/config file |
| `pullRequest` | preview environment per open PR |
| `scmProvider` | one app per repo in a GitHub org |
| `matrix` / `merge` | combine generators |

**Safety:** `preserveResourcesOnDeletion: true` means deleting the ApplicationSet does not wipe
workloads. Deleting a folder by mistake would otherwise delete production.
