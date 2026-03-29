# Troubleshooting Guide

## Common Issues

### Model Pod Issues

#### Pods Stuck in Pending

**Symptoms**:
```bash
kubectl get pods -n tir-inference
NAME                    READY   STATUS    RESTARTS   AGE
llama-3-8b-server-0     0/1     Pending   0          5m
```

**Causes & Solutions**:

1. **Insufficient GPU Resources**
   ```bash
   # Check GPU availability
   kubectl describe nodes | grep nvidia.com/gpu
   kubectl get nodes -o custom-columns=NAME:.metadata.name,GPU:.status.allocatable."nvidia\.com/gpu"

   # Solution: Add more GPU nodes or reduce resource requests
   kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
   spec:
     workers:
       - type: server
         resources:
           requests:
             nvidia.com/gpu: "1"
   '
   ```

2. **Node Selector Mismatch**
   ```bash
   # Check node labels
   kubectl get nodes --show-labels | grep gpu

   # Fix node selector in ModelBooster
   kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
   spec:
     workers:
       - type: server
         nodeSelector:
           node.kubernetes.io/instance-type: "g4dn.xlarge"
   '
   ```

3. **PVC Mount Issues**
   ```bash
   # Check PVC status
   kubectl get pvc model-cache-pvc -n tir-inference

   # Recreate PVC if needed
   kubectl delete pvc model-cache-pvc -n tir-inference
   kubectl apply -f deployment/observability/pvc.yaml
   ```

#### Pods CrashLoopBackOff

**Symptoms**:
```bash
llama-3-8b-server-0     0/1     CrashLoopBackOff   3          5m
```

**Diagnosis**:
```bash
# Check pod logs
kubectl logs llama-3-8b-server-0 -n tir-inference --previous

# Check pod events
kubectl describe pod llama-3-8b-server-0 -n tir-inference
```

**Common Causes**:

1. **Invalid HuggingFace Token**
   ```bash
   # Check secret
   kubectl get secret hf-token -n tir-inference -o yaml

   # Recreate with valid token
   kubectl delete secret hf-token -n tir-inference
   kubectl create secret generic hf-token \
     --from-literal=token=YOUR_VALID_TOKEN \
     -n tir-inference
   ```

2. **Out of Memory**
   ```bash
   # Check logs for OOM errors
   kubectl logs llama-3-8b-server-0 -n tir-inference | grep -i "memory\|oom"

   # Increase memory limits
   kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
   spec:
     workers:
       - type: server
         resources:
           limits:
             memory: "48Gi"
   '
   ```

3. **Model Download Failures**
   ```bash
   # Check for download errors
   kubectl logs llama-3-8b-server-0 -n tir-inference | grep -i "download\|404\|403"

   # Verify model URI
   kubectl get modelbooster llama-3-8b -n tir-inference -o yaml | grep modelURI
   ```

### Routing Issues

#### Requests Not Reaching Models

**Symptoms**:
- 503 Service Unavailable errors
- Requests timing out

**Diagnosis**:
```bash
# Check InferencePool status
kubectl get inferencepools -n tir-inference
kubectl describe inferencepool vllm-llama -n tir-inference

# Check EPP logs
kubectl logs deployment/vllm-llama-epp -n tir-inference

# Check gateway logs
kubectl logs -n kgateway-system deployment/kgateway
```

**Solutions**:

1. **No Healthy Endpoints**
   ```bash
   # Check if model pods are ready
   kubectl get pods -l app=vllm,model=llama -n tir-inference

   # Wait for pods to become ready or troubleshoot pod issues
   kubectl wait --for=condition=Ready pod -l app=vllm,model=llama -n tir-inference --timeout=300s
   ```

2. **EPP Not Finding Pods**
   ```bash
   # Check label selectors match
   kubectl get pods -l app=vllm,model=llama -n tir-inference --show-labels
   kubectl get inferencepool vllm-llama -n tir-inference -o yaml | grep -A5 selector

   # Fix label mismatch
   kubectl patch inferencepool vllm-llama -n tir-inference --type merge -p '
   spec:
     selector:
       matchLabels:
         app: vllm
         model: llama
   '
   ```

3. **EPP RBAC Issues**
   ```bash
   # Check RBAC permissions
   kubectl auth can-i list pods --as=system:serviceaccount:tir-inference:llm-d-epp -n tir-inference

   # Apply RBAC if missing
   kubectl apply -f deployment/llm-d/rbac.yaml
   ```

#### Model Routing Incorrect

**Symptoms**:
- Wrong model responding to requests
- Load balancing not working

**Diagnosis**:
```bash
# Check InferenceModel mappings
kubectl get inferencemodels -n tir-inference -o yaml

# Test model selection
curl -X POST "https://gateway-ip/v1/chat/completions" \
  -H "Authorization: Bearer token" \
  -H "Content-Type: application/json" \
  -d '{"model": "llama-3.1-8b", "messages": [{"role": "user", "content": "test"}]}'
```

**Solutions**:

1. **Incorrect Model Name Mapping**
   ```bash
   # Fix model name in InferenceModel
   kubectl patch inferencemodel llama-3-8b -n tir-inference --type merge -p '
   spec:
     modelName: "llama-3.1-8b"
   '
   ```

2. **Pool Reference Issues**
   ```bash
   # Check pool reference
   kubectl get inferencemodel llama-3-8b -n tir-inference -o yaml | grep -A5 poolRef

   # Fix pool reference
   kubectl patch inferencemodel llama-3-8b -n tir-inference --type merge -p '
   spec:
     poolRef:
       name: vllm-llama
   '
   ```

### Authentication Issues

#### JWT Validation Failures

**Symptoms**:
- 401 Unauthorized errors
- "Invalid token" messages

**Diagnosis**:
```bash
# Check JWT policy
kubectl get trafficpolicy tir-jwt-auth -n tir-inference -o yaml

# Check gateway logs for auth errors
kubectl logs -n kgateway-system deployment/kgateway | grep -i "jwt\|auth"
```

**Solutions**:

1. **Invalid Issuer/Audience**
   ```bash
   # Update JWT configuration
   kubectl patch trafficpolicy tir-jwt-auth -n tir-inference --type merge -p '
   spec:
     jwtAuth:
       providers:
         - name: tir-iam
           issuer: "https://your-correct-issuer.com"
           audiences:
             - "your-correct-audience"
   '
   ```

2. **JWKS Endpoint Issues**
   ```bash
   # Test JWKS endpoint
   curl https://auth.e2enetworks.com/.well-known/jwks.json

   # Update JWKS URL if needed
   kubectl patch trafficpolicy tir-jwt-auth -n tir-inference --type merge -p '
   spec:
     jwtAuth:
       providers:
         - name: tir-iam
           jwks:
             remoteJWKS:
               url: "https://correct-jwks-url.com/.well-known/jwks.json"
   '
   ```

#### ExtAuth Service Issues

**Symptoms**:
- 403 Forbidden errors
- "External auth failed" messages

**Diagnosis**:
```bash
# Check ExtAuth configuration
kubectl get gatewayextension tir-ext-auth -n tir-inference -o yaml

# Check if auth service exists
kubectl get service tir-auth-service -n tir-inference
```

**Solutions**:

1. **Missing Auth Service**
   ```bash
   # Deploy auth service (example)
   kubectl apply -f - <<EOF
   apiVersion: apps/v1
   kind: Deployment
   metadata:
     name: tir-auth-service
     namespace: tir-inference
   spec:
     replicas: 2
     selector:
       matchLabels:
         app: tir-auth-service
     template:
       metadata:
         labels:
           app: tir-auth-service
       spec:
         containers:
         - name: auth-service
           image: your-org/tir-auth-service:latest
           ports:
           - containerPort: 9001
   ---
   apiVersion: v1
   kind: Service
   metadata:
     name: tir-auth-service
     namespace: tir-inference
   spec:
     selector:
       app: tir-auth-service
     ports:
     - port: 9001
   EOF
   ```

2. **Service Connectivity Issues**
   ```bash
   # Test service connectivity from gateway pod
   kubectl exec -n kgateway-system deployment/kgateway -- \
     curl -v tir-auth-service.tir-inference.svc.cluster.local:9001/health
   ```

### Performance Issues

#### High Latency

**Symptoms**:
- Requests taking >5 seconds
- Timeout errors

**Diagnosis**:
```bash
# Check EPP metrics
kubectl port-forward deployment/vllm-llama-epp -n tir-inference 9090:9090 &
curl localhost:9090/metrics | grep -E "(routing|latency)"

# Check vLLM metrics
kubectl port-forward -n tir-inference svc/llama-3-8b-server 8000:8000 &
curl localhost:8000/metrics | grep -E "(queue|latency)"
```

**Solutions**:

1. **High Queue Length**
   ```bash
   # Scale up model replicas
   kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
   spec:
     minReplicas: 4
   '

   # Adjust EPP scoring to prioritize less busy pods
   kubectl patch configmap epp-scorer-config -n tir-inference --type merge -p '
   data:
     config.yaml: |
       schedulingProfiles:
         - name: default
           plugins:
             - pluginRef: queue-scorer
               weight: 4  # Increase queue weight
   '
   ```

2. **Poor Cache Hit Rate**
   ```bash
   # Check prefix cache metrics
   kubectl logs deployment/vllm-llama-epp -n tir-inference | grep "cache_hit"

   # Tune cache parameters
   kubectl patch configmap epp-scorer-config -n tir-inference --type merge -p '
   data:
     config.yaml: |
       plugins:
         - type: prefix-cache-scorer
           parameters:
             maxPrefixBlocksToMatch: 512  # Increase cache size
   '
   ```

3. **GPU Utilization Issues**
   ```bash
   # Check GPU utilization
   kubectl exec -n tir-inference deployment/llama-3-8b -- nvidia-smi

   # Optimize batch size
   kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
   spec:
     workers:
       - type: server
         config:
           max-num-seqs: "64"  # Adjust batch size
   '
   ```

#### Memory Issues

**Symptoms**:
- OOMKilled pods
- Swap usage increasing

**Solutions**:
```bash
# Increase memory limits
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  workers:
    - type: server
      resources:
        limits:
          memory: "64Gi"
'

# Enable memory optimization
kubectl patch modelbooster llama-3-8b -n tir-inference --type merge -p '
spec:
  workers:
    - type: server
      config:
        gpu-memory-utilization: "0.85"  # Reduce GPU memory usage
        kv-cache-dtype: "fp8"           # Use lower precision
'
```

### Network Issues

#### Service Discovery Problems

**Symptoms**:
- Services not found
- DNS resolution failures

**Diagnosis**:
```bash
# Test DNS resolution
kubectl run -i --tty debug --image=busybox --restart=Never -- nslookup tir-inference-gateway.tir-inference.svc.cluster.local

# Check service endpoints
kubectl get endpoints -n tir-inference
```

**Solutions**:
```bash
# Recreate services
kubectl delete service vllm-llama-epp -n tir-inference
kubectl apply -f deployment/llm-d/epp-deployment.yaml

# Check CoreDNS
kubectl get pods -n kube-system | grep coredns
kubectl logs -n kube-system deployment/coredns
```

#### Ingress/Gateway Issues

**Symptoms**:
- Gateway not accessible externally
- SSL/TLS errors

**Diagnosis**:
```bash
# Check gateway status
kubectl get gateway tir-inference-gateway -n tir-inference -o yaml

# Check certificate
kubectl get secret tir-inference-tls -n tir-inference
```

**Solutions**:

1. **Missing TLS Certificate**
   ```bash
   # Create self-signed certificate (dev only)
   kubectl create secret tls tir-inference-tls \
     --cert=path/to/cert.crt \
     --key=path/to/cert.key \
     -n tir-inference
   ```

2. **Load Balancer Issues**
   ```bash
   # Check load balancer service
   kubectl get service -n kgateway-system

   # Check node ports if using NodePort
   kubectl get service -n kgateway-system -o yaml | grep nodePort
   ```

## Monitoring Commands

### Resource Usage
```bash
# Pod resource usage
kubectl top pods -n tir-inference --containers

# Node resource usage
kubectl top nodes

# GPU usage
kubectl exec -n tir-inference deployment/llama-3-8b -- nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv
```

### Performance Metrics
```bash
# EPP routing metrics
kubectl port-forward deployment/vllm-llama-epp -n tir-inference 9090:9090
curl localhost:9090/metrics

# vLLM metrics
kubectl port-forward -n tir-inference pod/llama-3-8b-server-0 8000:8000
curl localhost:8000/metrics

# Gateway metrics
kubectl port-forward -n kgateway-system deployment/kgateway 9901:9901
curl localhost:9901/stats
```

### Health Checks
```bash
# Overall system health
kubectl get pods -n tir-inference
kubectl get modelbooster -n tir-inference
kubectl get inferencepools -n tir-inference

# Component health
kubectl exec -n tir-inference deployment/vllm-llama-epp -- curl localhost:9090/health
kubectl exec -n tir-inference pod/llama-3-8b-server-0 -- curl localhost:8000/health
```

## Emergency Procedures

### Circuit Breaker
```bash
# Stop all traffic immediately
kubectl patch httproute tir-inference-route -n tir-inference --type json -p '[
  {"op": "replace", "path": "/spec/rules", "value": []}
]'

# Restore traffic
kubectl patch httproute tir-inference-route -n tir-inference --type json -p '[
  {"op": "replace", "path": "/spec/rules", "value": [
    {
      "matches": [{"path": {"type": "PathPrefix", "value": "/v1"}}],
      "backendRefs": [{"group": "inference.networking.x-k8s.io", "kind": "InferencePool", "name": "vllm-llama"}]
    }
  ]}
]'
```

### Emergency Scale Down
```bash
# Scale down all models
for model in llama-3-8b mistral-7b; do
  kubectl patch modelbooster $model -n tir-inference --type merge -p '
  spec:
    minReplicas: 0
    maxReplicas: 0
  '
done
```

### Resource Cleanup
```bash
# Clean up failed pods
kubectl delete pods -n tir-inference --field-selector=status.phase=Failed

# Clean up completed jobs
kubectl delete jobs -n tir-inference --field-selector=status.successful=1

# Force delete stuck pods
kubectl delete pod STUCK_POD_NAME -n tir-inference --grace-period=0 --force
```

## Getting Help

### Collecting Debug Information
```bash
#!/bin/bash
# debug-collect.sh

NAMESPACE="tir-inference"
OUTPUT_DIR="debug-$(date +%Y%m%d-%H%M%S)"
mkdir -p $OUTPUT_DIR

# Cluster info
kubectl cluster-info > $OUTPUT_DIR/cluster-info.txt
kubectl version > $OUTPUT_DIR/version.txt
kubectl get nodes -o wide > $OUTPUT_DIR/nodes.txt

# Resource status
kubectl get all -n $NAMESPACE > $OUTPUT_DIR/resources.txt
kubectl get modelbooster -n $NAMESPACE -o yaml > $OUTPUT_DIR/models.yaml
kubectl get inferencepools -n $NAMESPACE -o yaml > $OUTPUT_DIR/pools.yaml
kubectl get gateway -n $NAMESPACE -o yaml > $OUTPUT_DIR/gateway.yaml

# Logs
kubectl logs -n $NAMESPACE deployment/vllm-llama-epp > $OUTPUT_DIR/epp-logs.txt
kubectl logs -n kgateway-system deployment/kgateway > $OUTPUT_DIR/gateway-logs.txt

# Events
kubectl get events -n $NAMESPACE --sort-by='.lastTimestamp' > $OUTPUT_DIR/events.txt

echo "Debug info collected in $OUTPUT_DIR/"
```

### Support Channels
- GitHub Issues: Report bugs and feature requests
- Slack: Real-time community support
- Documentation: Check latest docs for updates
- Professional Support: Contact TIR support team