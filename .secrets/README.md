This folder holds the Sealed Secrets private key (`tls.key`) created by `make keys`.
It is git-ignored. Without it, the encrypted secrets in `apps/*/overlays/*/sealed-*.yaml`
cannot be decrypted by a new cluster: back it up like any production secret
(password manager / secret store). Lost it? Run `make keys` again, then `make seal PASSWORD=...`.
