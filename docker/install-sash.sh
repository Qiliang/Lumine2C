#!/usr/bin/env bash
set -euo pipefail

revision=${1:?Specify the full upstream Git commit SHA}
[[ $revision =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid Lumine2 Git commit SHA: $revision" >&2; exit 1; }

checkout=$(mktemp -d)
trap 'rm -rf -- "$checkout"' EXIT
git -C "$checkout" init -q
git -C "$checkout" fetch --quiet --depth=1 https://github.com/LumineResearch/Lumine2.git "$revision"
git -C "$checkout" checkout --quiet --detach FETCH_HEAD
test "$(git -C "$checkout" rev-parse HEAD)" = "$revision"
cp -a "$checkout/server/." .

# SASH already provides SDPA/Triton implementations for these two extensions.
# Drop only their Linux build requirements so this SM89 image can build without a GPU.
python - <<'PY'
from pathlib import Path
import tomllib

path = Path("pyproject.toml")
original = path.read_text()
lines = {
    '    "flash-attn==2.8.3; sys_platform != \'win32\'",\n',
    '    "causal-conv1d==1.6.2.post1; sys_platform != \'win32\'",\n',
}
patched = original
for line in lines:
    if patched.count(line) != 1:
        raise SystemExit(f"Review the portable build prerequisites in upstream pyproject.toml: {line.strip()}")
    patched = patched.replace(line, "")
assert len(tomllib.loads(patched)["project"]["dependencies"]) == (
    len(tomllib.loads(original)["project"]["dependencies"]) - len(lines)
)
path.write_text(patched)
PY

uv --no-cache pip install .
uv pip check
python -c 'import torch; assert torch.version.cuda == "13.0", torch.version.cuda'
