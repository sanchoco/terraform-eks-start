set -euo pipefail

context="${1:?사용법: install.sh <kube-context>}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

helm repo add argo https://argoproj.github.io/argo-helm

helm upgrade --install argocd argo/argo-cd \
  --kube-context "$context" \
  --namespace argocd --create-namespace \
  --version 10.20.2 \
  -f "$script_dir/values.yaml" \
  --wait --timeout 5m