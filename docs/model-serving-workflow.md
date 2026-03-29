# Model Serving Workflow

## Overview

This document provides a detailed, step-by-step explanation of how model serving works in the TIR Hybrid Architecture, covering the complete request lifecycle from client initiation to response delivery.

## Architecture Components Review

Before diving into the workflow, let's review the key components:

```
┌─────────────────────────────────────────────────────────────────────┐
│                        CLIENT / TIR SDK                            │
└──────────────────────────┬──────────────────────────────────────────┘
                           │ HTTPS Request
┌──────────────────────────▼──────────────────────────────────────────┐
│  kgateway (API Gateway)                                            │
│  ├─ TLS termination                                                │
│  ├─ JWT validation                                                 │
│  ├─ ExtAuth gRPC (quota, billing)                                  │
│  └─ Rate limiting                                                  │
└──────────────────────────┬──────────────────────────────────────────┘
                           │ ext_proc gRPC
┌──────────────────────────▼──────────────────────────────────────────┐
│  llm-d EPP (Endpoint Picker Plugin)                               │
│  ├─ Request analysis & model selection                             │
│  ├─ Pod scoring (queue, GPU, cache)                               │
│  ├─ Optimal endpoint selection                                     │
│  └─ Response: target pod IP                                        │
└──────────────────────────┬──────────────────────────────────────────┘
                           │ Direct pod routing
┌──────────────────────────▼──────────────────────────────────────────┐
│  vLLM Pod (Selected by EPP)                                       │
│  ├─ Request queuing & batching                                     │
│  ├─ Model inference                                                │
│  ├─ Response generation                                             │
│  └─ Metrics emission                                               │
└────────────────────────────────────────────────────────────────────┘
```

## Complete Request Flow

### Phase 1: Client Request Initiation

#### 1.1 Request Preparation

```python
# Client code example
import openai

client = openai.OpenAI(
    api_key="eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9...",  # JWT Token
    base_url="https://api.tir.e2enetworks.com/v1"
)

response = client.chat.completions.create(
    model="llama-3.1-8b",
    messages=[
        {"role": "user", "content": "What is machine learning?"}
    ],
    max_tokens=150,
    temperature=0.7
)
```

**What Happens**:
1. Client constructs OpenAI-compatible request
2. JWT token included in `Authorization: Bearer` header
3. Request body contains model name and parameters
4. HTTPS connection established to gateway

#### 1.2 Request Structure

```json
{
  "method": "POST",
  "url": "https://api.tir.e2enetworks.com/v1/chat/completions",
  "headers": {
    "Authorization": "Bearer eyJhbGciOiJSUzI1NiIs...",
    "Content-Type": "application/json",
    "User-Agent": "openai-python/1.3.0"
  },
  "body": {
    "model": "llama-3.1-8b",
    "messages": [
      {"role": "user", "content": "What is machine learning?"}
    ],
    "max_tokens": 150,
    "temperature": 0.7,
    "stream": false
  }
}
```

### Phase 2: Gateway Processing (kgateway)

#### 2.1 TLS Termination

```yaml
# Gateway configuration
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
spec:
  listeners:
    - name: https
      port: 443
      protocol: HTTPS
      tls:
        mode: Terminate
        certificateRefs:
          - name: tir-inference-tls
```

**Process**:
1. **TLS Handshake**: Client establishes secure connection
2. **Certificate Validation**: Gateway presents TLS certificate
3. **Request Decryption**: HTTPS request decrypted to HTTP
4. **Connection Pooling**: Gateway maintains connection pool

#### 2.2 JWT Token Validation

```yaml
# JWT Auth Policy
apiVersion: gateway.kgateway.dev/v1alpha1
kind: TrafficPolicy
spec:
  jwtAuth:
    providers:
      - name: tir-iam
        issuer: "https://auth.e2enetworks.com"
        audiences: ["tir-inference-api"]
        jwks:
          remoteJWKS:
            url: "https://auth.e2enetworks.com/.well-known/jwks.json"
```

**Validation Steps**:

1. **Token Extraction**:
   ```
   Authorization: Bearer eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJ1c2VyLTEyMyIsInRlYW1faWQiOiJ0ZWFtLTQ1NiIsInByb2plY3RfaWQiOiJwcm9qLTc4OSIsImF1ZCI6InRpci1pbmZlcmVuY2UtYXBpIiwiaXNzIjoiaHR0cHM6Ly9hdXRoLmUyZW5ldHdvcmtzLmNvbSIsImV4cCI6MTY3NzY1MjI4OH0.signature
   ```

2. **Token Parsing**:
   ```json
   {
     "header": {
       "alg": "RS256",
       "typ": "JWT"
     },
     "payload": {
       "sub": "user-123",
       "team_id": "team-456",
       "project_id": "proj-789",
       "aud": "tir-inference-api",
       "iss": "https://auth.e2enetworks.com",
       "exp": 1677652288,
       "iat": 1677648688
     }
   }
   ```

3. **Signature Verification**:
   - Fetch public key from JWKS endpoint
   - Verify token signature using RS256
   - Check expiration and audience

4. **Claims Extraction**:
   ```
   x-user-id: user-123
   x-team-id: team-456
   x-project-id: proj-789
   ```

#### 2.3 External Authorization

```yaml
# ExtAuth Configuration
apiVersion: gateway.kgateway.dev/v1alpha1
kind: GatewayExtension
spec:
  type: ExtAuth
  extAuth:
    grpcService:
      backendRef:
        name: tir-auth-service
        port: 9001
```

**ExtAuth gRPC Call**:

1. **Request to Auth Service**:
   ```protobuf
   service Authorization {
     rpc Check(CheckRequest) returns (CheckResponse);
   }

   message CheckRequest {
     AttributeContext attributes = 1;
   }

   message AttributeContext {
     HttpRequest request = 1;
     map<string, string> headers = 2;
   }
   ```

2. **Auth Service Processing**:
   ```python
   # tir-auth-service logic
   def check_authorization(request):
       user_id = request.headers['x-user-id']
       team_id = request.headers['x-team-id']

       # Check quota
       quota = get_team_quota(team_id)
       usage = get_current_usage(team_id)

       if usage >= quota:
           return CheckResponse(status=PERMISSION_DENIED)

       # Check RBAC
       if not has_model_access(user_id, "llama-3.1-8b"):
           return CheckResponse(status=PERMISSION_DENIED)

       # Update billing
       record_api_call(team_id, user_id, "llama-3.1-8b")

       return CheckResponse(status=OK)
   ```

3. **Response Handling**:
   - `OK`: Continue to next phase
   - `PERMISSION_DENIED`: Return 403 Forbidden
   - `UNAUTHENTICATED`: Return 401 Unauthorized

#### 2.4 Rate Limiting

```yaml
# Rate Limit Policy
apiVersion: gateway.kgateway.dev/v1alpha1
kind: TrafficPolicy
spec:
  rateLimit:
    local:
      tokenBucket:
        maxTokens: 100
        tokensPerFill: 100
        fillInterval: "60s"
```

**Rate Limit Algorithm (Token Bucket)**:

1. **Token Check**: Current tokens available for user/team
2. **Token Consumption**: Consume 1 token for request
3. **Refill Logic**: Add tokens every 60 seconds
4. **Limit Enforcement**: Reject if no tokens available

```python
# Rate limiting logic
def check_rate_limit(user_id):
    bucket = get_token_bucket(user_id)

    if bucket.tokens < 1:
        return RateLimitResponse(
            status=TOO_MANY_REQUESTS,
            retry_after=bucket.refill_time
        )

    bucket.tokens -= 1
    return RateLimitResponse(status=OK)
```

### Phase 3: Route Resolution

#### 3.1 HTTPRoute Matching

```yaml
# HTTP Route Configuration
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
spec:
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /v1
      backendRefs:
        - group: inference.networking.x-k8s.io
          kind: InferencePool
          name: vllm-llama
```

**Route Selection**:
1. **Path Matching**: `/v1/chat/completions` matches `/v1` prefix
2. **Backend Resolution**: Route points to `InferencePool` (not standard Service)
3. **Model Identification**: Extract model name from request body

### Phase 4: Intelligent Routing (llm-d EPP)

#### 4.1 External Processing Call

The gateway makes an ext_proc gRPC call to the EPP:

```protobuf
service ExternalProcessor {
  rpc Process(stream ProcessingRequest) returns (stream ProcessingResponse);
}

message ProcessingRequest {
  oneof request {
    HttpHeaders request_headers = 1;
    HttpBody request_body = 2;
  }
}
```

#### 4.2 Request Analysis

**EPP receives the request and analyzes**:

```go
// EPP processing logic
func (e *EndpointPicker) Process(req *ProcessingRequest) {
    // Extract model name from JSON body
    var chatReq ChatCompletionRequest
    json.Unmarshal(req.HttpBody.Body, &chatReq)

    modelName := chatReq.Model // "llama-3.1-8b"

    // Find corresponding InferencePool
    pool := e.findInferencePool(modelName)

    // Get available endpoints
    endpoints := e.listPoolEndpoints(pool)

    // Score each endpoint
    scores := e.scoreEndpoints(endpoints, req)

    // Select best endpoint
    bestEndpoint := selectBestEndpoint(scores)

    return ProcessingResponse{
        Response: &ProcessingResponse_RequestHeaders{
            RequestHeaders: &HeadersResponse{
                Response: &CommonResponse{
                    Status: CommonResponse_CONTINUE,
                    HeaderMutation: &HeaderMutation{
                        SetHeaders: map[string]string{
                            "x-target-endpoint": bestEndpoint.IP + ":8000",
                        },
                    },
                },
            },
        },
    }
}
```

#### 4.3 Model Name Resolution

**InferenceModel Mapping**:

```yaml
# Model name mapping
apiVersion: inference.networking.x-k8s.io/v1alpha2
kind: InferenceModel
metadata:
  name: llama-3-8b
spec:
  modelName: llama-3.1-8b           # Client request model name
  poolRef:
    name: vllm-llama                # Target pool
```

**Resolution Process**:
1. Client requests `"model": "llama-3.1-8b"`
2. EPP finds InferenceModel with matching `modelName`
3. EPP resolves to `poolRef: vllm-llama`
4. EPP queries pods in the pool

#### 4.4 Pod Discovery

**InferencePool Definition**:

```yaml
apiVersion: inference.networking.x-k8s.io/v1alpha2
kind: InferencePool
metadata:
  name: vllm-llama
spec:
  selector:
    matchLabels:
      app: vllm
      model: llama
  targetPortNumber: 8000
```

**Pod Listing**:

```go
// List pods matching the selector
func (e *EndpointPicker) listPoolEndpoints(poolName string) []Endpoint {
    pool := e.getInferencePool(poolName)

    pods, err := e.k8sClient.CoreV1().Pods(e.namespace).List(ctx, metav1.ListOptions{
        LabelSelector: labels.Set(pool.Spec.Selector.MatchLabels).String(),
    })

    var endpoints []Endpoint
    for _, pod := range pods.Items {
        if pod.Status.Phase == corev1.PodRunning {
            endpoints = append(endpoints, Endpoint{
                IP:   pod.Status.PodIP,
                Port: pool.Spec.TargetPortNumber,
                Pod:  &pod,
            })
        }
    }

    return endpoints
}
```

#### 4.5 Endpoint Scoring

**Multi-Factor Scoring Algorithm**:

```go
type ScoringFactors struct {
    QueueLength        int     // Lower is better
    GPUUtilization     float64 // Lower is better
    CacheHitRate       float64 // Higher is better
    ResponseTime       float64 // Lower is better
    MemoryUtilization  float64 // Lower is better
}

func (e *EndpointPicker) scoreEndpoints(endpoints []Endpoint, req *Request) []ScoredEndpoint {
    var scored []ScoredEndpoint

    for _, endpoint := range endpoints {
        factors := e.getMetrics(endpoint)

        score := calculateScore(factors, req)

        scored = append(scored, ScoredEndpoint{
            Endpoint: endpoint,
            Score:    score,
            Factors:  factors,
        })
    }

    return scored
}

func calculateScore(factors ScoringFactors, req *Request) float64 {
    // Weighted scoring algorithm
    queueScore := 100.0 / (1.0 + float64(factors.QueueLength))
    gpuScore := 100.0 * (1.0 - factors.GPUUtilization)
    cacheScore := 100.0 * factors.CacheHitRate

    // Apply weights from configuration
    totalScore := (queueScore * 2.0) + (gpuScore * 2.0) + (cacheScore * 1.0)

    return totalScore / 5.0
}
```

**Metrics Collection**:

1. **Queue Length**: Scraped from vLLM `/metrics` endpoint
   ```
   vllm_num_requests_waiting{model="llama-3.1-8b"} 3
   ```

2. **GPU Utilization**: From NVIDIA DCGM or pod metrics
   ```
   nvidia_gpu_utilization_gpu{pod="llama-3-8b-server-0"} 0.75
   ```

3. **Cache Hit Rate**: From EPP's prefix cache tracking
   ```
   prefix_cache_hit_rate{pool="vllm-llama"} 0.85
   ```

#### 4.6 Prefix Cache Optimization

**Prefix Cache Scorer**:

```go
func (p *PrefixCacheScorer) Score(endpoint Endpoint, request Request) float64 {
    prompt := extractPrompt(request)
    promptTokens := tokenize(prompt)

    // Check cache for prefix matches
    maxPrefixMatch := 0
    for cachedPrefix := range endpoint.CacheEntries {
        match := longestCommonPrefix(promptTokens, cachedPrefix)
        if match > maxPrefixMatch {
            maxPrefixMatch = match
        }
    }

    // Score based on cache hit potential
    if maxPrefixMatch > p.config.MinPrefixLength {
        hitRatio := float64(maxPrefixMatch) / float64(len(promptTokens))
        return hitRatio * 100.0
    }

    return 0.0
}
```

**Cache Tracking**:

```go
// EPP maintains cache state for each endpoint
type CacheEntry struct {
    PrefixTokens []int
    Frequency    int
    LastUsed     time.Time
}

type EndpointCache struct {
    Entries     map[string]CacheEntry
    Capacity    int
    LRUOrder    []string
}
```

#### 4.7 Best Endpoint Selection

```go
func selectBestEndpoint(scored []ScoredEndpoint) Endpoint {
    if len(scored) == 0 {
        return Endpoint{} // No available endpoints
    }

    // Sort by score (highest first)
    sort.Slice(scored, func(i, j int) bool {
        return scored[i].Score > scored[j].Score
    })

    best := scored[0]

    log.Printf("Selected endpoint %s with score %.2f (queue: %d, gpu: %.2f, cache: %.2f)",
        best.Endpoint.IP,
        best.Score,
        best.Factors.QueueLength,
        best.Factors.GPUUtilization,
        best.Factors.CacheHitRate,
    )

    return best.Endpoint
}
```

#### 4.8 Response to Gateway

**EPP Response**:

```protobuf
message ProcessingResponse {
  oneof response {
    HeadersResponse request_headers = 1;
  }
}

message HeadersResponse {
  CommonResponse response = 1;
}

message CommonResponse {
  HeaderMutation header_mutation = 1;
}

message HeaderMutation {
  map<string, string> set_headers = 1;
}
```

**Actual Response**:
```json
{
  "request_headers": {
    "response": {
      "status": "CONTINUE",
      "header_mutation": {
        "set_headers": {
          "x-target-endpoint": "10.244.1.15:8000",
          "x-selected-pool": "vllm-llama",
          "x-routing-score": "87.5"
        }
      }
    }
  }
}
```

### Phase 5: Request Forwarding

#### 5.1 Dynamic Upstream Selection

The gateway uses the EPP response to route the request:

```yaml
# Envoy configuration (conceptual)
route:
  cluster: dynamic_vllm_cluster
  request_headers_to_add:
    - header:
        key: "Host"
        value: "10.244.1.15:8000"
```

#### 5.2 Direct Pod Connection

**Connection Establishment**:
1. **TCP Connection**: Gateway connects directly to pod IP:port
2. **HTTP/1.1 or HTTP/2**: Reuse connection if available
3. **Request Headers**: Forward original headers plus routing metadata

**Forwarded Request**:
```http
POST /v1/chat/completions HTTP/1.1
Host: 10.244.1.15:8000
Content-Type: application/json
User-Agent: openai-python/1.3.0
x-user-id: user-123
x-team-id: team-456
x-request-id: req-abc123

{
  "model": "llama-3.1-8b",
  "messages": [
    {"role": "user", "content": "What is machine learning?"}
  ],
  "max_tokens": 150,
  "temperature": 0.7
}
```

### Phase 6: vLLM Processing

#### 6.1 Request Reception

**vLLM Server Process**:

```python
# vLLM OpenAI API server
@app.route("/v1/chat/completions", methods=["POST"])
async def create_chat_completion(request: ChatCompletionRequest):
    # Validate request
    if request.model != "llama-3.1-8b":
        raise HTTPException(status_code=400, detail="Model not found")

    # Convert to internal format
    prompt = format_chat_prompt(request.messages)

    # Generate unique request ID
    request_id = generate_request_id()

    # Add to inference queue
    sampling_params = SamplingParams(
        temperature=request.temperature,
        max_tokens=request.max_tokens,
        top_p=request.top_p,
        stop=request.stop,
    )

    # Submit for inference
    results = await engine.generate(prompt, sampling_params, request_id)

    return format_openai_response(results, request)
```

#### 6.2 Request Queuing & Batching

**vLLM Engine Processing**:

```python
class AsyncLLMEngine:
    def __init__(self):
        self.request_queue = asyncio.Queue()
        self.batch_scheduler = BatchScheduler()
        self.model_executor = ModelExecutor()

    async def generate(self, prompt, sampling_params, request_id):
        # Add to queue
        request = InferenceRequest(
            request_id=request_id,
            prompt=prompt,
            sampling_params=sampling_params,
            arrival_time=time.time()
        )

        await self.request_queue.put(request)

        # Wait for completion
        return await self.wait_for_completion(request_id)

    async def batch_processing_loop(self):
        while True:
            # Collect requests for batching
            batch = await self.batch_scheduler.get_next_batch()

            # Execute batch inference
            results = await self.model_executor.execute_batch(batch)

            # Return results to waiting coroutines
            self.complete_requests(results)
```

#### 6.3 Model Inference

**GPU Computation**:

1. **Input Tokenization**:
   ```python
   # Convert text to tokens
   tokens = tokenizer.encode("What is machine learning?")
   # [2061, 374, 5780, 6975, 30]
   ```

2. **Attention Computation**:
   ```python
   # Multi-head self-attention
   query = linear_q(hidden_states)
   key = linear_k(hidden_states)
   value = linear_v(hidden_states)

   attention_scores = torch.matmul(query, key.transpose(-2, -1))
   attention_probs = softmax(attention_scores / sqrt(d_k))
   output = torch.matmul(attention_probs, value)
   ```

3. **KV Cache Management**:
   ```python
   # Store key-value pairs for attention
   class KVCache:
       def __init__(self, max_tokens):
           self.key_cache = torch.zeros(max_tokens, hidden_size)
           self.value_cache = torch.zeros(max_tokens, hidden_size)

       def update(self, layer_idx, key, value, start_pos):
           self.key_cache[start_pos:start_pos+key.size(0)] = key
           self.value_cache[start_pos:start_pos+value.size(0)] = value
   ```

4. **Token Generation**:
   ```python
   # Autoregressive generation
   generated_tokens = []
   for _ in range(max_tokens):
       logits = model_forward(input_ids, kv_cache)
       next_token = sample_token(logits, temperature, top_p)
       generated_tokens.append(next_token)
       input_ids = torch.cat([input_ids, next_token.unsqueeze(0)])

       if next_token == eos_token:
           break
   ```

#### 6.4 Response Generation

**Token Streaming (if enabled)**:

```python
async def stream_generate(self, request):
    async for token_batch in self.engine.generate_stream(request):
        chunk = {
            "id": f"chatcmpl-{request.id}",
            "object": "chat.completion.chunk",
            "created": int(time.time()),
            "model": request.model,
            "choices": [{
                "index": 0,
                "delta": {"content": token_batch.text},
                "finish_reason": token_batch.finish_reason
            }]
        }
        yield f"data: {json.dumps(chunk)}\n\n"

    yield "data: [DONE]\n\n"
```

**Complete Response**:

```python
def format_response(self, results, request):
    return {
        "id": f"chatcmpl-{request.id}",
        "object": "chat.completion",
        "created": int(time.time()),
        "model": request.model,
        "choices": [{
            "index": 0,
            "message": {
                "role": "assistant",
                "content": results.outputs[0].text
            },
            "finish_reason": results.outputs[0].finish_reason
        }],
        "usage": {
            "prompt_tokens": len(results.prompt_token_ids),
            "completion_tokens": len(results.outputs[0].token_ids),
            "total_tokens": len(results.prompt_token_ids) + len(results.outputs[0].token_ids)
        }
    }
```

### Phase 7: Response Path

#### 7.1 vLLM Response

**HTTP Response from Pod**:

```http
HTTP/1.1 200 OK
Content-Type: application/json
x-response-time-ms: 145
x-queue-time-ms: 23
x-inference-time-ms: 122

{
  "id": "chatcmpl-7QyqpwdfhqwajicIEznoc6Q47XAyW",
  "object": "chat.completion",
  "created": 1677652288,
  "model": "llama-3.1-8b",
  "choices": [{
    "index": 0,
    "message": {
      "role": "assistant",
      "content": "Machine learning is a subset of artificial intelligence (AI) that focuses on the development of algorithms and statistical models that enable computer systems to improve their performance on a specific task through experience, without being explicitly programmed for every scenario.\n\nKey characteristics of machine learning include:\n\n1. **Learning from Data**: ML algorithms analyze large datasets to identify patterns, relationships, and trends.\n\n2. **Automatic Improvement**: Systems get better at tasks over time as they process more data.\n\n3. **Prediction and Decision Making**: ML models can make predictions about new, unseen data based on their training."
    },
    "finish_reason": "length"
  }],
  "usage": {
    "prompt_tokens": 12,
    "completion_tokens": 150,
    "total_tokens": 162
  }
}
```

#### 7.2 Gateway Response Processing

**Response Headers Addition**:

```http
HTTP/1.1 200 OK
Content-Type: application/json
x-response-time-ms: 145
x-queue-time-ms: 23
x-inference-time-ms: 122
x-served-by: llama-3-8b-server-0
x-pool: vllm-llama
x-routing-score: 87.5
x-ratelimit-remaining: 99
x-team-id: team-456

{
  "id": "chatcmpl-7QyqpwdfhqwajicIEznoc6Q47XAyW",
  "object": "chat.completion",
  "created": 1677652288,
  "model": "llama-3.1-8b",
  "choices": [{
    "index": 0,
    "message": {
      "role": "assistant",
      "content": "Machine learning is a subset of artificial intelligence..."
    },
    "finish_reason": "length"
  }],
  "usage": {
    "prompt_tokens": 12,
    "completion_tokens": 150,
    "total_tokens": 162
  }
}
```

#### 7.3 Client Response Reception

**Client Processing**:

```python
# Client receives response
response = client.chat.completions.create(...)

print(f"Response: {response.choices[0].message.content}")
print(f"Usage: {response.usage.total_tokens} tokens")
print(f"Model: {response.model}")

# Output:
# Response: Machine learning is a subset of artificial intelligence...
# Usage: 162 tokens
# Model: llama-3.1-8b
```

## Metrics and Monitoring

### Request Tracing

Each request generates comprehensive metrics:

**Gateway Metrics**:
```
tir_gateway_requests_total{status="200",model="llama-3.1-8b"} 1
tir_gateway_request_duration_seconds{model="llama-3.1-8b"} 0.167
tir_gateway_auth_duration_seconds 0.012
```

**EPP Metrics**:
```
tir_epp_routing_decisions_total{pool="vllm-llama",score_bucket="80-90"} 1
tir_epp_endpoint_scores{endpoint="10.244.1.15",pool="vllm-llama"} 87.5
tir_epp_cache_hits_total{pool="vllm-llama"} 0
```

**vLLM Metrics**:
```
vllm_request_success_total{model="llama-3.1-8b"} 1
vllm_request_duration_seconds{model="llama-3.1-8b"} 0.145
vllm_tokens_generated_total{model="llama-3.1-8b"} 150
vllm_queue_size{model="llama-3.1-8b"} 2
```

## Error Handling and Fallbacks

### Failure Scenarios

#### 1. EPP Failure

**Symptom**: EPP pod is down or unresponsive

**Fallback**:
```yaml
# Gateway falls back to round-robin
spec:
  backendRefs:
    - group: ""
      kind: Service  # Fallback to K8s Service
      name: vllm-llama-service
```

#### 2. Target Pod Failure

**Symptom**: Selected pod becomes unhealthy

**Handling**:
1. **Circuit Breaker**: EPP marks endpoint as unhealthy
2. **Retry Logic**: Gateway retries with different endpoint
3. **Health Checks**: Kubernetes removes failed pod from endpoints

#### 3. Model Overload

**Symptom**: All pods have high queue length

**Response**:
1. **Autoscaling**: Kthena scales up replicas
2. **Queue Management**: vLLM applies backpressure
3. **Rate Limiting**: Gateway reduces incoming requests

## Performance Optimizations

### Batching Strategies

**Dynamic Batching**:
```python
class BatchScheduler:
    def __init__(self):
        self.max_batch_size = 32
        self.batch_timeout_ms = 50

    async def get_next_batch(self):
        batch = []
        deadline = time.time() + self.batch_timeout_ms / 1000

        while len(batch) < self.max_batch_size and time.time() < deadline:
            try:
                request = await asyncio.wait_for(
                    self.request_queue.get(),
                    timeout=max(0, deadline - time.time())
                )
                batch.append(request)
            except asyncio.TimeoutError:
                break

        return batch if batch else await self.get_single_request()
```

### Prefix Caching

**Implementation**:
```python
class PrefixCache:
    def __init__(self):
        self.cache = {}  # prefix_hash -> (kv_cache, frequency)
        self.lru_order = []

    def get_prefix_match(self, tokens):
        for length in range(len(tokens), 0, -1):
            prefix = tuple(tokens[:length])
            prefix_hash = hash(prefix)

            if prefix_hash in self.cache:
                kv_cache, freq = self.cache[prefix_hash]
                self.cache[prefix_hash] = (kv_cache, freq + 1)
                self.update_lru(prefix_hash)
                return kv_cache, length

        return None, 0
```

### Connection Pooling

**HTTP Connection Reuse**:
```python
# Gateway maintains connection pools to pods
class PodConnectionPool:
    def __init__(self):
        self.pools = {}  # pod_ip -> connection_pool

    async def get_connection(self, pod_ip):
        if pod_ip not in self.pools:
            self.pools[pod_ip] = aiohttp.ClientSession(
                connector=aiohttp.TCPConnector(limit=100)
            )
        return self.pools[pod_ip]
```

## Conclusion

The TIR Hybrid Architecture provides a sophisticated, multi-layered approach to LLM serving that optimizes for:

1. **Security**: JWT validation and external authorization
2. **Performance**: Intelligent routing and GPU-aware load balancing
3. **Scalability**: Automatic scaling based on demand
4. **Reliability**: Circuit breakers and health checks
5. **Cost Efficiency**: Optimal resource utilization and caching

Each request flows through carefully orchestrated components that work together to deliver fast, reliable, and secure LLM inference at scale.