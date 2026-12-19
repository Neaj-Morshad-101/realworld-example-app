variable "kubeconfig_path" {
  description = "Path to the kubeconfig of the target cluster."
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "Kubeconfig context to use (null = current context)."
  type        = string
  default     = null
}

variable "environments" {
  description = "Environment namespaces, matching kubernetes/overlays/*."
  type        = list(string)
  default     = ["dev", "pre-release", "production"]

  validation {
    condition     = alltrue([for e in var.environments : contains(["dev", "pre-release", "production"], e)])
    error_message = "Each environment must have an overlay in kubernetes/overlays (dev, pre-release, production)."
  }
}

variable "db_user" {
  description = "PostgreSQL user created in every environment."
  type        = string
  default     = "realworld"
}

variable "db_name" {
  description = "PostgreSQL database created in every environment."
  type        = string
  default     = "realworld"
}

variable "install_metrics_server" {
  description = "Install metrics-server via Helm (not needed on K3s)."
  type        = bool
  default     = false
}

variable "install_ingress_nginx" {
  description = "Install ingress-nginx as the default IngressClass (not needed on K3s)."
  type        = bool
  default     = false
}
