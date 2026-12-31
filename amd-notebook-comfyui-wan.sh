#!/bin/bash
# 魔搭 AMD GPU Notebook (ROCm) 一键部署 ComfyUI + Wan2.2
# 外网受限环境：模型走魔搭，ComfyUI走魔搭git镜像
set -e
cd /mnt/workspace
echo "== GPU 检查 =="
python3 -c "import torch; print(torch.__version__, torch.cuda.is_available())"
pip install -q modelscope

echo "== 克隆 ComfyUI (魔搭镜像) =="
[ -d ComfyUI ] || git clone https://www.modelscope.cn/studios/comfyui/ComfyUI.git || git clone https://ghfast.top/https://github.com/comfyanonymous/ComfyUI.git
cd ComfyUI
pip install -r requirements.txt -i https://mirrors.aliyun.com/pypi/simple/

echo "== 下载 Wan2.2 模型 (魔搭) =="
mkdir -p models/diffusion_models models/text_encoders models/vae
python3 - <<'PY'
from modelscope import snapshot_download
import shutil, os
# Wan2.2 I2V A14B 官方魔搭仓库
p = snapshot_download('Wan-AI/Wan2.2-I2V-A14B')
print('model at', p)
for root, _, files in os.walk(p):
    for f in files:
        print(os.path.join(root, f))
PY
echo "模型已下载到魔搭缓存，按上面路径把 safetensors 链接到 ComfyUI/models 对应目录"
echo "== 启动 =="
python3 main.py --listen 0.0.0.0 --port 8188
