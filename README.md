# Zero-Downtime NGINX to Istio Migration Lab

A local Kubernetes lab that moves a running app from NGINX ingress to Istio, and measures whether any requests fail along the way.

The community Ingress NGINX project was [retired in March 2026](https://www.kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/), so teams still using it need a way off. This lab practices one safely.

## How it works

```mermaid
flowchart LR
  U[Client] -->|:8080 old path| N[NGINX ingress]
  U -->|:8081 new path| G[Istio gateway]
  N --> B[demo blue]
  G -->|100%| B
  G -.->|0%| R[demo green]
```

Both paths run side by side, so either one can serve traffic at any time.

## Run it

You need a Mac with Homebrew and Docker Desktop.

```bash
./lab.sh up       # install missing tools, create the cluster, deploy, test
./lab.sh test 30  # send 30 seconds of traffic to each path
./lab.sh status   # show what is running
./lab.sh down     # delete the cluster
```

The lab uses its own kubeconfig file, so it does not touch your other clusters.

## Built with

kind, Terraform, Helm, Istio, NGINX ingress, Docker and Python

## Progress

- [x] App running behind NGINX
- [x] Istio installed beside NGINX, with matching routes
- [ ] Gradual traffic shift: 10%, 50%, 100%
- [ ] Prometheus and Grafana dashboards with success-rate targets
- [ ] Failure test with automatic rollback
- [ ] GitHub Actions pipeline
- [ ] Measured results
