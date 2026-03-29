#!/bin/bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-tir-inference}"

echo "=== 1. Install Volcano Scheduler ==="
helm repo add volcano-sh https://volcano-sh.github.io/helm-charts
helm repo update
helm install volcano volcano-sh/volcano \
  -n volcano-system --create-namespace \
  --set scheduler.plugins.gang.enabled=true \
  --set scheduler.plugins.topology.enabled=true

echo "=== 2. Install Kthena (controller-manager only, no router) ==="
helm install kthena oci://ghcr.io/volcano-sh/charts/kthena \
  --version v0.3.0 \
  --namespace kthena-system --create-namespace \
  --set router.enabled=false  # We use llm-d EPP instead

echo "=== 3. Install kgateway ==="
helm install kgateway oci://ghcr.io/kgateway-dev/charts/kgateway \
  --namespace kgateway-system --create-namespace

echo "=== 4. Install Gateway API + Inference Extension CRDs ==="
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.3.0/standard-install.yaml
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api-inference-extension/releases/latest/download/manifests.yaml

echo "=== 5. Install llm-d Inference Scheduler (EPP) ==="
helm repo add llm-d-infra https://llm-d-incubation.github.io/llm-d-infra/
helm repo update

echo "=== 6. Create namespace ==="
kubectl create namespace ${NAMESPACE} || true

echo "=== Stack installed. Deploy models with kthena-models.yaml ==="