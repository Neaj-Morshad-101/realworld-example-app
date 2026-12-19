# Cluster bootstrap for any Kubernetes cluster (K3s locally or in the cloud):
# one namespace per environment with its Secrets, plus the monitoring
# namespace. Application workloads are deployed by CI/CD (kustomize), not here.
terraform {
  required_version = ">= 1.5"
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.35"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.16"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "kubernetes" {
  config_path    = var.kubeconfig_path
  config_context = var.kube_context
}

provider "helm" {
  kubernetes {
    config_path    = var.kubeconfig_path
    config_context = var.kube_context
  }
}

locals {
  common_labels = {
    "app.kubernetes.io/part-of"    = "realworld"
    "app.kubernetes.io/managed-by" = "terraform"
  }
}

# ---- Application environments ----
resource "kubernetes_namespace" "env" {
  for_each = toset(var.environments)

  metadata {
    name   = each.key
    labels = merge(local.common_labels, { "app.kubernetes.io/environment" = each.key })
  }
}

resource "random_password" "db" {
  for_each = toset(var.environments)
  length   = 24
  special  = false
}

resource "random_password" "jwt" {
  for_each = toset(var.environments)
  length   = 48
  special  = false
}

resource "kubernetes_secret" "postgres" {
  for_each = toset(var.environments)

  metadata {
    name      = "postgres-secret"
    namespace = kubernetes_namespace.env[each.key].metadata[0].name
    labels    = local.common_labels
  }

  data = {
    POSTGRES_USER     = var.db_user
    POSTGRES_PASSWORD = random_password.db[each.key].result
    POSTGRES_DB       = var.db_name
  }
}

resource "kubernetes_secret" "backend" {
  for_each = toset(var.environments)

  metadata {
    name      = "backend-secret"
    namespace = kubernetes_namespace.env[each.key].metadata[0].name
    labels    = local.common_labels
  }

  data = {
    JWT_KEY = random_password.jwt[each.key].result
  }
}

# ---- Monitoring ----
resource "kubernetes_namespace" "monitoring" {
  metadata {
    name   = "monitoring"
    labels = local.common_labels
  }
}

resource "random_password" "grafana" {
  length  = 20
  special = false
}

resource "kubernetes_secret" "grafana_admin" {
  metadata {
    name      = "grafana-admin"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels    = local.common_labels
  }

  data = {
    admin-user     = "admin"
    admin-password = random_password.grafana.result
  }
}

# ---- Optional add-ons for non-K3s clusters ----
# K3s ships metrics-server (needed by the HPAs) and Traefik; other
# distributions (kind, kubeadm, some managed clusters) may not.
resource "helm_release" "metrics_server" {
  count = var.install_metrics_server ? 1 : 0

  name       = "metrics-server"
  repository = "https://kubernetes-sigs.github.io/metrics-server/"
  chart      = "metrics-server"
  version    = "3.12.2"
  namespace  = "kube-system"

  set {
    name  = "args[0]"
    value = "--kubelet-insecure-tls"
  }
}

resource "helm_release" "ingress_nginx" {
  count = var.install_ingress_nginx ? 1 : 0

  name             = "ingress-nginx"
  repository       = "https://kubernetes.github.io/ingress-nginx"
  chart            = "ingress-nginx"
  version          = "4.11.3"
  namespace        = "ingress-nginx"
  create_namespace = true

  set {
    name  = "controller.ingressClassResource.default"
    value = "true"
  }
}
