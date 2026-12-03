#!/usr/bin/env bash
set -euo pipefail

context="${1:?사용법: install.sh <kube-context>}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

helm upgrade --install external-secrets external-secrets \
  --repo https://charts.external-secrets.io \
  --version 2.15.0 \
  --kube-context "$context" \
  --namespace external-secrets \
  --create-namespace \
  -f "$script_dir/values.yaml" \
  --wait --timeout 5m