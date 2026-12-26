# ---------------------------------------------------------------------------
# 1. Cluster: kind (Kubernetes in Docker), 1 control-plane + N workers.
#    NodePorts are mapped to localhost:
#      30443 -> https://localhost:8080  (Argo CD UI/API)
#      30000 -> http://*.localhost:8081 (Traefik ingress for the demo apps)
# ---------------------------------------------------------------------------
resource "kind_cluster" "this" {
  name           = var.cluster_name
  node_image     = var.node_image
  wait_for_ready = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"

      extra_port_mappings {
        container_port = 30443
        host_port      = 8080
        listen_address = "127.0.0.1"
      }
      extra_port_mappings {
        container_port = 30000
        host_port      = 8081
        listen_address = "127.0.0.1"
      }
    }

    dynamic "node" {
      for_each = range(var.worker_count)
      content {
        role = "worker"
      }
    }
  }
}

locals {
  k8s = {
    host                   = kind_cluster.this.endpoint
    client_certificate     = kind_cluster.this.client_certificate
    client_key             = kind_cluster.this.client_key
    cluster_ca_certificate = kind_cluster.this.cluster_ca_certificate
  }
}

provider "kubernetes" {
  host                   = local.k8s.host
  client_certificate     = local.k8s.client_certificate
  client_key             = local.k8s.client_key
  cluster_ca_certificate = local.k8s.cluster_ca_certificate
}

provider "helm" {
  kubernetes = local.k8s
}

# ---------------------------------------------------------------------------
# 2. Secrets that must exist before GitOps starts (they are NOT in Git).
# ---------------------------------------------------------------------------

# Our own Sealed Secrets key pair. The controller picks up any secret with this
# label, so SealedSecrets committed to Git keep working after the cluster is
# destroyed and created again. In production you back this key up the same way.
resource "kubernetes_secret_v1" "sealed_secrets_key" {
  metadata {
    name      = "sealed-secrets-bootstrap-key"
    namespace = "kube-system"
    labels = {
      "sealedsecrets.bitnami.com/sealed-secrets-key" = "active"
    }
  }
  type = "kubernetes.io/tls"
  data = {
    "tls.crt" = file("${var.sealed_secrets_key_dir}/tls.crt")
    "tls.key" = file("${var.sealed_secrets_key_dir}/tls.key")
  }
}

# GitHub OAuth client secret for Dex (SSO, lesson 7). Only created when set.
# Created after Argo CD (in the namespace Helm made); Dex reads it at runtime.
resource "kubernetes_secret_v1" "dex_github" {
  count = var.github_client_secret == "" ? 0 : 1

  metadata {
    name      = "argocd-dex-github"
    namespace = helm_release.argocd.namespace
    labels = {
      "app.kubernetes.io/part-of" = "argocd" # required so Argo CD can read it
    }
  }
  data = {
    clientSecret = var.github_client_secret
  }
}

# ---------------------------------------------------------------------------
# 3. Argo CD, installed once. It uses the SAME values file as the
#    self-managing Application (platform/argocd), so the handover is clean.
#    After the first apply, Argo CD owns its own upgrades: Terraform ignores it.
# ---------------------------------------------------------------------------
# Helm creates the argocd namespace. It is deliberately NOT a Terraform resource:
# on destroy Terraform would wait for it to empty, but Argo CD (already removed)
# can no longer clear its Application finalizers, so it would hang in Terminating.
# `terraform destroy` deletes the kind cluster, which removes everything inside.
resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  values           = [file("${path.module}/../platform/argocd/values.yaml")]
  wait             = true
  timeout          = 600

  lifecycle {
    ignore_changes = all
  }
}

# ---------------------------------------------------------------------------
# 4. The single root Application (App of Apps). Everything else comes from Git.
#    bootstrap/root-app.yaml stays the source of truth; it is passed to the small
#    argo/argocd-apps chart (a Helm release avoids plan-time CRD lookups).
# ---------------------------------------------------------------------------
locals {
  root_app = yamldecode(file("${path.module}/../bootstrap/root-app.yaml"))
}

resource "helm_release" "root_app" {
  name       = "argocd-root"
  namespace  = helm_release.argocd.namespace
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.10"

  values = [yamlencode({
    applications = {
      (local.root_app.metadata.name) = merge(local.root_app.spec, {
        namespace  = local.root_app.metadata.namespace
        finalizers = local.root_app.metadata.finalizers
      })
    }
  })]

  depends_on = [helm_release.argocd, kubernetes_secret_v1.sealed_secrets_key]
}
