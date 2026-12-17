#!/usr/bin/env bash
# [GĐ1] Bootstrap cụm K3s + NVIDIA Container Runtime + NVIDIA Device Plugin (Time-Slicing) + Storage PVC
# Chạy lặp lại an toàn (idempotent). Thiết kế riêng cho Ubuntu-24.04 trên WSL2 (và tương thích Linux thuần).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE="${PROFILE:-tier1-laptop}"
K3S_VERSION="${K3S_VERSION:-v1.31.4+k3s1}"
NVDP_CHART_VERSION="${NVDP_CHART_VERSION:-0.17.0}"

echo "============================================================"
echo " LLMK8s Bootstrap GĐ1 | PROFILE=${PROFILE} | K3S=${K3S_VERSION}"
echo "============================================================"

# 1. Cài đặt NVIDIA Container Toolkit TRƯỚC KHI cài K3s (nếu không phải profile CPU thuần)
if [[ "${PROFILE}" != "tier0-cpu" ]]; then
  echo "=== [1/5] Kiểm tra NVIDIA Container Toolkit ==="
  if ! command -v nvidia-container-runtime >/dev/null 2>&1; then
    echo "Đang thêm repo chính thức và cài đặt nvidia-container-toolkit..."
    sudo apt-get update -y
    sudo apt-get install -y curl gpg ca-certificates iptables
    curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
      | sudo gpg --dearmor --yes -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
    curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
      | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
      | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null
    sudo apt-get update -y
    sudo apt-get install -y nvidia-container-toolkit
    # LƯU Ý: KHÔNG chạy `nvidia-ctk runtime configure` đè lên /etc/containerd/config.toml.
    # K3s tự động phát hiện /usr/bin/nvidia-container-runtime và sinh config.toml nội bộ.
  else
    echo "  [OK] Đã có nvidia-container-runtime: $(command -v nvidia-container-runtime)"
  fi
fi

# Đảm bảo có gói iptables cho Flannel / kube-proxy trên Ubuntu 24.04 minimal WSL2
if ! command -v iptables-save >/dev/null 2>&1; then
  sudo apt-get update -y && sudo apt-get install -y iptables
fi

# 2. Cấu hình DNS sạch riêng cho K3s (tránh lỗi WSL2 /etc/resolv.conf chứa 10.255.255.254 & search domain rác từ router/Tailscale gây timeout CoreDNS)
echo "=== [2/5] Cấu hình /etc/rancher/k3s/resolv.conf & Cài đặt K3s (${K3S_VERSION}) ==="
sudo mkdir -p /etc/rancher/k3s
cat <<'EOF' | sudo tee /etc/rancher/k3s/resolv.conf >/dev/null
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
cat <<'EOF' | sudo tee /etc/rancher/k3s/config.yaml >/dev/null
write-kubeconfig-mode: "0644"
resolv-conf: "/etc/rancher/k3s/resolv.conf"
EOF

if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="${K3S_VERSION}" sh -s -
else
  echo "  [OK] K3s đã được cài đặt: $(k3s --version | head -n1)"
  sudo systemctl start k3s
fi

# Đồng bộ kubeconfig về ~/.kube/config với quyền 0600 để kubectl & Helm không báo cảnh báo bảo mật
TARGET_USER="${SUDO_USER:-$(id -un)}"
TARGET_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
sudo mkdir -p "${TARGET_HOME}/.kube" /root/.kube
sudo cp /etc/rancher/k3s/k3s.yaml "${TARGET_HOME}/.kube/config"
sudo chown -R "${TARGET_USER}:${TARGET_USER}" "${TARGET_HOME}/.kube"
sudo chmod 600 "${TARGET_HOME}/.kube/config"
sudo cp /etc/rancher/k3s/k3s.yaml /root/.kube/config
sudo chmod 600 /root/.kube/config
export KUBECONFIG="/root/.kube/config"

echo "Đang chờ K3s đăng ký Node và chuyển sang trạng thái Ready..."
for i in {1..30}; do
  if [[ "$(kubectl get nodes -o name 2>/dev/null | wc -l)" -ge 1 ]]; then
    break
  fi
  sleep 2
done
kubectl wait --for=condition=Ready node --all --timeout=120s

# 3. Xác nhận K3s containerd đã nhận handler `nvidia` và có RuntimeClass `nvidia`
if [[ "${PROFILE}" != "tier0-cpu" ]]; then
  echo "=== [3/5] Kiểm tra cấu hình containerd & RuntimeClass 'nvidia' ==="
  if ! sudo grep -q "nvidia" /var/lib/rancher/k3s/agent/etc/containerd/config.toml 2>/dev/null; then
    echo "Khởi động lại K3s để containerd nhận diện nvidia-container-runtime mới cài..."
    sudo systemctl restart k3s
    kubectl wait --for=condition=Ready node --all --timeout=120s
  fi

  cat <<'EOF' | kubectl apply -f -
apiVersion: node.k8s.io/v1
kind: RuntimeClass
metadata:
  name: nvidia
handler: nvidia
EOF
fi

# 4. Tạo các Namespace chuẩn và PersistentVolumeClaim lưu trữ Model Cache
echo "=== [4/5] Khởi tạo Namespaces & Shared Model Cache PVC ==="
kubectl apply -f "${REPO_ROOT}/platform/namespaces.yaml"
kubectl apply -f "${REPO_ROOT}/platform/storage/model-cache-pvc.yaml"

# 5. Cài đặt NVIDIA Device Plugin + Time-Slicing ConfigMap (2 logical GPUs)
if [[ "${PROFILE}" != "tier0-cpu" ]]; then
  echo "=== [5/5] Triển khai nvidia-device-plugin (Chart v${NVDP_CHART_VERSION}, Time-Slicing=2) ==="
  # Trên WSL2 không có bus PCIe 0x10de vật lý cho NFD, nên cần gắn label chuẩn `nvidia.com/gpu.present=true`
  # để thỏa mãn nodeAffinity mặc định của chart nvdp/nvidia-device-plugin.
  kubectl label node --all nvidia.com/gpu.present=true --overwrite
  kubectl apply -f "${REPO_ROOT}/platform/gpu/time-slicing-config.yaml"

  helm repo add nvdp https://nvidia.github.io/k8s-device-plugin --force-update
  helm repo update nvdp

  helm upgrade --install nvidia-device-plugin nvdp/nvidia-device-plugin \
    --version "${NVDP_CHART_VERSION}" \
    --namespace nvidia-device-plugin \
    --set runtimeClassName=nvidia \
    --set config.name=nvidia-device-plugin-time-slicing \
    --set config.default=any \
    --wait --timeout 180s

  kubectl rollout status daemonset/nvidia-device-plugin -n nvidia-device-plugin --timeout=180s
  # Chờ kubelet cập nhật trạng thái allocatable GPU từ device plugin socket
  for i in {1..15}; do
    GPU_COUNT="$(kubectl get nodes -o jsonpath='{.items[0].status.allocatable.nvidia\.com/gpu}' 2>/dev/null || true)"
    if [[ -n "${GPU_COUNT}" && "${GPU_COUNT}" != "0" ]]; then
      break
    fi
    sleep 2
  done
fi

echo "============================================================"
echo " Hoàn tất Bootstrap GĐ1!"
kubectl get nodes -o custom-columns='NAME:.metadata.name,STATUS:.status.conditions[-1].type,VERSION:.status.nodeInfo.kubeletVersion,GPU-ALLOCATABLE:.status.allocatable.nvidia\.com/gpu'
echo "============================================================"
