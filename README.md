# NGINX to Istio Migration Lab

A local Kubernetes lab that moves a running app from NGINX ingress to Istio, and measures whether any requests fail along the way.

The community Ingress NGINX project was [retired in March 2026](https://www.kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/), so teams still using it need a way off. This lab practices one safely.

## Why NGINX and Istio

**NGINX (old path, port 8080)** is where many teams start. It handles incoming traffic well and supports basic canary releases through annotations, but it only controls traffic at the edge of the cluster.

**Istio (new path, port 8081)** is a service mesh. It handles incoming traffic too, and adds weighted routing, mutual TLS and access rules between services, without changing the app.

Running both side by side lowers the risk: NGINX keeps serving while Istio is tested, and either path can take traffic at any time.

## How it works

```mermaid
flowchart LR
  U[Client] -->|:8080 old path| N[NGINX ingress]
  U -->|:8081 new path| G[Istio gateway]
  N --> B[demo-blue]
  G -->|weight| B
  G -.->|weight| R[demo-green]
```

Both paths run side by side. Traffic weights on the Istio VirtualService are the only thing that changes during the migration — no app redeployments.

## Stack

| Component | Role |
|-----------|------|
| [kind](https://kind.sigs.k8s.io) | Local Kubernetes cluster |
| [Terraform + Helm](https://registry.terraform.io/providers/hashicorp/helm) | Install NGINX and Istio |
| [Istio 1.31.6](https://istio.io) | Service mesh and gateway |
| [ingress-nginx 4.15.1](https://kubernetes.github.io/ingress-nginx) | Existing ingress (being replaced) |
| Python 3 | Demo app + traffic test script |

## Run it

You need a Mac with Homebrew and Docker Desktop (5 GB RAM recommended).

```bash
./lab.sh up       # install missing tools, create cluster, deploy, test
./lab.sh test 30  # send 30 seconds of traffic to each path
./lab.sh secure   # after cutover: strict mTLS, Istio gateway only
./lab.sh status   # show nodes, pods, ingress, gateway, virtualservice
./lab.sh down     # delete the cluster and clean up
```

The lab uses its own `.kubeconfig` file and never touches your other clusters.

## Security

| Control | Where |
|---------|-------|
| App runs as non-root, read-only, with no Linux capabilities | `k8s/01-app.yaml` |
| Own service account, with no Kubernetes API token in the app | `k8s/01-app.yaml` |
| Only NGINX and the Istio gateway can reach the app | `k8s/04-network-policy.yaml` |
| Gateway-to-app traffic encrypted with mutual TLS | `k8s/03-istio-routing.yaml` |
| After cutover: plain-text traffic refused, gateway only, GET only | `security/` |
| Ports open on this computer only, not the network | `kind-config.yaml` |

NGINX sits outside the mesh and sends plain text, so strict mTLS can only be switched on after traffic has moved to Istio:

```bash
./lab.sh secure    # lock down the app; the NGINX path stops working on purpose
./lab.sh unsecure  # undo it
```

**Limits:** this is a local lab. The two entry points use HTTP, not HTTPS, and Ingress NGINX no longer gets security fixes, so do not expose it to the internet.

## Migration walkthrough

### Step 1 — Baseline: both paths serve blue

NGINX and Istio both send 100% of traffic to `demo-blue`. Both return the same responses, so Istio can be checked before anyone depends on it.

The repo is saved at the final stage (100% green). To start from here, set the weights in `k8s/03-istio-routing.yaml` to 100 for blue and 0 for green.

```
NGINX  :8080 → 100% blue
Istio  :8081 → 100% blue
```

### Step 2 — Canary: shift 20% to green

Edit `k8s/03-istio-routing.yaml` and apply:

```yaml
- destination: {host: demo.demo.svc.cluster.local, subset: blue}
  weight: 80
- destination: {host: demo.demo.svc.cluster.local, subset: green}
  weight: 20
```

```bash
kubectl apply -f k8s/03-istio-routing.yaml
```

NGINX is untouched. Only the Istio VirtualService changes.

### Step 3 — Full cutover: 100% green

```yaml
- destination: {host: demo.demo.svc.cluster.local, subset: blue}
  weight: 0
- destination: {host: demo.demo.svc.cluster.local, subset: green}
  weight: 100
```

```bash
kubectl apply -f k8s/03-istio-routing.yaml
```

Once clients use the Istio address, NGINX can be removed.

## Test results

All tests used `scripts/traffic.py` with a target of 20 requests per second, on a laptop.

### Stage 1 — Baseline (100% blue on both paths)

| Path | Requests | Failed | Versions | p50 | p95 |
|------|----------|--------|----------|-----|-----|
| NGINX :8080 | 286 | 0 (0.00%) | blue: 286 | 6 ms | 8 ms |
| Istio :8081 | 286 | 0 (0.00%) | blue: 286 | 7 ms | 9 ms |

### Stage 2 — Canary (80% blue / 20% green on Istio)

| Path | Requests | Failed | Versions | p50 | p95 |
|------|----------|--------|----------|-----|-----|
| NGINX :8080 | 193 | 0 (0.00%) | blue: 193 | 7 ms | 10 ms |
| Istio :8081 | 193 | 0 (0.00%) | blue: 146 (76%), green: 47 (24%) | 7 ms | 10 ms |

### Stage 3 — Full cutover (100% green on Istio)

| Path | Requests | Failed | Versions | p50 | p95 |
|------|----------|--------|----------|-----|-----|
| NGINX :8080 | 286 | 0 (0.00%) | blue: 286 | 6 ms | 8 ms |
| Istio :8081 | 286 | 0 (0.00%) | green: 286 | 7 ms | 9 ms |

**Result: 0 failed requests at each of the three stages.**

### After lock-down (`./lab.sh secure`)

| Request | Response | Meaning |
|---------|----------|---------|
| Istio GET | 200 | Allowed |
| Istio POST | 403 | Blocked by the access rule |
| NGINX GET | 502 | Plain text refused by strict mTLS |

### What this does not show yet

- Traffic was measured at each stage, not while the weights were changing
- Clients were not moved from the NGINX address to the Istio address
- Results come from one small local cluster, not production load

## Progress

- [x] App running behind NGINX
- [x] Istio installed beside NGINX with matching routes
- [x] Gradual traffic shift: 20% canary → 100% cutover
- [x] Measured results at each stage
- [x] Strict mTLS and access rules after cutover
- [ ] Test with traffic running during each switch
- [ ] Prometheus and Grafana dashboards with success-rate targets
- [ ] Failure test with automatic rollback
- [ ] GitHub Actions pipeline
