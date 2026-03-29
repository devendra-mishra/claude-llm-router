#!/bin/bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-tir-inference}"

echo "=== Deploying TIR Hybrid Architecture ==="

echo "1. Creating namespace and secrets..."
kubectl create namespace ${NAMESPACE} || true
echo "Please create your HuggingFace token secret:"
echo "kubectl create secret generic hf-token --from-literal=token=YOUR_HF_TOKEN -n ${NAMESPACE}"
read -p "Press Enter after creating the HF token secret..."

echo "2. Deploying Kthena models..."
kubectl apply -f ../kthena/

echo "3. Deploying llm-d routing..."
kubectl apply -f ../llm-d/

echo "4. Deploying kgateway auth & routing..."
kubectl apply -f ../kgateway/

echo "5. Deploying observability..."
kubectl apply -f ../observability/

echo "=== Deployment complete! ==="
echo "Check deployment status:"
echo "kubectl get pods -n ${NAMESPACE}"
echo "kubectl get modelbooster -n ${NAMESPACE}"
echo "kubectl get inferencepools -n ${NAMESPACE}"