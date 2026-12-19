output "namespaces" {
  description = "Environment namespaces created."
  value       = [for ns in kubernetes_namespace.env : ns.metadata[0].name]
}

output "grafana_admin_password" {
  description = "Grafana admin password (terraform output -raw grafana_admin_password)."
  value       = random_password.grafana.result
  sensitive   = true
}
