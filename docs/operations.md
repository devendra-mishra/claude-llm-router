# Operations Guide

## Day 1 Operations

### Initial Deployment

1. **Prerequisites Check**
   ```bash
   # Verify Kubernetes cluster
   kubectl version --short
   kubectl get nodes

   # Check GPU nodes
   kubectl get nodes -l node.kubernetes.io/instance-type
   nvidia-smi
   ```

2. **Install Stack**
   ```bash
   cd deployment/scripts
   ./install-stack.sh
   ```

3. **Verify Installation**
   ```bash
   kubectl get pods -n volcano-system
   kubectl get pods -n kthena-system
   kubectl get pods -n kgateway-system
   ```

4. **Deploy Models**
   ```bash
   # Create HF token secret
   kubectl create secret generic hf-token \
     --from-literal=token=YOUR_TOKEN \
     -n tir-inference

   # Deploy everything
   ./deploy-all.sh
   ```

### Health Checks

```bash
# Check model pods
kubectl get modelbooster -n tir-inference
kubectl get pods -l app=vllm -n tir-inference

# Check routing
kubectl get inferencepools -n tir-inference
kubectl get inferencemodels -n tir-inference

# Check gateway
kubectl get gateway -n tir-inference
kubectl get httproute -n tir-inference
```

## Day 2 Operations

### Scaling Operations

#### Manual Scaling

```bash
# Scale Llama model up
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  minReplicas: 4
  maxReplicas: 12
'

# Scale down during maintenance
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  minReplicas: 0
  maxReplicas: 0
'
```

#### Autoscaling Tuning

```bash
# Adjust scaling sensitivity
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  autoscalingPolicy:
    behavior:
      scaleUp:
        stabilizationWindowSeconds: 30    # Scale up faster
      scaleDown:
        stabilizationWindowSeconds: 600   # Scale down slower
'
```

### Model Updates

#### Rolling Update

```bash
# Update vLLM version
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  workers:
    - type: server
      image: vllm/vllm-openai:v0.8.0
'

# Monitor rollout
kubectl rollout status deployment -l app=vllm -n tir-inference
```

#### LoRA Adapter Management

```bash
# Add new LoRA adapter
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  loraAdapters:
    - name: customer-support-v3
      adapterURI: hf://company/customer-support-v3
      weight: 1
'

# Remove LoRA adapter
kubectl patch modelbooster llama-3-8b -n tir-inference --type json -p '[
  {"op": "remove", "path": "/spec/loraAdapters/0"}
]'
```

### Configuration Changes

#### Update EPP Scoring

```bash
# Modify routing weights
kubectl patch configmap epp-scorer-config -n tir-inference --type merge -p '
data:
  config.yaml: |
    schedulingProfiles:
      - name: default
        plugins:
          - pluginRef: queue-scorer
            weight: 3          # Increase queue weight
          - pluginRef: kv-cache-utilization-scorer
            weight: 1          # Decrease cache weight
          - pluginRef: prefix-cache-scorer
            weight: 1
'

# Restart EPP to pick up changes
kubectl rollout restart deployment vllm-llama-epp -n tir-inference
```

#### Update Rate Limits

```bash
# Increase rate limit for premium tier
kubectl patch trafficpolicy tir-rate-limit -n tir-inference --type merge -p '
spec:
  rateLimit:
    local:
      tokenBucket:
        maxTokens: 200        # Increase from 100
        tokensPerFill: 200
'
```

### Monitoring & Troubleshooting

#### Check Model Health

```bash
# View model status
kubectl describe modelbooster llama-3-8b -n tir-inference

# Check pod logs
kubectl logs -l app=vllm,model=llama -n tir-inference --tail=100

# Check resource usage
kubectl top pods -l app=vllm -n tir-inference
```

#### Routing Issues

```bash
# Check EPP logs
kubectl logs deployment/vllm-llama-epp -n tir-inference

# Check inference pool status
kubectl describe inferencepool vllm-llama -n tir-inference

# Test routing manually
kubectl port-forward deployment/vllm-llama-epp -n tir-inference 9002:9002
# Use gRPC client to test EPP
```

#### Gateway Issues

```bash
# Check gateway status
kubectl describe gateway tir-inference-gateway -n tir-inference

# Check auth issues
kubectl logs -n kgateway-system deployment/kgateway

# Test auth bypass (development only)
kubectl patch trafficpolicy tir-jwt-auth -n tir-inference --type json -p '[
  {"op": "remove", "path": "/spec/jwtAuth"}
]'
```

### Backup & Recovery

#### Backup Configurations

```bash
# Export all resources
kubectl get modelbooster -n tir-inference -o yaml > backup/models.yaml
kubectl get inferencepools -n tir-inference -o yaml > backup/pools.yaml
kubectl get gateway -n tir-inference -o yaml > backup/gateway.yaml
kubectl get configmaps -n tir-inference -o yaml > backup/configs.yaml
```

#### Recovery

```bash
# Restore from backup
kubectl apply -f backup/
kubectl create secret generic hf-token \
  --from-literal=token=YOUR_TOKEN \
  -n tir-inference
```

### Performance Optimization

#### GPU Utilization

```bash
# Check GPU utilization
kubectl exec -n tir-inference deployment/llama-3-8b -- nvidia-smi

# Adjust batch size for better utilization
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  workers:
    - type: server
      config:
        max-num-seqs: "128"        # Increase batch size
        gpu-memory-utilization: "0.95"  # Use more GPU memory
'
```

#### Memory Optimization

```bash
# Enable KV cache quantization
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  workers:
    - type: server
      config:
        kv-cache-dtype: "fp8"      # Use FP8 for KV cache
'
```

### Canary Deployments

#### Deploy Canary Version

```yaml
# canary-model.yaml
apiVersion: inference.networking.x-k8s.io/v1alpha2
kind: InferenceModel
metadata:
  name: llama-3-canary
  namespace: tir-inference
spec:
  modelName: llama-3.1-8b
  criticality: Standard
  poolRef:
    name: vllm-llama
  targetModels:
    - name: meta-llama/Llama-3.1-8B-Instruct     # stable - 90%
      weight: 90
    - name: meta-llama/Llama-3.2-8B-Instruct      # canary - 10%
      weight: 10
```

```bash
kubectl apply -f canary-model.yaml
```

#### Monitor Canary

```bash
# Check canary metrics
kubectl logs -l app=vllm,model=llama -n tir-inference | grep "Llama-3.2"

# Gradually increase canary traffic
kubectl patch inferencemodel llama-3-canary -n tir-inference --type merge -p '
spec:
  targetModels:
    - name: meta-llama/Llama-3.1-8B-Instruct
      weight: 50
    - name: meta-llama/Llama-3.2-8B-Instruct
      weight: 50
'
```

#### Rollback Canary

```bash
# Quick rollback
kubectl patch inferencemodel llama-3-canary -n tir-inference --type merge -p '
spec:
  targetModels:
    - name: meta-llama/Llama-3.1-8B-Instruct
      weight: 100
    - name: meta-llama/Llama-3.2-8B-Instruct
      weight: 0
'
```

### Maintenance Windows

#### Planned Maintenance

```bash
# 1. Scale down non-critical models
kubectl patch modelbooster mistral-7b -n tir-inference --type merge -p '
spec:
  minReplicas: 0
'

# 2. Drain GPU nodes
kubectl drain gpu-node-1 --ignore-daemonsets

# 3. Perform maintenance (OS updates, driver updates, etc.)

# 4. Uncordon nodes
kubectl uncordon gpu-node-1

# 5. Scale back up
kubectl patch modelbooster mistral-7b -n tir-inference --type merge -p '
spec:
  minReplicas: 1
'
```

#### Emergency Procedures

```bash
# Circuit breaker - stop all traffic
kubectl patch httproute tir-inference-route -n tir-inference --type json -p '[
  {"op": "replace", "path": "/spec/rules/0/backendRefs", "value": []}
]'

# Emergency scale down
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  minReplicas: 0
  maxReplicas: 0
'

# Check cluster resources
kubectl top nodes
kubectl describe nodes | grep -A5 "Allocated resources"
```

### Cost Management

#### Resource Optimization

```bash
# Check resource usage
kubectl top pods -n tir-inference --containers

# Optimize resource requests
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  workers:
    - type: server
      resources:
        requests:
          cpu: "2"              # Reduce CPU request
          memory: "24Gi"        # Reduce memory request
'
```

#### Scheduled Scaling

```yaml
# Create CronJob for night-time scale down
apiVersion: batch/v1
kind: CronJob
metadata:
  name: scale-down-night
  namespace: tir-inference
spec:
  schedule: "0 22 * * *"  # 10 PM
  jobTemplate:
    spec:
      template:
        spec:
          containers:
          - name: scaler
            image: bitnami/kubectl
            command:
            - /bin/sh
            - -c
            - kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '{"spec":{"minReplicas":1}}'
```