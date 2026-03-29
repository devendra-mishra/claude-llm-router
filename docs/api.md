# API Documentation

## Overview

The TIR Hybrid LLM Router provides OpenAI-compatible APIs for inference, with additional features for model management and routing control.

## Base URL

```
https://{gateway-ip}/v1
```

## Authentication

### JWT Authentication

All requests must include a valid JWT token in the Authorization header:

```bash
Authorization: Bearer <jwt-token>
```

The JWT token should contain the following claims:
- `sub`: User ID
- `team_id`: Team/organization ID
- `project_id`: Project ID
- `aud`: Must include "tir-inference-api"

### API Key Authentication

Alternative authentication using API keys:

```bash
Authorization: Bearer <api-key>
```

## Inference API

### Chat Completions

Create a chat completion with one of the deployed models.

**Endpoint**: `POST /v1/chat/completions`

**Request Body**:

```json
{
  "model": "llama-3.1-8b",
  "messages": [
    {
      "role": "system",
      "content": "You are a helpful assistant."
    },
    {
      "role": "user",
      "content": "Hello, how are you?"
    }
  ],
  "max_tokens": 150,
  "temperature": 0.7,
  "top_p": 0.9,
  "stream": false
}
```

**Parameters**:
- `model` (string, required): Model identifier (`llama-3.1-8b`, `mistral-7b`, `deepseek-v3`)
- `messages` (array, required): List of messages in the conversation
- `max_tokens` (integer): Maximum tokens to generate (default: 16)
- `temperature` (float): Sampling temperature 0-2 (default: 1.0)
- `top_p` (float): Nucleus sampling parameter (default: 1.0)
- `stream` (boolean): Whether to stream responses (default: false)
- `stop` (string/array): Stop sequences
- `presence_penalty` (float): Presence penalty -2.0 to 2.0
- `frequency_penalty` (float): Frequency penalty -2.0 to 2.0

**Response**:

```json
{
  "id": "chatcmpl-123",
  "object": "chat.completion",
  "created": 1677652288,
  "model": "llama-3.1-8b",
  "choices": [
    {
      "index": 0,
      "message": {
        "role": "assistant",
        "content": "Hello! I'm doing well, thank you for asking. How can I help you today?"
      },
      "finish_reason": "stop"
    }
  ],
  "usage": {
    "prompt_tokens": 20,
    "completion_tokens": 15,
    "total_tokens": 35
  }
}
```

**Streaming Response**:

When `stream: true`, responses are sent as Server-Sent Events:

```
data: {"id":"chatcmpl-123","object":"chat.completion.chunk","created":1677652288,"model":"llama-3.1-8b","choices":[{"index":0,"delta":{"content":"Hello"},"finish_reason":null}]}

data: {"id":"chatcmpl-123","object":"chat.completion.chunk","created":1677652288,"model":"llama-3.1-8b","choices":[{"index":0,"delta":{"content":"!"},"finish_reason":null}]}

data: [DONE]
```

### Text Completions

Generate completions for a prompt.

**Endpoint**: `POST /v1/completions`

**Request Body**:

```json
{
  "model": "llama-3.1-8b",
  "prompt": "The future of AI is",
  "max_tokens": 100,
  "temperature": 0.7
}
```

### Embeddings

Generate embeddings for text input.

**Endpoint**: `POST /v1/embeddings`

**Request Body**:

```json
{
  "model": "llama-3.1-8b",
  "input": "The quick brown fox jumps over the lazy dog"
}
```

**Response**:

```json
{
  "object": "list",
  "data": [
    {
      "object": "embedding",
      "index": 0,
      "embedding": [0.1, 0.2, 0.3, ...]
    }
  ],
  "model": "llama-3.1-8b",
  "usage": {
    "prompt_tokens": 10,
    "total_tokens": 10
  }
}
```

## Model Management API

### List Models

Get available models and their status.

**Endpoint**: `GET /v1/models`

**Response**:

```json
{
  "object": "list",
  "data": [
    {
      "id": "llama-3.1-8b",
      "object": "model",
      "created": 1677652288,
      "owned_by": "tir-platform",
      "permission": [],
      "root": "llama-3.1-8b",
      "parent": null,
      "status": "ready",
      "replicas": {
        "available": 2,
        "ready": 2,
        "updating": 0
      }
    },
    {
      "id": "mistral-7b",
      "object": "model",
      "created": 1677652288,
      "owned_by": "tir-platform",
      "status": "ready",
      "replicas": {
        "available": 1,
        "ready": 1,
        "updating": 0
      }
    }
  ]
}
```

### Get Model Details

Get detailed information about a specific model.

**Endpoint**: `GET /v1/models/{model_id}`

**Response**:

```json
{
  "id": "llama-3.1-8b",
  "object": "model",
  "created": 1677652288,
  "owned_by": "tir-platform",
  "status": "ready",
  "replicas": {
    "available": 2,
    "ready": 2,
    "updating": 0
  },
  "configuration": {
    "max_model_len": 8192,
    "tensor_parallel_size": 1,
    "gpu_memory_utilization": 0.90
  },
  "resources": {
    "gpu_count": 2,
    "memory_gb": 128,
    "cpu_cores": 16
  }
}
```

## Routing API

### Routing Status

Get current routing decisions and pool health.

**Endpoint**: `GET /v1/routing/status`

**Response**:

```json
{
  "pools": [
    {
      "name": "vllm-llama",
      "model": "llama",
      "healthy_endpoints": 2,
      "total_endpoints": 2,
      "average_queue_length": 1.5,
      "average_gpu_utilization": 0.75,
      "cache_hit_rate": 0.85
    }
  ],
  "routing_decisions": {
    "total_requests": 1500,
    "cache_hits": 1275,
    "optimal_routing_ratio": 0.92
  }
}
```

### Force Routing

Force requests to a specific model instance (admin only).

**Endpoint**: `POST /v1/routing/force`

**Request Body**:

```json
{
  "model": "llama-3.1-8b",
  "target_pod": "llama-3-8b-server-0",
  "duration_seconds": 300
}
```

## Health and Metrics

### Health Check

Simple health check endpoint.

**Endpoint**: `GET /v1/health`

**Response**:

```json
{
  "status": "healthy",
  "timestamp": "2023-03-01T12:00:00Z",
  "components": {
    "gateway": "healthy",
    "router": "healthy",
    "models": {
      "llama-3.1-8b": "healthy",
      "mistral-7b": "healthy",
      "deepseek-v3": "healthy"
    }
  }
}
```

### Metrics

Get system metrics (admin only).

**Endpoint**: `GET /v1/metrics`

**Response**:

```json
{
  "requests_per_second": 45.2,
  "average_latency_ms": 150,
  "error_rate": 0.02,
  "gpu_utilization": {
    "llama-pool": 0.78,
    "mistral-pool": 0.65,
    "deepseek-pool": 0.89
  },
  "cache_metrics": {
    "hit_rate": 0.85,
    "memory_usage_gb": 45.2
  }
}
```

## Error Responses

### Error Format

All API errors follow this format:

```json
{
  "error": {
    "message": "The model 'invalid-model' does not exist",
    "type": "invalid_request_error",
    "param": "model",
    "code": "model_not_found"
  }
}
```

### Common Error Codes

- `400 Bad Request`: Invalid request format or parameters
- `401 Unauthorized`: Missing or invalid authentication
- `403 Forbidden`: Insufficient permissions
- `404 Not Found`: Model or resource not found
- `429 Too Many Requests`: Rate limit exceeded
- `500 Internal Server Error`: Server error
- `503 Service Unavailable`: Model temporarily unavailable

## Rate Limits

Default rate limits per tier:
- **Free Tier**: 60 requests/minute
- **Standard Tier**: 100 requests/minute
- **Premium Tier**: 500 requests/minute
- **Enterprise**: Custom limits

Rate limit headers are included in responses:
```
X-RateLimit-Limit: 100
X-RateLimit-Remaining: 95
X-RateLimit-Reset: 1677652348
```

## Examples

### cURL Examples

#### Basic Chat Completion

```bash
curl -X POST "https://gateway-ip/v1/chat/completions" \
  -H "Authorization: Bearer your-jwt-token" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "llama-3.1-8b",
    "messages": [
      {"role": "user", "content": "What is the capital of France?"}
    ],
    "max_tokens": 50
  }'
```

#### Streaming Chat

```bash
curl -X POST "https://gateway-ip/v1/chat/completions" \
  -H "Authorization: Bearer your-jwt-token" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "llama-3.1-8b",
    "messages": [
      {"role": "user", "content": "Tell me a story"}
    ],
    "max_tokens": 200,
    "stream": true
  }' \
  --no-buffer
```

### Python Examples

#### Using OpenAI Library

```python
import openai

client = openai.OpenAI(
    api_key="your-jwt-token",
    base_url="https://gateway-ip/v1"
)

response = client.chat.completions.create(
    model="llama-3.1-8b",
    messages=[
        {"role": "user", "content": "Hello, how are you?"}
    ],
    max_tokens=150,
    temperature=0.7
)

print(response.choices[0].message.content)
```

#### Streaming Example

```python
stream = client.chat.completions.create(
    model="llama-3.1-8b",
    messages=[{"role": "user", "content": "Count to 10"}],
    stream=True
)

for chunk in stream:
    if chunk.choices[0].delta.content is not None:
        print(chunk.choices[0].delta.content, end="")
```

### JavaScript Examples

```javascript
const response = await fetch('https://gateway-ip/v1/chat/completions', {
  method: 'POST',
  headers: {
    'Authorization': 'Bearer your-jwt-token',
    'Content-Type': 'application/json'
  },
  body: JSON.stringify({
    model: 'llama-3.1-8b',
    messages: [
      { role: 'user', content: 'Hello!' }
    ],
    max_tokens: 100
  })
});

const data = await response.json();
console.log(data.choices[0].message.content);
```

## SDKs and Libraries

### Supported SDKs

- **Python**: OpenAI Python library
- **JavaScript**: OpenAI JavaScript library
- **Go**: OpenAI Go library
- **Java**: OpenAI Java library

All OpenAI-compatible SDKs work by setting the base URL to your TIR gateway endpoint.

### TIR SDK

The TIR SDK provides additional features beyond the OpenAI API:

```python
from tir_sdk import TIRClient

client = TIRClient(
    token="your-jwt-token",
    endpoint="https://gateway-ip"
)

# Get model health
health = client.models.health("llama-3.1-8b")

# Get routing metrics
metrics = client.routing.metrics()

# Force routing (admin)
client.routing.force_route("llama-3.1-8b", "specific-pod")
```