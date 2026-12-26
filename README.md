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

    Dev->>GH: PR "api: bump image to 7.1.1" (merged)
    loop every 3 min by default, 60 s in this lab (or instantly with a webhook)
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
    root --> as["ApplicationSet<br/>appsets/team-apps.yaml"]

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

## 5. Argo CD in practice

Answers to common questions, each with a diagram.

### 5.1 What the demo app does

The page is a minimal frontend: static HTML that calls the backend and prints its JSON answer.

```mermaid
flowchart LR
    b([Browser]) -->|"http://dev.localhost:8081"| t["Traefik<br/>(ingress, NodePort 30000)"]
    t -->|"GET /"| w["web (nginx)<br/>serves index.html"]
    t -->|"GET /api/info"| w
    w -->|"proxy /api/*"| a["api (podinfo)<br/>returns JSON"]
    a -->|"password from SealedSecret"| c[("cache (redis)")]
```

| Field in the JSON | Where it comes from |
|---|---|
| `hostname` | The pod that answered (prod has 2, so it changes on refresh) |
| `version` | `newTag` in the Kustomize overlay, so a rollout is visible here |
| `message` | The per-environment patch in `overlays/dev` or `overlays/prod` |

podinfo serves an HTML UI on `/` to browsers, so the page calls `/api/info`, which always returns JSON.

### 5.2 How Argo CD notices a change

Argo CD watches **Git manifests only**: the `repoURL` + `targetRevision` + `path` of each Application.
It does not watch source code or the image registry.

```mermaid
flowchart TB
    push["git push to main<br/>(manifest changed)"] --> gh[(GitHub)]
    subgraph detect["Two ways to find out"]
      poll["Polling<br/>repo-server runs git fetch<br/>every 3 min (60 s in this lab)"]
      hook["Webhook<br/>GitHub calls /api/webhook<br/>seconds, needs inbound access"]
    end
    gh --> poll
    gh --> hook
    poll --> diff{"New commit:<br/>render + diff with live state"}
    hook --> diff
    diff -->|same| ok[Synced]
    diff -->|different| oos[OutOfSync]
    oos -->|"dev: automated"| sync[Sync]
    oos -->|"prod: manual"| human["Someone presses Sync<br/>(RBAC-checked)"] --> sync
```

Force a check at any time: `argocd app get api-dev --refresh`.

### 5.3 From a code release to a deploy (CI + Argo CD)

A Git tag on your **code** does not deploy anything by itself. The last CI step must write the new image
tag into the repo Argo CD watches, **after** the image push succeeds.

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer
    participant Code as Code repo (API)
    participant CI as CI (GitHub Actions)
    participant Reg as Docker Hub
    participant Cfg as Config repo (this repo)
    participant Argo as Argo CD
    participant K8s as Cluster nodes

    Dev->>Code: git tag v7.1.1
    Code->>CI: trigger release pipeline
    CI->>CI: build + test
    CI->>Reg: push image api:7.1.1
    CI->>Cfg: commit newTag: 7.1.1 (dev) / open PR (prod)
    Argo->>Cfg: poll: new commit found
    Argo->>K8s: apply Deployment with api:7.1.1
    K8s->>Reg: pull api:7.1.1
    Note over Argo,K8s: Rollback = git revert in the config repo
```

If the manifest commit lands before the image exists, new pods sit in `ImagePullBackOff` until the
push finishes (old pods keep serving during a rolling update). Never reuse a tag like `latest`: the
manifest does not change, so Argo CD sees nothing to do.

### 5.4 Keel vs. Argo CD Image Updater

Image Updater is **optional**. It is only needed when nothing else (your CI) writes the new tag to Git.

```mermaid
flowchart LR
    subgraph keel["Keel (not GitOps)"]
      r1[("Registry<br/>new tag")] --> k[Keel] -->|"patches Deployment<br/>directly"| c1[Cluster]
      c1 -.->|"differs from Git"| a1["Argo CD selfHeal<br/>reverts it: loop"]
    end
    subgraph iu["Argo CD Image Updater (GitOps)"]
      r2[("Registry<br/>new tag")] --> u[Image Updater] -->|"commits newTag<br/>(needs write access)"| g2[(Git)]
      g2 --> a2[Argo CD] -->|sync| c2[Cluster]
    end
```

| | CI commits the tag (recommended) | Image Updater |
|---|---|---|
| Extra component | None | Image Updater in the cluster |
| Who writes to Git | CI | The cluster |
| Version choice | Exactly what CI built | Rule-based (`semver ~7.1`, newest build, digest) |
| Good for | Images you build yourself | Third-party images, many services |

### 5.5 Where the manifests live, and what Argo CD can access

```mermaid
flowchart LR
    subgraph A["Option A: manifests in the app repo"]
      ra["you/api<br/>src/ (ignored)<br/>Dockerfile<br/>deploy/ (watched)"]
    end
    subgraph B["Option B: separate config repo (this lab)"]
      rb1["you/api<br/>code only"] -->|"CI bumps tag"| rb2["you/argo-cd<br/>YAML only (watched)"]
    end
    argo[Argo CD] -->|"read: path deploy/"| ra
    argo -->|"read: apps/*/overlays/*"| rb2
```

Argo CD can only read repos you give it credentials for (public repos need none):

| Credential | Scope | Use |
|---|---|---|
| Deploy key (SSH) | One repo, read-only | Least privilege |
| GitHub App | Selected repos, read-only contents | Organizations, tokens rotate |
| Fine-grained PAT | Selected repos | Small setups |
| Classic PAT | Everything the user sees | Avoid |

On top of that, an `AppProject`'s `sourceRepos` limits which repos its apps may use
(`projects/team-apps.yaml` allows only this repo).

### 5.6 On-premises with outbound access only

The pull model needs **no inbound ports**. Push-based CI would need to reach the cluster API from outside.

```mermaid
flowchart LR
    subgraph onprem["On-premises network (no inbound from internet)"]
      argo["Argo CD<br/>repo-server"]
      nodes["Kubernetes nodes<br/>(containerd)"]
      users([Team via LAN/VPN]) --> ui["Argo CD UI"]
    end
    subgraph internet["Internet"]
      gh[(github.com)]
      reg[("Docker Hub / ghcr.io")]
      ci["GitHub Actions"]
    end
    argo -->|"HTTPS 443 out: git fetch"| gh
    nodes -->|"HTTPS 443 out: image pull"| reg
    ci -->|"push image"| reg
    ci -->|"commit tag"| gh
```

Plan for: polling instead of webhooks, `HTTPS_PROXY` on the repo-server **and** on every node's
container runtime, the company CA if a proxy inspects TLS, Docker Hub rate limits (log in or use a
pull-through cache such as Harbor). Fully air-gapped: internal Git mirror + internal registry.

### 5.7 Replicas vs. PodDisruptionBudget

`replicas` says how many pods should exist and repairs *after* a pod is gone. A PDB limits how many may
be evicted *at the same time* during planned work (node drain, upgrade, autoscaler).

```mermaid
sequenceDiagram
    participant Op as kubectl drain worker-1
    participant API as Kubernetes API
    participant P1 as api pod 1 (worker-1)
    participant P2 as api pod 2 (worker-1)
    participant N as new pod (worker-2)

    Note over API: prod: replicas 2, PDB minAvailable 1
    Op->>API: evict pod 1
    API-->>Op: allowed (2 ready, 1 must stay)
    API->>P1: terminate
    API->>N: replacement scheduled on worker-2
    Op->>API: evict pod 2
    API-->>Op: 429 refused (only 1 ready), retry
    N-->>API: Ready
    Op->>API: evict pod 2 (retry)
    API-->>Op: allowed
    Note over Op,N: Without the PDB both pods go at once: downtime
```

| Setting | Controls | When |
|---|---|---|
| `spec.replicas` | How many pods exist | Always |
| HPA `minReplicas` | Floor for autoscaling | Autoscaling |
| `maxUnavailable` (rolling update) | Pods down during your own rollout | Deploys |
| PodDisruptionBudget | Pods evicted at the same time | Drains, upgrades, autoscaler |
| Topology spread | Pods on different nodes | Scheduling (covers node crashes) |

### 5.8 How secrets work

Plain Kubernetes `Secret`s never go into Git. The lab uses two paths:

- **App secrets** (the Redis password): encrypted with **Sealed Secrets** and committed as a `SealedSecret`.
- **Bootstrap secrets** (the Sealed Secrets private key, the GitHub OAuth client secret): created by **Terraform** from local files and environment variables, never committed.

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer (laptop)
    participant TF as Terraform
    participant Git as GitHub repo
    participant Argo as Argo CD
    participant SS as sealed-secrets controller
    participant K8s as Kubernetes
    participant Pod as cache / api pods

    Note over Dev: make keys: key pair in .secrets/ (git-ignored, back it up)
    Dev->>TF: make up
    TF->>K8s: Secret sealed-secrets-bootstrap-key (private key, kube-system)
    TF->>K8s: Secret argocd-dex-github (from TF_VAR_github_client_secret, optional)

    Note over Dev: make seal PASSWORD=... uses the PUBLIC cert only
    Dev->>Dev: kubeseal encrypts the password for dev and prod
    Dev->>Git: commit sealed-cache-auth.yaml (ciphertext, safe in Git)
    Argo->>Git: poll: new commit
    Argo->>K8s: apply SealedSecret cache-auth
    SS->>K8s: decrypt with private key, create Secret cache-auth
    K8s->>Pod: env REDIS_PASSWORD / PODINFO_CACHE_PASSWORD
    Note over SS,K8s: --scope strict: only decrypts as cache-auth in its own namespace
```

| What | Where it lives | In Git? |
|---|---|---|
| Sealed Secrets public cert | `sealed-secrets-cert.pem` | Yes (public, used to encrypt) |
| Sealed Secrets private key | `.secrets/tls.key` on your laptop, then `kube-system` | **No**, back it up |
| Redis password | `apps/cache/overlays/*/sealed-cache-auth.yaml` | Yes, encrypted |
| GitHub OAuth client secret | `TF_VAR_github_client_secret` env var, then `argocd/argocd-dex-github` | **No** |
| Argo CD initial admin password | `argocd/argocd-initial-admin-secret`, generated at install | **No** |

Because Terraform loads the **same** key on every `make up`, the SealedSecrets in Git still decrypt
after the cluster is destroyed and rebuilt. Rotating a password: `make seal PASSWORD=...`, commit, then
restart the pods (they read env vars at start). In production, External Secrets Operator reading from a
secret manager (AWS Secrets Manager, Vault...) is the common alternative. See lesson 9.

---

## 6. Quick start

Requirements: Docker running (give it ~6 GB RAM), `terraform`, `kind`, `kubectl`, `helm`, `argocd`, `kubeseal`, `openssl`.

```bash
make keys      # once: Sealed Secrets key pair in .secrets/ (git-ignored, back it up)
make up        # kind cluster + Argo CD + root app (~5 min)
make password  # initial admin password (user: admin, bootstrap only)
make login     # argocd CLI login
make status    # list applications
```

| What | URL |
|---|---|
| Argo CD UI (self-signed cert) | https://localhost:8080 |
| Demo app, dev | http://dev.localhost:8081 |
| Demo app, prod (sync it first, prod is manual) | http://prod.localhost:8081 |

```bash
make down      # destroy everything
```

Argo CD pulls from `main` of https://github.com/marcusvieira88/argo-cd. If you fork, replace the
repo URL in `bootstrap/`, `projects/`, `platform/argocd/application.yaml` and `appsets/`.

## 7. Repository layout

```
terraform/         kind cluster, Argo CD Helm release, root Application (bootstrap only)
bootstrap/         root app (App of Apps) and its children
projects/          AppProjects: platform, team-apps
platform/          argocd (self-managed), traefik, sealed-secrets
appsets/           ApplicationSet: services x environments
apps/<svc>/        Kustomize base + overlays/dev + overlays/prod
docs/lessons/      hands-on lessons
```

## 8. Lessons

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
