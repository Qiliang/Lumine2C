# Lumine2 Server 容器

将 [Lumine2](https://github.com/LumineResearch/Lumine2/blob/main/README.zh-CN.md) 的推理服务打包为 `linux/amd64` 镜像，不包含游戏客户端和模型权重。

镜像使用 CUDA Toolkit 13.0.2、PyTorch 2.12 `cu130` 和 Python 3.13，目标是本机 RTX 4090（SM89，驱动 595.58.03）。`nvidia-smi` 显示的 CUDA 13.2 是驱动支持的版本，宿主机无需安装 `nvcc`；Docker 需要配置 NVIDIA Container Toolkit。上游 `install.sh` 会拒绝 SM89，镜像直接安装 SASH，使用上游的 `portable` 注意力和 Triton causal-conv1d 实现，SM89 的分页 FP8 路径仍可用。

## 构建和发布

把本项目推送到启用 Actions 的 GitHub 仓库。[发布工作流](.github/workflows/image.yml) 使用仓库自带的 `GITHUB_TOKEN` 将镜像推送到 `ghcr.io/<owner>/<repo>-server`（名称小写）。镜像相关改动推送到默认分支，或在默认分支手动运行 **Lumine2 Server image**，会发布 `latest`、`cuda13.0-sm89` 和 `sha-<完整提交 SHA>`；推送 `v*` Git 标签会额外发布同名镜像标签。PR 只构建，不推送。首次发布时在 GitHub Packages 页面确认可见性；如果保留私有，拉取方需要 `docker login ghcr.io` 和有读包权限的令牌。

推送到空的 GitHub 仓库时，将下面的地址替换为实际地址：

```bash
git remote add origin 'https://github.com/<owner>/<repo>.git'
git push -u origin main
```

也可以在本机直接构建：

```bash
docker build --platform linux/amd64 -t lumine2-server:cuda13.0-sm89 .
```

默认从 NVIDIA NGC 拉取基础镜像。如果 NGC 不可达，可以加上 `--build-arg CUDA_IMAGE=nvidia/cuda:13.0.2-base-ubuntu24.04` 来使用 Docker Hub 上的同版基础镜像。PyPI 下载慢时，可用 `--build-arg UV_DEFAULT_INDEX=https://pypi.tuna.tsinghua.edu.cn/simple`；PyTorch 和 torchvision 仍从官方 cu130 地址下载并校验 SHA256。更新上游版本时，修改 `Dockerfile` 中的 `LUMINE2_REVISION`，重新运行下面的 GPU 检查。

## 在 RTX 4090 上运行

```bash
# 将 <owner>/<repo> 换成实际的全小写名称；若是本机自建，直接设置为本地标签。
IMAGE='ghcr.io/<owner>/<repo>-server:cuda13.0-sm89'
docker pull "$IMAGE"

# 不需要权重，直接运行上游 GPU 冒烟测试。
docker run --rm --gpus all --entrypoint python "$IMAGE" \
  -m sash.check_install --smoke
```

在冒烟测试输出中确认 `capability` 为 `[8, 9]`，且 `gpu_smoke` 和 `paged_fp8_triton_prefill_smoke` 都为 `passed`。GitHub 托管构建机没有 GPU，发布前只运行 `--imports-only`。

从 Hugging Face 下载 [Lumine2](https://huggingface.co/LumineResearch/Lumine2) 或 [Lumine2-EN](https://huggingface.co/LumineResearch/Lumine2-EN) 到本地目录（如 `hf download LumineResearch/Lumine2 --local-dir "$HOME/models/Lumine2"`）。下面的 `MODEL_DIR` 必须包含 `config.json`、全部权重分片和分词器文件，且容器用户 UID 10001 需要读取权限。

```bash
MODEL_DIR="$HOME/models/Lumine2"
docker run --rm --name lumine2-server --gpus all \
  -p 127.0.0.1:8000:8000 \
  --mount "type=bind,source=$MODEL_DIR,target=/model,readonly" \
  --mount type=volume,source=lumine2-cache,target=/var/cache/lumine2 \
  -e MODEL_PATH=/model "$IMAGE"
```

也可移除权重挂载和 `MODEL_PATH`，传入 `-e MODEL_REPO=LumineResearch/Lumine2` 让容器自动下载到缓存卷。首次启动会编译内核和预热模型，可用 `docker logs -f lumine2-server` 查看进度。通过 `curl -fsS http://127.0.0.1:8000/health` 确认就绪后，将客户端的 `MODEL_API_URL` 设为 `http://127.0.0.1:8000/v1/chat/completions`。

默认开启 Adaptive Thinking，空闲 3600 秒重置。可在镜像名后传入上游启动参数，例如 `--idle-reset-secs 3600 --no-reasoning`。如需修改容器内部端口，通过 `-e PORT=新端口` 使健康检查与服务端口保持一致。服务没有鉴权，示例仅将端口转发到宿主机回环地址；远程客户端可通过 SSH 隧道访问。
