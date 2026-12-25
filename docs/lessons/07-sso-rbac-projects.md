# Lesson 7: SSO, RBAC and Projects

Design and diagrams: see README section 4.

## Part A: Projects (already active)
`projects/team-apps.yaml` limits the team apps to:
- source: only this repo
- destination: only namespaces `dev` and `prod`
- cluster-scoped kinds: only `Namespace`
- a `ci` role that can sync `*-dev` only
- a sync window: no prod syncs at the weekend

Try to break it: change an overlay's namespace to `kube-system`, push → the app fails with
"namespace kube-system is not permitted in project team-apps".

## Part B: RBAC without SSO
`platform/argocd/values.yaml` → `configs.rbac`. Check policies offline:
```bash
argocd admin settings rbac can role:developer sync applications team-apps/api-dev  --namespace argocd  # Yes
argocd admin settings rbac can role:developer sync applications team-apps/api-prod --namespace argocd  # No
argocd admin settings rbac can role:readonly  get  applications team-apps/web-prod --namespace argocd  # Yes
```

## Part C: GitHub SSO through Dex
1. Create a free GitHub organization (e.g. `marcusvieira88-lab`), teams `argo-admins` and
   `argo-developers`; add yourself to `argo-admins`.
2. In the org: Settings → Developer settings → OAuth Apps → New:
   - Homepage URL `https://localhost:8080`
   - Authorization callback URL `https://localhost:8080/api/dex/callback`
3. Give Terraform the secret (never write it to a file):
   ```bash
   export TF_VAR_github_client_secret=<secret>
   make up        # creates Secret argocd/argocd-dex-github
   ```
4. `cp platform/argocd/values-sso.yaml.example platform/argocd/values-sso.yaml`, set `clientID`
   (and the org name if different; also update the `g, ...` lines in `values.yaml`), commit, push.
5. Argo CD syncs itself. Log in with "LOG IN VIA GITHUB" or `argocd login localhost:8080 --sso --insecure`.
6. `argocd account get-user-info` shows your groups, e.g. `marcusvieira88-lab:argo-admins`.
7. Move yourself to `argo-developers` and verify you can no longer sync `*-prod`.
8. Uncomment `admin.enabled: "false"` in `values-sso.yaml`, push. The admin user is gone.

## Production checklist
- Direct OIDC to the company IdP (`oidc.config`), PKCE for the CLI; Dex only when you need its connectors.
- Groups, not individual users, in `policy.csv`.
- `policy.default` empty or `role:readonly`.
- `admin.enabled: false`; break-glass = cluster-admin kubeconfig kept by the platform team.
- One AppProject per team; teams cannot create Applications outside their project.
