# SETUP

## basic

> designed to be reachable **only on the host's `127.0.0.1`**. A local Newt site
> connector is the way in: no traefik, no `proxy` network, no inbound firewall
> rule.

One model is served at a time. Its API id is fixed (`llama` by default), so
switching models is one line in `.env` plus `docker compose up -d`; nothing on
the Pangolin or OpenCode side has to change.

Run every command from this folder.

### quick start

```sh
# 1. create the API key as shown below
# 2. create .env from the block below, pick one model row

# 3. start it (the model downloads on first boot)
docker compose up -d
docker compose logs -f llamacpp

# 4. open the bundled chat UI and paste the key when it asks
xdg-open http://localhost:8080
```

Any OpenAI-compatible client works the same way: base URL
`http://localhost:8080/v1`, API key from the secret file, model `llama`.

### create your `secrets`:

```sh
echo "LLAMA_ARG_API_KEY=$(openssl rand -hex 32)" >> .env

# openssl rand -hex 32 > config/secrets/llama_api_key.txt
# chmod 0644 config/secrets/llama_api_key.txt
```

The file has to stay world-readable: the container runs as root under
`cap_drop: ["ALL"]`, so it has no `CAP_DAC_OVERRIDE` to read a `0600` file it
does not own. The same value is the Pangolin provider's Bearer token, so a
rotation means editing the provider too.

### pick a model

Put one of these in `LLAMA_ARG_HF_REPO`. The size is the downloaded GGUF at the
quant shown, so it has to fit in VRAM together with the context cache.

| use case                | `LLAMA_ARG_HF_REPO`                                 | size    | VRAM  |
| ----------------------- | --------------------------------------------------- | ------- | ----- |
| coding, small and fast  | `ggml-org/Qwen2.5-Coder-1.5B-Q8_0-GGUF:Q8_0`        | 1.7 GB  | 4 GB  |
| coding, default         | `bartowski/Qwen2.5-Coder-7B-Instruct-GGUF:Q4_K_M`   | 4.7 GB  | 8 GB  |
| coding, strong (MoE)    | `ggml-org/Qwen3-Coder-30B-A3B-Instruct-GGUF:Q4_K_M` | 18 GB   | 24 GB |
| docs and general        | `unsloth/Qwen3-8B-GGUF:Q4_K_M`                      | 5.0 GB  | 10 GB |
| reasoning               | `unsloth/DeepSeek-R1-0528-Qwen3-8B-GGUF:Q4_K_M`     | 5.0 GB  | 10 GB |
| reasoning with tools    | `unsloth/gpt-oss-20b-GGUF:Q4_K_M`                   | 11.6 GB | 16 GB |
| images and scanned docs | `ggml-org/gemma-3-4b-it-GGUF:Q4_K_M`                | 2.5 GB  | 6 GB  |
| big reasoning (MoE)     | `ggml-org/GLM-4.7-Flash-GGUF:Q4_K`                  | 18 GB   | 24 GB |

All of them are public, no Hugging Face token needed. `Q4_K_M` is the default
trade-off, see [which quantization](#which-quantization). The VRAM column is a
comfortable fit at 8k context; a smaller context or fewer
`LLAMA_ARG_N_GPU_LAYERS` needs less, and a long context needs more.

### create `.env` file following:

```env
# GENERAL variables (mostly by default, change as needed)
# ______________________________________________________________________________
NODE_ROLE=manager
NETWORK_MODE=bridge

# GENERAL local-only variables (host loopback; no traefik variables apply)
# ______________________________________________________________________________
PORT=8080
PORT_PUBLISH=8080

# GENERAL sources to be used (set by default, change as needed)
# ______________________________________________________________________________
RESOURCES_LIMITS_CPUS=8
RESOURCES_LIMITS_MEMORY=16g
RESOURCES_RESERVATIONS_CPUS=4
RESOURCES_RESERVATIONS_MEMORY=8g

# APPLICATION version for easy update
# ______________________________________________________________________________
VERSION_LLAMA_CPP=server-cuda13-b12855

# APPLICATION model (one row from the table above)
# ______________________________________________________________________________
LLAMA_ARG_ALIAS=llama
LLAMA_ARG_HF_REPO=bartowski/Qwen2.5-Coder-7B-Instruct-GGUF:Q4_K_M
LLAMA_ARG_MODEL=

# APPLICATION general variable to adjust the apps
# ______________________________________________________________________________
HWACCEL=gpu-nvidia
NVIDIA_VISIBLE_DEVICES=all
NVIDIA_DRIVER_CAPABILITIES=compute,utility,video
LLAMA_ARG_CTX_SIZE=0
LLAMA_ARG_N_GPU_LAYERS=auto
LLAMA_ARG_N_PARALLEL=1
LLAMA_ARG_CORS_ORIGINS=localhost
LLAMA_ARG_OFFLINE=false
LLAMA_ARG_ENDPOINT_METRICS=false
HEALTHCHECK_START_PERIOD=600s
```

#### example short `.env` (GPU, coding default)

```env
NODE_ROLE=manager
NETWORK_MODE=bridge
```

#### example short `.env` (CPU only)

```env
NODE_ROLE=manager
NETWORK_MODE=bridge
HWACCEL=none
```

Also point `VERSION_LLAMA_CPP` at the CPU tag from
[switching backend](#switching-backend), otherwise the CUDA image is pulled onto
a host that cannot run it.

## Guides & Insights

### why GGUF

llama.cpp only loads **GGUF**. Most Hugging Face repos store fp16/bf16
`safetensors`, which have to be converted and quantized first. GGUF is that
result: one file, smaller weights, memory-mapped, and it runs on CPU or GPU.
`LLAMA_ARG_HF_REPO=repo:quant` makes llama.cpp download the GGUF file from the
repo, so nothing is converted locally.

### which quantization

The quant is the suffix after the colon. Read `Q4_K_M` as: `Q` quantized, `4`
bits per weight, `K` the block-wise K-quant family, `M` the medium mix of
tensor types. Higher means better output and more VRAM; lower means it fits on a
smaller card.

| quant    | bits/weight | 7B file | when                             |
| -------- | ----------- | ------- | -------------------------------- |
| `Q8_0`   | 8.5         | 8.1 GB  | small models, or VRAM to spare   |
| `Q6_K`   | 6.6         | 6.3 GB  | close to lossless                |
| `Q5_K_M` | 5.7         | 5.4 GB  | high quality                     |
| `Q4_K_M` | 4.8         | 4.7 GB  | default: best quality per GB     |
| `Q3_K_M` | 3.9         | 3.8 GB  | tight VRAM, visible quality loss |
| `Q2_K`   | 2.6         | 2.9 GB  | last resort                      |

- `_K_M` is the medium K-quant mix, `_K_S` is smaller and `_K_L` is larger.
- `IQ` quants are smaller at the same quality but slower on CPU.
- Rough VRAM need: **file size + KV cache + about 1 GB**. The cache grows with
  context and model size, so a 5 GB model needs roughly 8 GB of VRAM at 8k
  context. If it does not fit, lower `LLAMA_ARG_N_GPU_LAYERS` and let the CPU
  take the rest.

### switching backend

The image tag is `<backend>-b<build>`, so the backend is part of
`VERSION_LLAMA_CPP`. `HWACCEL` has to match it.

| hardware       | `VERSION_LLAMA_CPP`    | `HWACCEL`    |
| -------------- | ---------------------- | ------------ |
| NVIDIA CUDA 13 | `server-cuda13-b12855` | `gpu-nvidia` |
| NVIDIA CUDA 12 | `server-cuda-b12855`   | `gpu-nvidia` |
| CPU only       | `server-b12855`        | `none`       |
| AMD ROCm       | `server-rocm-b12855`   | `gpu-amd`    |
| Intel oneAPI   | `server-intel-b12855`  | `gpu-intel`  |

CUDA 13 needs driver 580 or newer (Blackwell needs the open kernel modules) and
the NVIDIA Container Toolkit. The published images already contain the GPU
kernels, so there is no local rebuild.

### use a local GGUF instead of a download

Copy the file into the `models` volume and point the server at it:

```sh
docker compose cp ./my-model.gguf llamacpp:/models/my-model.gguf
```

```env
LLAMA_ARG_HF_REPO=
LLAMA_ARG_MODEL=/models/my-model.gguf
```

Then `docker compose up -d`. An empty `LLAMA_ARG_HF_REPO` is the switch: the
compose default only applies while the variable is unset, so keep the line
present with no value. A multimodal or sharded model goes into one subdirectory,
`/models/my-model/` with the `.gguf` shards plus `mmproj-*.gguf`. Downloaded
models are cached in `/models/.cache`.

### Pangolin / Newt wiring

1. **Sites -> Create -> Newt**, run the generated install command on this host.
2. **AI Gateway -> Providers -> Create -> Custom**.
3. Capabilities: **OpenAI Chat Completions** and **Models List** (the docs call
   the second one **Anthropic Models**). Without it the gateway answers
   `No AI provider on this resource supports v1_models`.
4. Routing Mode: **Site Targets**. After saving, add the target on the
   **Network** tab: host `127.0.0.1`, port `8080`, HTTP.
5. Auth Type: **Bearer**, value from `config/secrets/llama_api_key.txt`.
6. **Models** tab: add the exact id `llama`.
7. Attach the provider to a private AI Gateway resource.

Pangolin answers `GET /v1/models` from its own allow list, it does not proxy the
call, so the id has to be added by hand. A wildcard matches at request time but
does not show up in discovery, and an empty allow list denies all traffic.

### OpenCode (V2 config)

`opencode.jsonc`:

```jsonc
{
  "$schema": "https://opencode.ai/config.json",
  "providers": {
    "pangolin": {
      "name": "Pangolin",
      "env": ["PANGOLIN_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "https://llm.<DOMAIN>/v1",
      },
      "models": {
        "llama": {},
      },
    },
  },
}
```

```sh
export PANGOLIN_API_KEY=$(cat config/secrets/llama_api_key.txt)
```

Select it with `pangolin/llama`. The `models` entry is required even for a
custom provider, and its key is the model id the gateway serves. Pangolin's
generated snippet is V1 shaped (`provider` singular, `npm`, `options`) and is not
loaded by V2.

### tuning

| variable                     | meaning                                                       |
| ---------------------------- | ------------------------------------------------------------- |
| `LLAMA_ARG_CTX_SIZE`         | `0` keeps the model's own context, raise for long files       |
| `LLAMA_ARG_N_PARALLEL`       | concurrent requests, each extra slot splits the context       |
| `LLAMA_ARG_N_GPU_LAYERS`     | `auto`, a number, or `all`, lower it when you run out of VRAM |
| `LLAMA_ARG_OFFLINE`          | `true` after the first download: cache only, no egress        |
| `LLAMA_ARG_ENDPOINT_METRICS` | `true` exposes Prometheus metrics on `/metrics`               |
| `LLAMA_ARG_CORS_ORIGINS`     | `localhost` keeps the bundled UI same-origin only             |

### useful commands

```sh
# follow the download and model load
docker compose logs -f llamacpp

# stop and start the stack
docker compose down
docker compose up -d

# look at the downloaded model files
docker run --rm -v llamacpp-models:/models alpine ls -la /models/.cache
```

## References

- <https://github.com/ggml-org/llama.cpp/blob/master/docs/docker.md>
- <https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md>
- <https://github.com/ggml-org/llama.cpp/pkgs/container/llama.cpp>
- <https://huggingface.co/models?library=gguf>
- <https://pangolin.net/news/self-hosted-ai-gateway-remote-access>
- <https://docs.pangolin.net/manage/ai/providers/model-routing>
- <https://opencode.ai/docs/providers/#custom>
