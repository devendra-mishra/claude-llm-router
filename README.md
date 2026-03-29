# TIR Hybrid LLM Router

A production-ready Kubernetes deployment for running multiple LLM models with intelligent routing, authentication, and autoscaling using the TIR Hybrid Architecture.

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────┐
│                        CLIENT / TIR SDK                            │
└──────────────────────────┬──────────────────────────────────────────┘
                           │
┌──────────────────────────▼──────────────────────────────────────────┐
│  kgateway                                                          │
│  ├─ TLS termination                                                │
│  ├─ JWT validation (TrafficPolicy.jwtAuth)                         │
│  ├─ API key check (TrafficPolicy.apiKeyAuth)                       │
│  ├─ ExtAuth gRPC → tir-auth-service (quota, RBAC, billing)        │
│  └─ Rate limiting (per-tier)                                       │
└──────────────────────────┬──────────────────────────────────────────┘
                           │ ext_proc
┌──────────────────────────▼──────────────────────────────────────────┐
│  llm-d EPP (Endpoint Picker)                                       │
│  ├─ queue-scorer                                                   │
│  ├─ kv-cache-utilization-scorer                                    │
│  ├─ prefix-cache-scorer (KVEvents from vLLM)                       │
│  ├─ InferencePool selects pods by label: app=vllm, model=<name>    │
│  └─ Returns best pod IP to Envoy                                   │
└──────────────────────────┬──────────────────────────────────────────┘
                           │ direct pod routing
┌──────────────────────────▼──────────────────────────────────────────┐
│  vLLM Pods (managed by Kthena ModelBooster/ModelServing)            │
│  ├─ Prefill workers (compute-heavy, gang-scheduled by Volcano)     │
│  ├─ Decode workers (memory-bound, topology-aware placement)        │
│  └─ LoRA adapter pools (hot-swappable via Kthena)                  │
└────────────────────────────────────────────────────────────────────┘
```

## Components

- **Kthena**: Model lifecycle management (deploy, scale, update)
- **llm-d**: Intelligent request routing with GPU-aware load balancing
- **kgateway**: Authentication, authorization, and rate limiting
- **Volcano**: Gang scheduling for multi-GPU workloads
- **vLLM**: High-performance inference engine

## Quick Start

### Prerequisites

- Kubernetes cluster with GPU nodes
- NVIDIA GPU operator installed
- Helm 3.x
- kubectl configured

### 1. Install the Stack

```bash
cd deployment/scripts
./install-stack.sh
```

This installs:
- Volcano Scheduler
- Kthena Controller
- kgateway
- Gateway API CRDs
- llm-d Inference Scheduler

### 2. Create HuggingFace Token Secret

```bash
kubectl create secret generic hf-token \
  --from-literal=token=YOUR_HF_TOKEN \
  -n tir-inference
```

### 3. Deploy Models and Infrastructure

```bash
./deploy-all.sh
```

This deploys:
- Llama 3.1 8B model
- Mistral 7B model
- DeepSeek V3 model (with prefill/decode disaggregation)
- Intelligent routing configuration
- Authentication and rate limiting
- Monitoring setup

### 4. Verify Deployment

```bash
kubectl get pods -n tir-inference
kubectl get modelbooster -n tir-inference
kubectl get inferencepools -n tir-inference
```

## Directory Structure

```
deployment/
├── scripts/
│   ├── install-stack.sh      # Install base components
│   └── deploy-all.sh         # Deploy complete solution
├── kthena/                   # Model lifecycle management
│   ├── llama-3-8b-model.yaml
│   ├── mistral-7b-model.yaml
│   └── deepseek-v3-pd-model.yaml
├── llm-d/                    # Intelligent routing
│   ├── inference-pools.yaml
│   ├── inference-models.yaml
│   ├── epp-deployment.yaml
│   ├── epp-config.yaml
│   └── rbac.yaml
├── kgateway/                 # Auth & gateway
│   ├── gateway.yaml
│   ├── http-route.yaml
│   ├── jwt-auth.yaml
│   ├── ext-auth.yaml
│   └── rate-limit.yaml
├── observability/            # Monitoring
│   ├── service-monitors.yaml
│   └── pvc.yaml
└── secrets/
    └── hf-token.yaml         # HF token template
```

## Usage

### Making Requests

Once deployed, you can make requests to the inference endpoint:

```bash
# Get gateway IP
GATEWAY_IP=$(kubectl get gateway tir-inference-gateway -n tir-inference -o jsonpath='{.status.addresses[0].value}')

# Make a request
curl -X POST "https://${GATEWAY_IP}/v1/chat/completions" \
  -H "Authorization: Bearer YOUR_JWT_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "llama-3.1-8b",
    "messages": [
      {"role": "user", "content": "Hello, how are you?"}
    ]
  }'
```

### Supported Models

- `llama-3.1-8b` - Meta Llama 3.1 8B Instruct
- `mistral-7b` - Mistral 7B Instruct
- `deepseek-v3` - DeepSeek V3 (with prefill/decode disaggregation)

## Scaling and Management

### Manual Scaling

```bash
# Scale Llama model
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  minReplicas: 4
  maxReplicas: 16
'
```

### Adding LoRA Adapters

```bash
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  loraAdapters:
    - name: customer-support-v2
      adapterURI: hf://my-org/customer-support-lora-v2
      weight: 1
'
```

### Rolling Updates

```bash
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  workers:
    - type: server
      image: vllm/vllm-openai:v0.8.0
'
```

## Monitoring

The deployment includes Prometheus ServiceMonitors for:
- vLLM pod metrics
- EPP routing metrics
- Gateway performance metrics

View metrics in your Prometheus/Grafana setup using the `release: prometheus` label selector.

## Configuration

### GPU Requirements

- **Llama 3.1 8B**: 1x A100/H100 per replica
- **Mistral 7B**: 1x A100/H100 per replica
- **DeepSeek V3**: 4x H100 for prefill, 2x A100 for decode workers

### Storage

Models are cached to a shared PVC (`model-cache-pvc`) with 500Gi capacity. Adjust the storage class and size in `observability/pvc.yaml` as needed.

### Authentication

- JWT tokens validated against `https://auth.e2enetworks.com`
- ExtAuth service handles quota and billing
- Rate limiting: 100 requests per minute (configurable)

## Troubleshooting

### Pod Startup Issues

```bash
kubectl logs -n tir-inference deployment/vllm-llama-epp
kubectl describe modelbooster llama-3-8b -n tir-inference
```

### Routing Issues

```bash
kubectl logs -n kgateway-system deployment/kgateway
kubectl get httproute tir-inference-route -n tir-inference -o yaml
```

### Model Loading Issues

```bash
kubectl logs -l app=vllm -n tir-inference
kubectl get events -n tir-inference --sort-by='.lastTimestamp'
```

## Advanced Features

### Canary Deployments

Deploy a new model version with traffic splitting:

```yaml
apiVersion: inference.networking.x-k8s.io/v1alpha2
kind: InferenceModel
metadata:
  name: llama-3-canary
spec:
  modelName: llama-3.1-8b
  targetModels:
    - name: meta-llama/Llama-3.1-8B-Instruct  # stable - 90%
      weight: 90
    - name: meta-llama/Llama-3.2-8B-Instruct   # canary - 10%
      weight: 10
```

### Prefill/Decode Disaggregation

DeepSeek V3 uses separate pod pools for compute-heavy prefill and memory-bound decode operations, optimized by llm-d's EPP.

## Contributing

1. Fork the repository
2. Create your feature branch
3. Test your changes in a development cluster
4. Submit a pull request

## License

This project is licensed under the MIT License.