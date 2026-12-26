terraform {
  required_version = ">= 1.5"
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
  }
}

variable "kubeconfig" {
  type        = string
  description = "Path to the lab kubeconfig. Kept apart from ~/.kube/config on purpose."
  default     = "../.kubeconfig"
}

variable "istio_version" {
  type    = string
  default = "1.31.6"
}

variable "ingress_nginx_chart_version" {
  type        = string
  description = "Final chart line before the project was retired in March 2026."
  default     = "4.15.1"
}

locals {
  istio_repo = "https://blob.istio.io/istio-release/charts"
}

provider "helm" {
  kubernetes = {
    config_path = var.kubeconfig
  }
}

# The starting point: NGINX ingress.
resource "helm_release" "ingress_nginx" {
  name             = "ingress-nginx"
  namespace        = "ingress-nginx"
  create_namespace = true
  repository       = "https://kubernetes.github.io/ingress-nginx"
  chart            = "ingress-nginx"
  version          = var.ingress_nginx_chart_version
  timeout          = 600

  values = [yamlencode({
    controller = {
      service = {
        type      = "NodePort"
        nodePorts = { http = 30080 }
      }
      admissionWebhooks = { enabled = false }
    }
  })]
}

# The destination: Istio, installed next to NGINX.
resource "helm_release" "istio_base" {
  name             = "istio-base"
  namespace        = "istio-system"
  create_namespace = true
  repository       = local.istio_repo
  chart            = "base"
  version          = var.istio_version
}

resource "helm_release" "istiod" {
  name       = "istiod"
  namespace  = "istio-system"
  repository = local.istio_repo
  chart      = "istiod"
  version    = var.istio_version
  timeout    = 600

  values = [yamlencode({
    # Small enough for a laptop.
    pilot = { resources = { requests = { cpu = "100m", memory = "256Mi" } } }
  })]

  depends_on = [helm_release.istio_base]
}

resource "helm_release" "istio_ingress" {
  name             = "istio-ingress"
  namespace        = "istio-ingress"
  create_namespace = true
  repository       = local.istio_repo
  chart            = "gateway"
  version          = var.istio_version
  timeout          = 600

  values = [yamlencode({
    service = {
      type = "NodePort"
      ports = [{
        name       = "http2"
        port       = 80
        targetPort = 80
        protocol   = "TCP"
        nodePort   = 30081
      }]
    }
  })]

  depends_on = [helm_release.istiod]
}
