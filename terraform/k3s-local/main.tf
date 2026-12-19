# Single-node K3s cluster running in Docker, for local/CI environments that
# mirror the target K3s platform (Traefik ingress, metrics-server, local-path
# storage are all built in). The kubeconfig is written to var.kubeconfig_dir.
terraform {
  required_version = ">= 1.5"
  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

resource "docker_image" "k3s" {
  name         = "rancher/k3s:${var.k3s_version}"
  keep_locally = true
}

resource "docker_volume" "k3s_data" {
  name = "${var.cluster_name}-data"
}

resource "docker_container" "k3s" {
  name       = var.cluster_name
  image      = docker_image.k3s.image_id
  privileged = true
  restart    = "unless-stopped"
  hostname   = var.cluster_name

  command = [
    "server",
    "--tls-san=127.0.0.1",
    "--https-listen-port=${var.api_port}",
    "--write-kubeconfig=/output/kubeconfig.yaml",
    "--write-kubeconfig-mode=644",
  ]

  env = ["K3S_TOKEN=${random_password.token.result}"]

  # Kubernetes API (same port inside and out, so the kubeconfig works as-is)
  ports {
    internal = var.api_port
    external = var.api_port
    ip       = "127.0.0.1"
  }
  # Traefik ingress (HTTP)
  ports {
    internal = 80
    external = var.http_port
    ip       = "127.0.0.1"
  }

  tmpfs = {
    "/run"     = ""
    "/var/run" = ""
  }

  volumes {
    volume_name    = docker_volume.k3s_data.name
    container_path = "/var/lib/rancher/k3s"
  }

  volumes {
    host_path      = abspath(var.kubeconfig_dir)
    container_path = "/output"
  }
}

resource "random_password" "token" {
  length  = 32
  special = false
}
