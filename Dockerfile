ARG CUDA_IMAGE=nvcr.io/nvidia/cuda:13.0.2-base-ubuntu24.04@sha256:2ab6381d970b211fb93853796dc6707eb8a72575a375c422b17cf4d8b2641701
FROM ghcr.io/astral-sh/uv:0.11.15@sha256:e590846f4776907b254ac0f44b5b380347af5d90d668138ca7938d1b0c2f98d3 AS uv
FROM ${CUDA_IMAGE}

ENV CUDA_HOME=/usr/local/cuda \
    UV_PYTHON_INSTALL_DIR=/opt/python \
    VIRTUAL_ENV=/opt/venv \
    PATH=/opt/venv/bin:/usr/local/cuda/bin:${PATH} \
    UV_HTTP_TIMEOUT=180 \
    PYTHONUNBUFFERED=1

# PyTorch supplies the CUDA math libraries. Keep only the system toolchain for
# Triton and optional runtime CUDA extension builds.
RUN apt-get update \
    && apt-get install -y --no-install-recommends cuda-nvcc-13-0 git ninja-build \
    && rm -rf /var/lib/apt/lists/*

ARG UV_DEFAULT_INDEX=https://pypi.org/simple
ARG UV_CONCURRENT_DOWNLOADS=8
RUN --mount=type=bind,from=uv,source=/uv,target=/usr/local/bin/uv \
    --mount=type=bind,source=docker/torch-cu130.txt,target=/tmp/torch-cu130.txt \
    --mount=type=cache,target=/root/.cache/uv \
    uv venv --python 3.13 --managed-python "$VIRTUAL_ENV" \
    && uv pip install --link-mode copy -r /tmp/torch-cu130.txt \
    && python -c 'import torch; assert torch.version.cuda == "13.0", torch.version.cuda'

ARG LUMINE2_REVISION=9c0ab7ea833663fde46939a7f632b48f2326f7bd
WORKDIR /opt/lumine2/server
COPY --chmod=755 docker/install-sash.sh /usr/local/bin/install-sash
RUN --mount=type=bind,from=uv,source=/uv,target=/usr/local/bin/uv \
    install-sash "$LUMINE2_REVISION"

ENV ATTENTION_BACKEND=portable \
    SERVER_HOST=0.0.0.0 \
    PORT=8000 \
    PYTHON_BIN=/opt/venv/bin/python \
    XDG_CACHE_HOME=/var/cache/lumine2/xdg \
    HF_HOME=/var/cache/lumine2/huggingface \
    TORCH_EXTENSIONS_DIR=/var/cache/lumine2/torch-extensions \
    TRITON_CACHE_DIR=/var/cache/lumine2/triton \
    CUDA_CACHE_PATH=/var/cache/lumine2/cuda \
    TMPDIR=/tmp

RUN useradd --uid 10001 --create-home --shell /usr/sbin/nologin lumine2 \
    && install -d -o lumine2 -g lumine2 /var/cache/lumine2
USER lumine2
RUN python -m sash.check_install --imports-only

LABEL org.opencontainers.image.title="Lumine2 Server (CUDA 13.0 / SM89)" \
      org.opencontainers.image.description="Lumine2 SASH inference server for NVIDIA RTX 40-series" \
      org.opencontainers.image.licenses="Apache-2.0" \
      io.github.lumine2.upstream-revision="${LUMINE2_REVISION}"

EXPOSE 8000
HEALTHCHECK --interval=15s --timeout=5s --start-period=10m \
    CMD python -c 'import http.client, os; c = http.client.HTTPConnection("127.0.0.1", int(os.environ["PORT"]), timeout=3); c.request("GET", "/health"); assert c.getresponse().status == 200'
ENTRYPOINT ["/bin/bash", "/opt/lumine2/server/start.sh"]
CMD ["--idle-reset-secs", "3600"]
