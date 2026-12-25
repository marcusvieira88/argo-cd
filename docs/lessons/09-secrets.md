# Lesson 9: Secrets

Never commit a plain `Secret`. Options:

| Option | How | When |
|---|---|---|
| **Sealed Secrets** (this lab) | Encrypt with the cluster's public key, commit the `SealedSecret`, the controller decrypts in cluster | small setups, no cloud secret store |
| **External Secrets Operator** | Commit an `ExternalSecret` that *references* a value in AWS SM / GCP SM / Vault | most production setups |
| SOPS + plugin | Encrypted files in Git, decrypted at render time | teams already on SOPS |
| Argo CD Vault Plugin | Placeholders replaced at render time | discouraged now (secrets pass through repo-server cache) |

## How the lab does it
- `make keys` creates our own key pair in `.secrets/` (git-ignored). Terraform loads it into
  `kube-system` *before* the controller starts, so committed SealedSecrets survive `make down && make up`.
- `sealed-secrets-cert.pem` (public, committed) lets anyone encrypt offline, no cluster needed.
- `apps/cache/overlays/*/sealed-cache-auth.yaml` holds the redis password, `--scope strict` (bound to name + namespace).

## Exercise: rotate the redis password
```bash
make seal PASSWORD=$(openssl rand -hex 16)
git add apps/cache && git commit -m "rotate redis password" && git push
kubectl -n dev get secret cache-auth -o jsonpath='{.data.password}' | base64 -d   # new value
kubectl -n dev rollout restart deploy/cache deploy/api                            # pods read env at start
```
Try copying the dev SealedSecret to prod (change only `namespace`): the controller refuses to decrypt it.

**Production:** back up the sealing key (or let the controller rotate and back up all keys),
or prefer External Secrets so the source of truth is the secret manager.
