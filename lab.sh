#!/usr/bin/env bash
# Usage: ./lab.sh up | test | secure | unsecure | status | down
set -euo pipefail
cd "$(dirname "$0")"

CLUSTER="istio-lab"
# A separate kubeconfig, so this lab never touches your other clusters.
export KUBECONFIG="$PWD/.kubeconfig"
# Install only what the lab needs. Do not clean up or remove other Homebrew packages.
export HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_AUTOREMOVE=1

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

install_tools() {
  say "Checking tools"
  have brew || die "Homebrew is missing. Install it from https://brew.sh"
  have kind || brew install kind
  have helm || brew install helm
  have kubectl || brew install kubectl
  have terraform || brew install hashicorp/tap/terraform
}

start_docker() {
  say "Checking Docker"
  if ! docker info >/dev/null 2>&1; then
    open -a Docker 2>/dev/null || true
    echo "Waiting for Docker to start (up to 2 minutes)..."
    for _ in $(seq 1 60); do
      docker info >/dev/null 2>&1 && break
      sleep 2
    done
  fi
  docker info >/dev/null 2>&1 || die "Docker is not running. Open Docker Desktop, then run this again."
  local mem
  mem=$(docker info --format '{{.MemTotal}}')
  if [ "$mem" -lt 5000000000 ]; then
    echo "Note: Docker has under 5 GB of memory. If pods stay Pending, raise it in Docker Desktop > Settings > Resources."
  fi
}

create_cluster() {
  if kind get clusters 2>/dev/null | grep -x "$CLUSTER" >/dev/null; then
    say "Cluster already exists"
    kind export kubeconfig --name "$CLUSTER" --kubeconfig "$KUBECONFIG"
    return
  fi
  for port in 8080 8081; do
    if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
      die "Port $port is in use. Close that program, or change hostPort in kind-config.yaml and lab.sh."
    fi
  done
  say "Creating the cluster"
  kind create cluster --config kind-config.yaml --kubeconfig "$KUBECONFIG" --wait 120s
}

deploy() {
  say "Building the demo app"
  # Newer Docker adds build records that "kind load" can trip on. Older Docker has no such flag.
  if docker build --help 2>&1 | grep -- "--provenance" >/dev/null; then
    docker build --provenance=false -t demo-app:local app
  else
    docker build -t demo-app:local app
  fi
  kind load docker-image demo-app:local --name "$CLUSTER"

  say "Installing NGINX and Istio with Terraform (a few minutes the first time)"
  terraform -chdir=terraform init -input=false
  terraform -chdir=terraform apply -input=false -auto-approve

  say "Deploying the app and routes"
  kubectl apply -f k8s/
  kubectl -n demo rollout status deploy/demo-blue --timeout=180s
  kubectl -n demo rollout status deploy/demo-green --timeout=180s
}

run_test() {
  local seconds="${1:-15}"
  say "Waiting for both paths to answer"
  for url in http://localhost:8080/ http://localhost:8081/; do
    for i in $(seq 1 30); do
      curl -fsS -m 3 "$url" >/dev/null 2>&1 && break
      [ "$i" -eq 30 ] && die "$url is not answering. Run ./lab.sh status and share the output."
      sleep 2
    done
  done
  say "Old path: NGINX"
  python3 scripts/traffic.py http://localhost:8080/ --seconds "$seconds"
  say "New path: Istio"
  python3 scripts/traffic.py http://localhost:8081/ --seconds "$seconds"
}

http_code() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$@" || true; }

# Lock the app down once traffic has moved to Istio. This closes the NGINX path on purpose.
secure() {
  say "Requiring mTLS and allowing only the Istio gateway"
  kubectl apply -f security/
  local nginx istio post
  for _ in $(seq 1 20); do
    nginx=$(http_code http://localhost:8080/)
    istio=$(http_code http://localhost:8081/)
    post=$(http_code -X POST http://localhost:8081/)
    [ "$nginx" != 200 ] && [ "$istio" = 200 ] && [ "$post" = 403 ] && break
    sleep 2
  done
  echo "Istio GET:   $istio (want 200)"
  echo "Istio POST:  $post (want 403)"
  echo "NGINX GET:   $nginx (want anything but 200)"
  if [ "$nginx" = 200 ] || [ "$istio" != 200 ] || [ "$post" != 403 ]; then
    die "Security checks failed. Run ./lab.sh unsecure to go back."
  fi
  say "Locked down. Run ./lab.sh unsecure to reopen the NGINX path."
}

case "${1:-}" in
  up)
    install_tools; start_docker; create_cluster; deploy; run_test 10
    say "Ready.  NGINX: http://localhost:8080   Istio: http://localhost:8081"
    ;;
  test) run_test "${2:-15}" ;;
  secure) secure ;;
  unsecure)
    kubectl delete -f security/ --ignore-not-found
    say "NGINX path reopened"
    ;;
  status)
    kubectl get nodes
    kubectl get pods -A
    kubectl -n demo get ingress,gateway.networking.istio.io,virtualservice
    ;;
  down)
    kind delete cluster --name "$CLUSTER" --kubeconfig "$KUBECONFIG"
    rm -f .kubeconfig terraform/terraform.tfstate terraform/terraform.tfstate.backup
    ;;
  *) echo "Usage: ./lab.sh up | test [seconds] | secure | unsecure | status | down"; exit 1 ;;
esac
