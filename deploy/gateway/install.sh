#!/usr/bin/env bash
set -euo pipefail

context="${1:?사용법: install.sh <kube-context>}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
namespace=envoy-gateway-system

helm upgrade --install eg oci://docker.io/envoyproxy/gateway-helm \
  --kube-context "$context" \
  --namespace "$namespace" --create-namespace \
  --version v1.10.0 \
  --wait --timeout 5m

# 새 클러스터에서는 API가 아래 매니페스트의 리소스 종류를 인식할 때까지 기다린다.
kubectl --context "$context" wait --for=condition=Established --timeout=2m \
  crd/gatewayclasses.gateway.networking.k8s.io crd/envoyproxies.gateway.envoyproxy.io \
  crd/gateways.gateway.networking.k8s.io crd/httproutefilters.gateway.envoyproxy.io \
  crd/httproutes.gateway.networking.k8s.io

kubectl --context "$context" apply \
  -f "$script_dir/gatewayclass.yaml" \
  -f "$script_dir/envoyproxy.yaml" \
  -f "$script_dir/gateway.yaml" \
  -f "$script_dir/health-route.yaml"

kubectl --context "$context" --namespace "$namespace" wait \
  --for=condition=Programmed --timeout=5m gateway/edge
