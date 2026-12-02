#!/usr/bin/env bash
set -euo pipefail

context="${1:?사용법: install.sh <kube-context>}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

helm repo add jenkins https://charts.jenkins.io
kubectl --context "$context" apply -f "$script_dir/storageclass.yaml"

helm upgrade --install jenkins jenkins/jenkins \
  --kube-context "$context" \
  --namespace jenkins --create-namespace \
  --version 5.14.7 \
  -f "$script_dir/values.yaml" \
  --wait --timeout 10m

# Helm이 생성한 네임스페이스에 댓글 빌드 Pod의 계정을 준비한다.
kubectl --context "$context" --namespace jenkins apply -f "$script_dir/serviceaccount.yaml"
