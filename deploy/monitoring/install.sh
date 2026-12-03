#!/usr/bin/env bash
set -euo pipefail

context="${1:?사용법: install.sh <kube-context>}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

helm upgrade --install monitoring \
  oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack \
  --version 94.4.0 \
  --kube-context "$context" \
  --namespace monitoring \
  --create-namespace \
  -f deploy/monitoring/values.yaml \
  --wait --timeout 10m