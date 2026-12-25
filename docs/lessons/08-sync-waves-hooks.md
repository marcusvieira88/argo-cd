# Lesson 8: Sync waves, hooks and ordering

Inside **one** Application Argo CD applies resources in phases and waves:

```
PreSync hooks → Sync (wave -1, 0, 1, ...) → PostSync hooks   (SyncFail on failure)
```
Each wave must be healthy before the next one starts.

In this lab:
- `apps/api/base/migrate-hook.yaml`: `PreSync` Job that waits for redis and writes a "schema version". If it fails, the new api version is not applied.
- `apps/web/base/ingress.yaml`: `sync-wave: "1"`, created after the Deployment/Service (wave 0).
- `bootstrap/apps/*`: waves order projects → platform → appsets.

## Exercise
1. Break the hook: change `cache` to `cache-wrong` in the Job command, push.
2. `api-dev` sync fails, the old pods keep running. `argocd app get api-dev` shows the failed hook.
3. Revert. Look at the hook deletion policy: `BeforeHookCreation,HookSucceeded`.

## Ordering *between* Applications
Waves don't order separate Applications (except children of an App of Apps). Here `api` doesn't
wait for `cache`; instead the app is built to tolerate it (readiness probe, the hook waits).
Designing services to start in any order is the production answer; cross-app ordering
(ApplicationSet progressive syncs) is for rollouts across environments/clusters.
