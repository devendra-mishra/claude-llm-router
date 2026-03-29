# TIR Hybrid Architecture

## Overview

The TIR Hybrid Architecture combines three specialized Kubernetes controllers to create a production-ready LLM inference platform:

- **Kthena**: Model lifecycle management
- **llm-d**: Intelligent request routing
- **kgateway**: Authentication and traffic management

## Architecture Diagram

```mermaid
graph TD
    A[Client/TIR SDK] --> B[kgateway]
    B --> C[llm-d EPP]
    C --> D[vLLM Pods]

    subgraph "Control Plane"
        E[Kthena Controller]
        F[Volcano Scheduler]
    end

    E --> D
    F --> D

    subgraph "kgateway Features"
        B1[TLS Termination]
        B2[JWT Validation]
        B3[ExtAuth gRPC]
        B4[Rate Limiting]
    end

    subgraph "llm-d EPP Features"
        C1[Queue Scorer]
        C2[KV Cache Scorer]
        C3[Prefix Cache Scorer]
        C4[InferencePool Selection]
    end

    subgraph "vLLM Features"
        D1[Prefill Workers]
        D2[Decode Workers]
        D3[LoRA Adapters]
    end
```

## Component Details

### Kthena (Model Lifecycle)

**Purpose**: Manages the complete lifecycle of ML models in Kubernetes

**Key Features**:
- Declarative model deployment via CRDs (ModelBooster, ModelServing)
- Automatic scaling based on inference metrics
- Rolling updates with zero downtime
- LoRA adapter hot-swapping
- Resource optimization and cost management

**CRDs**:
- `ModelBooster`: Simple single-model deployment
- `ModelServing`: Complex multi-role deployments (e.g., prefill/decode)

### llm-d (Intelligent Routing)

**Purpose**: GPU-aware load balancing and request routing

**Key Features**:
- Real-time GPU utilization monitoring
- Prefix cache optimization
- Queue length-based routing
- Prefill/decode workload disaggregation
- Custom scoring algorithms

**Components**:
- **EPP (Endpoint Picker Plugin)**: Makes routing decisions
- **InferencePool**: Groups model pods for routing
- **InferenceModel**: Maps client model names to pools

### kgateway (Traffic Management)

**Purpose**: Enterprise-grade API gateway for ML workloads

**Key Features**:
- JWT token validation
- External authentication (quota, billing, RBAC)
- Per-tenant rate limiting
- TLS termination
- Request/response transformation

**Policies**:
- `TrafficPolicy`: Authentication and rate limiting rules
- `GatewayExtension`: External service integrations

## Request Flow

1. **Client Request**: Client sends request with JWT token
2. **Gateway Processing**:
   - TLS termination
   - JWT validation against TIR IAM
   - ExtAuth call for quota/billing check
   - Rate limiting enforcement
3. **Routing Decision**:
   - llm-d EPP analyzes request
   - Scores available pods based on:
     - Queue length
     - GPU utilization
     - Prefix cache hit rate
   - Selects optimal pod
4. **Model Inference**: vLLM pod processes request
5. **Response**: Response flows back through gateway

## Deployment Patterns

### Standard Model Deployment

```yaml
apiVersion: workload.serving.volcano.sh/v1alpha1
kind: ModelBooster
metadata:
  name: llama-3-8b
spec:
  modelURI: hf://meta-llama/Llama-3.1-8B-Instruct
  minReplicas: 2
  maxReplicas: 8
  workers:
    - type: server
      image: vllm/vllm-openai:latest
      resources:
        nvidia.com/gpu: "1"
```

### Prefill/Decode Disaggregation

```yaml
apiVersion: workload.serving.volcano.sh/v1alpha1
kind: ModelServing
metadata:
  name: deepseek-v3-pd
spec:
  roles:
    - name: prefill        # Compute-heavy
      replicas: 2
      resources:
        nvidia.com/gpu: "4"
    - name: decode         # Memory-bound
      replicas: 4
      resources:
        nvidia.com/gpu: "2"
```

## Scaling Strategies

### Horizontal Pod Autoscaling

Kthena automatically scales based on:
- `vllm_num_requests_waiting` metric
- GPU utilization
- Custom business metrics

### Gang Scheduling

Volcano scheduler ensures:
- All GPUs for tensor parallel jobs allocated atomically
- Topology-aware placement (same rack/node for RDMA)
- Resource fragmentation prevention

### Cost Optimization

- Automatic scale-down during low traffic
- Mixed instance types (H100 for prefill, A100 for decode)
- Shared model caching across replicas

## Security Model

### Authentication Flow

1. Client includes JWT in `Authorization: Bearer <token>` header
2. kgateway validates JWT against TIR IAM JWKS endpoint
3. Claims extracted to headers (`x-user-id`, `x-team-id`, etc.)
4. ExtAuth service called with headers for quota/billing check

### Authorization

- **RBAC**: Role-based access via ExtAuth service
- **Quota Management**: Per-team request limits
- **Billing Integration**: Usage tracking and cost allocation

## Monitoring & Observability

### Metrics Collection

- **vLLM Metrics**: Request latency, throughput, GPU utilization
- **EPP Metrics**: Routing decisions, cache hit rates
- **Gateway Metrics**: Authentication, rate limiting, errors

### Alerting

Key alerts:
- Model pod down
- High inference latency
- GPU utilization anomalies
- Authentication failures

## High Availability

### Component Redundancy

- Multiple EPP replicas for routing
- Multi-zone model pod deployment
- Gateway load balancing

### Failure Handling

- Automatic pod restart on failure
- Circuit breaker for unhealthy endpoints
- Graceful degradation during maintenance

## Performance Characteristics

### Latency

- **P50**: <100ms (excluding model inference)
- **P99**: <500ms (including cold starts)

### Throughput

- **Single H100**: ~2000 tokens/sec (Llama 7B)
- **Prefill/Decode**: 3x throughput improvement for long sequences

### Resource Utilization

- **GPU**: 85-95% utilization during peak
- **Memory**: Optimal batching reduces memory fragmentation
- **Network**: RDMA for multi-GPU tensor parallelism

## Best Practices

### Model Deployment

1. Use shared PVC for model caching
2. Set appropriate resource requests/limits
3. Configure readiness probes for health checks
4. Use topology-aware scheduling for multi-GPU models

### Routing Configuration

1. Tune EPP scorer weights based on workload
2. Monitor prefix cache hit rates
3. Configure appropriate batch sizes
4. Use separate pools for different model sizes

### Security

1. Rotate JWT signing keys regularly
2. Monitor authentication metrics
3. Implement proper network policies
4. Use least-privilege RBAC rules