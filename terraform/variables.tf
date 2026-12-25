variable "cluster_name" {
  description = "Name of the kind cluster."
  type        = string
  default     = "argo-lab"
}

variable "node_image" {
  description = "kindest/node image (pins the Kubernetes version)."
  type        = string
  default     = "kindest/node:v1.36.4"
}

variable "worker_count" {
  description = "Number of worker nodes."
  type        = number
  default     = 2
}

variable "argocd_chart_version" {
  description = "argo/argo-cd Helm chart version. Keep in sync with platform/argocd/application.yaml."
  type        = string
  default     = "10.20.14"
}

variable "sealed_secrets_key_dir" {
  description = "Folder with the Sealed Secrets key pair (tls.crt, tls.key). Created by `make keys`."
  type        = string
  default     = "../.secrets"
}

variable "github_client_secret" {
  description = "Client secret of the GitHub OAuth App used for SSO (lesson 7). Leave empty to skip SSO. Pass it with TF_VAR_github_client_secret, never in a file."
  type        = string
  default     = ""
  sensitive   = true
}
