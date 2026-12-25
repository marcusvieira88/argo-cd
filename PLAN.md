# Argo CD learning project: plan

**Goal:** learn how Argo CD works and how it is run in production, using a small, cheap, reproducible lab:
- a tiny Kubernetes cluster provisioned with **Terraform**
- **3 small services** deployed only through GitOps (no `kubectl apply` for apps)
- a step-by-step set of exercises covering the core concepts and production best practices

**Location:** `infra/argo/` (this folder becomes the root of https://github.com/marcusvieira88/argo-cd)

---

## 1. Architecture decisions

| Decision | Choice | Why |
|---|---|---|
| Cluster | **kind** (Kubernetes-in-Docker), 1 control-plane + 2 workers, created by Terraform (`tehcyx/kind` provider) | Free, runs on the laptop with Docker, but still Terraform-managed like real infra. Can be swapped for EKS/GKE later by changing only the `terraform/` module. |
| Argo CD install | **Helm chart** (`argo/argo-cd`) installed by Terraform (`helm` provider), pinned version | Bootstrap is the only thing not managed by Argo itself; after that, Argo manages itself (self-management pattern). |
| Manifests | **Kustomize** base + overlays (`dev`, `prod`) | Shows environment promotion, the most common prod pattern. |
| App structure | **App of Apps** + **ApplicationSet** | The two standard ways to scale Argo CD beyond a handful of apps. |
| Secrets | **Sealed Secrets** (Bitnami) | Secrets must never be committed in plain text; simplest option that runs locally. (Production note: External Secrets Operator + a cloud secret store.) |
| Git source | The public GitHub repo itself | Argo pulls from Git; it's the single source of truth. |

### The 3 demo services
1. **web**: `nginx` serving a static page, calls the API (shows Ingress + ConfigMap).
2. **api**: `stefanprodan/podinfo`, a small Go app built for k8s demos (health probes, metrics, version shown in the UI, which makes rollouts easy to see).
3. **cache**: `redis`, a stateful dependency (shows sync waves: cache before api).

Ingress via **Traefik** (deployed by Argo; ingress-nginx was retired in 2026) on `localhost` ports mapped by kind.

---

## 2. Repository layout

```
argo-cd/                         (= infra/argo)
├── README.md                    # how to run it + learning path
├── PLAN.md                      # this file
├── Makefile                     # up / down / password / port-forward shortcuts
├── terraform/
│   ├── versions.tf              # pinned providers (kind, helm, kubernetes)
│   ├── main.tf                  # kind cluster + Argo CD helm release
│   ├── argocd-values.yaml       # Argo CD config (resource limits, RBAC, repo settings)
│   ├── bootstrap.tf             # applies the single root Application
│   ├── variables.tf / outputs.tf
├── bootstrap/
│   └── root-app.yaml            # App of Apps entry point
├── projects/                    # AppProjects (platform, team-apps), RBAC boundaries
├── platform/                    # cluster add-ons managed by Argo
│   ├── argocd/                  # Argo CD managing itself
│   ├── traefik/
│   └── sealed-secrets/
├── apps/
│   ├── web/   {base, overlays/dev, overlays/prod}
│   ├── api/   {base, overlays/dev, overlays/prod}
│   └── cache/ {base, overlays/dev, overlays/prod}
├── appsets/
│   └── apps-appset.yaml         # ApplicationSet: generates app × env
└── docs/
    └── lessons/01..10-*.md      # exercises (see section 4)
```

---

## 3. Implementation phases

**Phase 0: Prerequisites**
- Install `terraform`, `kind`, `argocd` CLI, `kubeseal` (brew). `docker`, `kubectl`, `helm` are already installed.
- `git init` in `infra/argo`, set the remote to `marcusvieira88/argo-cd`.

**Phase 1: Infrastructure (Terraform)**
- kind cluster (3 nodes, ports 80/443 mapped, pinned k8s version).
- Argo CD via Helm with pinned chart version, resource requests/limits, `admin` used only to bootstrap.
- Terraform creates only the root Application, and Argo manages everything after that.
- Verify: `terraform apply` → `argocd login` → UI on `localhost:8080`.

**Phase 2: Services and GitOps structure**
- Kustomize base and overlays for web/api/cache (dev: 1 replica, prod: 2 replicas + PDB + stricter resources).
- AppProjects that restrict source repos, destination namespaces and allowed resource kinds.
- Root app → platform apps + ApplicationSet → 6 apps (3 services × 2 envs, namespaces `dev`/`prod`).

**Phase 3: Production patterns**
- Sync policies: automated + `prune` + `selfHeal` in dev, manual sync in prod.
- Sync waves and hooks (cache → api → web; a PreSync Job as an example "migration").
- Health checks, `ignoreDifferences`, `ServerSideApply`, `CreateNamespace`, retry/backoff.
- Sealed Secrets for the redis password.
- Notifications (Argo CD Notifications → webhook/Slack example, disabled by default).
- Optional: Argo Rollouts canary for `api`.

**Phase 4: Docs and lessons, then commit and push**
- README with quick start and teardown (`terraform destroy`).
- Lessons written as hands-on exercises.
- Commit and push to `main` on `marcusvieira88/argo-cd`.

---

## 4. Learning path (docs/lessons)

1. **What Argo CD is**: GitOps principles, components (api-server, repo-server, application-controller, redis, dex, applicationset-controller).
2. **First Application**: deploy `api` manually from the UI/CLI, read sync status vs. health status.
3. **Drift and self-heal**: `kubectl scale` by hand and watch Argo revert it, then do the same with prune.
4. **Environments with Kustomize**: dev vs prod overlays, promoting a version by PR.
5. **App of Apps**: one root app that bootstraps the whole cluster.
6. **ApplicationSets**: list/git generators, adding a 4th service by adding only a folder.
7. **SSO, projects and RBAC**: GitHub SSO through Dex (GitHub org teams become Argo CD groups), `argocd-rbac-cm` roles (admin, developer who can sync only `*-dev` apps, read-only default), AppProject roles, disabling the `admin` user. Production uses direct OIDC to the company IdP instead. Design and diagrams: README section 4.
8. **Sync waves, hooks, ordering**: dependencies and DB migrations.
9. **Secrets**: Sealed Secrets hands-on, External Secrets for cloud.
10. **Production checklist**: HA mode (`redis-ha`, multiple repo-servers, controller sharding), pinned versions, disabling admin user, SSO, resource limits, monitoring with Prometheus metrics, notifications, backup (`argocd admin export`), multi-cluster (hub-and-spoke vs. one Argo per cluster), repo structure (config repo separated from app code repo), image updates (Argo CD Image Updater / CI PR bumps), and why not to use `latest` tags.

---

## 5. Production best practices this project will demonstrate

- Git is the single source of truth: no manual `kubectl apply` for workloads.
- Pinned versions everywhere (chart, images, providers).
- Separate AppProjects per team/area with least privilege.
- Automated sync with self-heal where it's safe; gated (manual or PR-based) sync for prod.
- Secrets never stored in plain text in Git.
- Argo CD manages itself (upgrades through Git).
- Resource requests/limits, probes and PDBs on every workload.
- Declarative setup only (Applications/Projects as YAML, not created in the UI).

---

## 6. Decisions taken

1. **GitHub account:** pushed as `marcusvieira88` to the public repo `marcusvieira88/argo-cd`.
2. **Cluster:** local kind (free). A cloud cluster only needs a different `terraform/`.
3. **Argo Rollouts:** documented as an optional extra in lesson 10, not installed by default.
4. **SSO:** prepared but off by default. Lesson 7 walks through creating the GitHub org, teams and OAuth App.
