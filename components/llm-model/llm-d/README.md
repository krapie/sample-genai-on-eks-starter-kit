# llm-d Integration (EPP + P/D Disaggregation)

A/B comparison of standard vLLM (round-robin) vs llm-d (intelligent scheduling + P/D disaggregation) using the same model: `Qwen/Qwen3-32B-FP8`.

## Prerequisites

- [Helm](https://helm.sh/docs/intro/install/) and [Helmfile](https://helmfile.readthedocs.io/en/latest/#installation) must be installed locally
- [helm-diff plugin](https://github.com/databus23/helm-diff): `helm plugin install https://github.com/databus23/helm-diff`

1. Deploy the starter-kit EKS cluster with llm-d enabled:

```bash
# In terraform/ directory, set these variables:
# enable_llm_d           = true
# hf_token               = "hf_your_token_here"
# llm_d_gpu_instance_type = "g6e.48xlarge"
# llm_d_gpu_node_count    = 1

terraform apply
```

2. Verify GPU + EFA nodes are ready:

```bash
kubectl get nodes -l llm-d.ai/inference-serving=true \
  -o custom-columns='NAME:.metadata.name,TYPE:.metadata.labels.node\.kubernetes\.io/instance-type,GPU:.status.allocatable.nvidia\.com/gpu,EFA:.status.allocatable.vpc\.amazonaws\.com/efa'
```

## Deploy llm-d Stack

```bash
cd components/llm-model/llm-d/
helmfile apply
```

This deploys:
- **infra-pd**: Istio Gateway infrastructure
- **gaie-pd**: InferencePool + EPP (Endpoint Picker)
- **ms-pd**: Prefill pods (x4) + Decode pods (x4) with NIXL KV transfer

## Verify

```bash
kubectl get pods -n llm-d
# Expected: 4 prefill pods + 4 decode pods + 1 EPP pod + 1 gateway pod
```

## LiteLLM Registration

llm-d is **auto-registered** in LiteLLM when you run `./cli ai-gateway litellm install` (or `./cli demo-setup`). The installer detects the llm-d gateway and adds `llm-d/qwen3-32b-fp8` to the model list automatically.

If you need to register manually (e.g., LiteLLM was installed before llm-d), re-run:

```bash
./cli ai-gateway litellm install
```

## A/B Test

```bash
# Baseline (standard vLLM, round-robin)
curl http://litellm:8000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_API_KEY" \
  -d '{"model": "vllm/qwen3-32b-fp8", "messages": [{"role":"user","content":"What is S3?"}]}'

# llm-d (EPP + P/D disaggregation)
curl http://litellm:8000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_API_KEY" \
  -d '{"model": "llm-d/qwen3-32b-fp8", "messages": [{"role":"user","content":"What is S3?"}]}'
```

## Cleanup

```bash
cd components/llm-model/llm-d/
helmfile destroy
```
