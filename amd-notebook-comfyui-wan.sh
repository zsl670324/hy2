#!/bin/bash
# 魔搭 AMD GPU Notebook (ROCm) 一键部署 ComfyUI + Wan2.2
# 用法: 启动 AMD GPU 实例 -> 打开终端 -> bash amd-notebook-comfyui-wan.sh
set -e
cd ~
echo "== GPU 检查 =="
rocm-smi || true
python3 -c "import torch; print(torch.__version__, torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else '')"

echo "== 克隆 ComfyUI =="
[ -d ComfyUI ] || git clone https://ghfast.top/https://github.com/comfyanonymous/ComfyUI.git || git clone https://gh-proxy.com/https://github.com/comfyanonymous/ComfyUI.git || git clone https://github.com/comfyanonymous/ComfyUI.git
cd ComfyUI
pip install -r requirements.txt

echo "== 下载 Wan2.2 I2V A14B 模型 (192G显存跑全量fp8) =="
mkdir -p models/diffusion_models models/text_encoders models/vae models/loras
# 高噪+低噪 fp8 (Comfy-Org 官方打包)
for f in wan2.2_i2v_high_noise_14B_fp8_scaled.safetensors wan2.2_i2v_low_noise_14B_fp8_scaled.safetensors; do
  [ -f models/diffusion_models/$f ] || wget -O models/diffusion_models/$f \
    https://hf-mirror.com/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/main/split_files/diffusion_models/$f
done
[ -f models/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors ] || wget -O models/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors \
  https://hf-mirror.com/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/main/split_files/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors
[ -f models/vae/wan_2.1_vae.safetensors ] || wget -O models/vae/wan_2.1_vae.safetensors \
  https://hf-mirror.com/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/main/split_files/vae/wan_2.1_vae.safetensors

echo "== 启动 ComfyUI =="
echo "浏览器打开 Notebook 转发的 8188 端口"
python3 main.py --listen 0.0.0.0 --port 8188
