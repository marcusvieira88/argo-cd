# Shortcuts for the Argo CD lab. Run `make help`.
SHELL := /bin/bash
TF    := terraform -chdir=terraform
KEYS  := .secrets
CTX   := kind-argo-lab

.PHONY: help keys up down password login ui seal status

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  %-10s %s\n",$$1,$$2}'

keys: ## Create the Sealed Secrets key pair in .secrets/ (once; keep it safe, never commit it)
	@mkdir -p $(KEYS)
	@if [ -f $(KEYS)/tls.key ]; then echo "key already exists in $(KEYS)/"; else \
	  openssl req -x509 -nodes -newkey rsa:4096 -days 3650 \
	    -keyout $(KEYS)/tls.key -out $(KEYS)/tls.crt \
	    -subj "/CN=sealed-secret/O=sealed-secret" 2>/dev/null && echo "created $(KEYS)/tls.{crt,key}"; fi
	@cp $(KEYS)/tls.crt sealed-secrets-cert.pem

up: keys ## Create cluster + Argo CD + root app
	$(TF) init -upgrade
	$(TF) apply -auto-approve

down: ## Destroy everything
	$(TF) destroy -auto-approve

password: ## Print the initial admin password
	@kubectl --context $(CTX) -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo

login: ## Log the argocd CLI in as admin
	argocd login localhost:8080 --username admin --password "$$($(MAKE) -s password)" --insecure

ui: ## Open the Argo CD UI
	open https://localhost:8080

seal: ## Re-create the encrypted redis password for dev and prod: make seal PASSWORD=...
	@test -n "$(PASSWORD)" || { echo "usage: make seal PASSWORD=<new password>"; exit 1; }
	@for env in dev prod; do \
	  kubectl create secret generic cache-auth -n $$env --from-literal=password='$(PASSWORD)' --dry-run=client -o yaml \
	  | kubeseal --cert sealed-secrets-cert.pem --scope strict -o yaml \
	  > apps/cache/overlays/$$env/sealed-cache-auth.yaml; \
	  echo "wrote apps/cache/overlays/$$env/sealed-cache-auth.yaml"; done

status: ## List Argo CD applications
	@kubectl --context $(CTX) -n argocd get applications
