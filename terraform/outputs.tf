output "kubeconfig_path" {
  description = "kubeconfig written by kind (also merged into ~/.kube/config as context kind-<name>)."
  value       = kind_cluster.this.kubeconfig_path
}

output "argocd_url" {
  value = "https://localhost:8080"
}

output "demo_urls" {
  value = {
    dev  = "http://dev.localhost:8081"
    prod = "http://prod.localhost:8081"
  }
}

output "argocd_initial_password_cmd" {
  value = "kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
}
