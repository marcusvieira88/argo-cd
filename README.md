# Argo CD learning lab

A small, reproducible lab for learning **Argo CD** and how it is run in production.
Terraform creates a local Kubernetes cluster (kind) and installs Argo CD. After that, everything
(platform add-ons, 3 demo services, SSO, RBAC) is delivered by **GitOps** from this repository.

> Plan and design decisions: [PLAN.md](PLAN.md). Lessons: [docs/lessons](docs/lessons).

---

## 1. Architecture

```mermaid
flowchart LR
    dev([You]) -->|git push / PR| gh[(GitHub repo<br/>marcusvieira88/argo-cd)]
    dev -->|terraform apply| tf[Terraform]

    subgraph laptop["Laptop (Docker)"]
      subgraph kind["kind cluster: 1 control-plane + 2 workers"]
        subgraph argocd["namespace: argocd"]
          srv[argocd-server<br/>UI + API]
          repo[repo-server<br/>renders Kustomize/Helm]
          ctrl[application-controller<br/>diff + sync]
          appset[applicationset-controller]
          dex[Dex<br/>SSO broker]
        end
        subgraph platform["platform add-ons"]
          ing[traefik<br/>ingress]
          ss[sealed-secrets]
        end
        subgraph envdev["namespace: dev"]
          w1[web] --> a1[api] --> c1[(cache: redis)]
        end
        subgraph envprod["namespace: prod"]
          w2[web] --> a2[api] --> c2[(cache: redis)]
        end
      end
    end

    tf -->|1. creates| kind
    tf -->|2. helm install + root app| argocd
    repo -->|pulls manifests| gh
    ctrl -->|applies| platform
    ctrl -->|applies| envdev
    ctrl -->|applies| envprod
    dex -->|OAuth| ghauth[GitHub OAuth]
```

Terraform does only **bootstrap**: the cluster, the Argo CD Helm release and one root Application.
Everything after that is in Git, including Argo CD's own configuration (Argo CD manages itself).

---

## 2. The GitOps loop

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer
    participant GH as GitHub
    participant RS as repo-server
    participant AC as application-controller
    participant K8s as Kubernetes API

    Dev->>GH: PR "api: bump image to 6.7.1" (merged)
    loop every 3 min (or webhook)
        AC->>RS: render desired state for each app
        RS->>GH: git fetch
        RS-->>AC: manifests (Kustomize output)
        AC->>K8s: read live state
        AC->>AC: diff desired vs live
    end
    alt OutOfSync and auto-sync (dev)
        AC->>K8s: apply in sync-wave order, prune removed objects
    else OutOfSync and manual sync (prod)
        Dev->>AC: Sync from UI/CLI (RBAC-checked)
        AC->>K8s: apply
    end
    Note over AC,K8s: selfHeal: a manual "kubectl edit" is reverted on the next loop
```

---

## 3. How the apps are organised (App of Apps + ApplicationSet)

```mermaid
flowchart TD
    root["root (Application)<br/>bootstrap/root-app.yaml<br/>created by Terraform"]
    root --> proj["projects/<br/>AppProjects: platform, team-apps"]
    root --> pf["platform apps"]
    root --> as["ApplicationSet<br/>appsets/apps-appset.yaml"]

    pf --> pa["argocd (self-managed)"]
    pf --> pi[traefik]
    pf --> ps[sealed-secrets]

    as -->|"generator: services x envs"| g1[web-dev]
    as --> g2[api-dev]
    as --> g3[cache-dev]
    as --> g4[web-prod]
    as --> g5[api-prod]
    as --> g6[cache-prod]
```

Adding a 4th service means adding a folder under `apps/`; the ApplicationSet generates its Applications.

### Environments with Kustomize

```mermaid
flowchart LR
    base["apps/api/base<br/>Deployment, Service, probes"] --> d["overlays/dev<br/>1 replica, auto-sync"]
    base --> p["overlays/prod<br/>2 replicas, PDB, stricter limits,<br/>manual sync"]
```

### Sync waves (deploy order)

Inside one Application, resources are applied in phases and waves; each wave must be healthy before the next.

```mermaid
flowchart LR
    subgraph api["api app"]
      h["PreSync hook<br/>api-migrate Job<br/>waits for redis"] --> a0["wave 0<br/>Deployment + Service"]
    end
    subgraph web["web app"]
      w0["wave 0<br/>ConfigMap, Deployment, Service"] --> w1["wave 1<br/>Ingress"]
    end
    subgraph root["root app"]
      r1["wave -2<br/>projects"] --> r2["wave -1<br/>platform"] --> r3["wave 0<br/>appsets"]
    end
```

Separate Applications (`cache`, `api`, `web`) are not ordered against each other; the services tolerate
starting in any order (readiness probes, the hook waits for redis). See lesson 8.

---

## 4. Single sign-on (SSO) and RBAC

### Approach

| | Lab (this repo) | Production |
|---|---|---|
| Identity provider | **GitHub**, via the **Dex** that ships with Argo CD | Company IdP (Entra ID, Okta, Google Workspace, Keycloak) |
| Protocol | OAuth2 (GitHub) → Dex → OIDC to Argo CD | **Direct OIDC** (`oidc.config`), Dex disabled |
| Groups | GitHub **org teams** → `org:team` groups | IdP groups in the `groups` claim |
| Client secret | Terraform variable from an env var → Kubernetes Secret (never in Git) | External Secrets Operator + cloud secret manager |
| Local `admin` user | Used only for the first login, then disabled | Disabled; break-glass is cluster access via `kubectl` |

Why Dex + GitHub for the lab: it needs no extra service in the cluster, and you already have GitHub.
GitHub only exposes groups through **organizations and teams**, so the lab uses a free GitHub organization
(for example `marcusvieira88-lab`) with two teams: `argo-admins` and `argo-developers`.

### Login flow

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant UI as Argo CD UI / CLI
    participant Dex as Dex (in argocd ns)
    participant GH as GitHub OAuth
    participant RBAC as Argo CD RBAC

    U->>UI: open https://localhost:8080 or "argocd login --sso"
    UI->>Dex: redirect (OIDC auth request)
    Dex->>GH: redirect (OAuth authorize, scope read:org)
    U->>GH: log in + approve
    GH-->>Dex: code, then Dex fetches user, email, org teams
    Dex-->>UI: ID token (sub, email, groups: ["marcusvieira88-lab:argo-admins"])
    UI->>RBAC: every request is checked against groups
    RBAC-->>U: allowed / denied
```

### Group to role mapping

```mermaid
flowchart LR
    t1["GitHub team<br/>org:argo-admins"] --> r1["role:admin<br/>everything"]
    t2["GitHub team<br/>org:argo-developers"] --> r2["role:developer<br/>view all apps in team-apps,<br/>sync only *-dev apps"]
    t3["any other logged-in user"] --> r3["policy.default<br/>role:readonly"]
```

### Configuration (managed in Git under `platform/argocd/`)

`argocd-cm`: enable Dex with the GitHub connector:

```yaml
url: https://localhost:8080
admin.enabled: "false"            # switch off after SSO is verified
dex.config: |
  connectors:
    - type: github
      id: github
      name: GitHub
      config:
        clientID: <github-oauth-app-client-id>      # not secret
        clientSecret: $argocd-dex-github:clientSecret # read from a Secret, never in Git
        orgs:
          - name: marcusvieira88-lab
            teams: [argo-admins, argo-developers]
```

`argocd-rbac-cm`: map groups to roles (least privilege):

```yaml
policy.default: role:readonly
scopes: "[groups, email]"
policy.csv: |
  p, role:developer, applications, get,  team-apps/*,     allow
  p, role:developer, applications, sync, team-apps/*-dev, allow
  p, role:developer, logs,         get,  team-apps/*,     allow
  g, marcusvieira88-lab:argo-developers, role:developer
  g, marcusvieira88-lab:argo-admins,     role:admin
```

The Dex config lives in `platform/argocd/values-sso.yaml` (copy it from `values-sso.yaml.example`).
The client secret is created by Terraform from `TF_VAR_github_client_secret` as the Secret
`argocd-dex-github` (labelled `app.kubernetes.io/part-of: argocd` so Argo CD can read it).

### Setup steps

1. Create a free GitHub organization and the two teams; add yourself to `argo-admins`.
2. Create a GitHub **OAuth App** in that organization:
   - Homepage URL: `https://localhost:8080`
   - Callback URL: `https://localhost:8080/api/dex/callback`
3. `export TF_VAR_github_client_secret=...` and run `make up`; copy `values-sso.yaml.example` to `values-sso.yaml`, set the client ID, push.
4. Log in with **"Log in via GitHub"** in the UI, or `argocd login localhost:8080 --sso`.
5. Test the policy without logging in as each user:
   `argocd admin settings rbac can role:developer sync applications team-apps/api-prod --namespace argocd`
   (expected: `No`).
6. When SSO works, set `admin.enabled: "false"` via a PR and let Argo CD apply it.

### Production notes

- Prefer direct OIDC to the company IdP; use PKCE for the CLI (`enablePKCEAuthentication`).
- Keep `policy.default` empty or read-only, and grant through groups, not individual emails.
- Use AppProject roles to give each team rights only on its own project.
- Put the IdP client secret in a secret manager (External Secrets), and rotate it.
- Keep a documented break-glass path: cluster-admin `kubectl` access, not a shared Argo CD password.

---

## 5. Quick start

Requirements: Docker running (give it ~6 GB RAM), `terraform`, `kind`, `kubectl`, `helm`, `argocd`, `kubeseal`, `openssl`.

```bash
make keys      # once: Sealed Secrets key pair in .secrets/ (git-ignored, back it up)
make up        # kind cluster + Argo CD + root app (~5 min)
make password  # initial admin password (bootstrap only)
make login     # argocd CLI login
make status    # list applications
```

| What | URL |
|---|---|
| Argo CD UI (self-signed cert) | https://localhost:8080 |
| Demo app, dev | http://dev.localhost:8000 |
| Demo app, prod (sync it first, prod is manual) | http://prod.localhost:8000 |

```bash
make down      # destroy everything
```

Argo CD pulls from `main` of https://github.com/marcusvieira88/argo-cd. If you fork, replace the
repo URL in `bootstrap/`, `projects/`, `platform/argocd/application.yaml` and `appsets/`.

## 6. Repository layout

```
terraform/         kind cluster, Argo CD Helm release, root Application (bootstrap only)
bootstrap/         root app (App of Apps) and its children
projects/          AppProjects: platform, team-apps
platform/          argocd (self-managed), traefik, sealed-secrets
appsets/           ApplicationSet: services x environments
apps/<svc>/        Kustomize base + overlays/dev + overlays/prod
docs/lessons/      hands-on lessons
```

## 7. Lessons

1. [What Argo CD is](docs/lessons/01-what-is-argocd.md)
2. [First Application](docs/lessons/02-first-application.md)
3. [Drift, self-heal, prune](docs/lessons/03-drift-and-self-heal.md)
4. [Environments and promotion](docs/lessons/04-environments-kustomize.md)
5. [App of Apps](docs/lessons/05-app-of-apps.md)
6. [ApplicationSets](docs/lessons/06-applicationsets.md)
7. [SSO, RBAC, Projects](docs/lessons/07-sso-rbac-projects.md)
8. [Sync waves and hooks](docs/lessons/08-sync-waves-hooks.md)
9. [Secrets](docs/lessons/09-secrets.md)
10. [Production checklist](docs/lessons/10-production-checklist.md)
