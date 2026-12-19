variable "cluster_name" {
  description = "Name of the K3s container (and data volume prefix)."
  type        = string
  default     = "realworld-k3s"
}

variable "k3s_version" {
  description = "rancher/k3s image tag."
  type        = string
  default     = "v1.31.4-k3s1"
}

variable "api_port" {
  description = "Host (and container) port for the Kubernetes API server."
  type        = number
  default     = 6445
}

variable "http_port" {
  description = "Host port mapped to the Traefik ingress (HTTP)."
  type        = number
  default     = 8081
}

variable "kubeconfig_dir" {
  description = "Host directory the kubeconfig is written to (must exist)."
  type        = string
  default     = "./.kube"
}
