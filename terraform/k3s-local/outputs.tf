output "kubeconfig_path" {
  description = "Kubeconfig for the cluster (export KUBECONFIG=...)."
  value       = "${abspath(var.kubeconfig_dir)}/kubeconfig.yaml"
}

output "ingress_url" {
  description = "Base URL of the ingress; use <env>.realworld.localtest.me hosts."
  value       = "http://realworld.localtest.me:${var.http_port}"
}
