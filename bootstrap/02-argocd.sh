#!/usr/bin/env bash
# [GĐ2a] Bootstrap ArgoCD (App-of-Apps) & Khôi phục/Sao lưu khóa Sealed Secrets
# Chạy lặp lại an toàn (idempotent). Mọi thành phần sau bước này đều đi qua GitOps!
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-7.7.21}"

TARGET_USER="${SUDO_USER:-$(id -un)}"
TARGET_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
export KUBECONFIG="${TARGET_HOME}/.kube/config"
if [[ ! -f "${KUBECONFIG}" ]]; then
  export KUBECONFIG="/etc/rancher/k3s/k3s.yaml"
fi

KEY_BACKUP_DIR="${TARGET_HOME}/.config/llmk8s"
KEY_BACKUP_FILE="${KEY_BACKUP_DIR}/sealed-secrets-master-key.yaml"

echo "============================================================"
echo " LLMK8s Bootstrap GĐ2a | ArgoCD Chart v${ARGOCD_CHART_VERSION}"
echo "============================================================"

# 1. Nếu có bản sao lưu khóa Sealed Secrets từ trước mà cluster mới dựng chưa có khóa -> khôi phục trước!
echo "=== [1/4] Kiểm tra bản sao lưu khóa Sealed Secrets ==="
kubectl apply -f "${REPO_ROOT}/platform/namespaces.yaml" >/dev/null
EXISTING_KEYS="$(kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key=active -o name 2>/dev/null | wc -l)"
if [[ "${EXISTING_KEYS}" -eq 0 && -f "${KEY_BACKUP_FILE}" ]]; then
  echo "Phát hiện bản sao lưu khóa tại ${KEY_BACKUP_FILE} -> Đang khôi phục trước khi cài Sealed Secrets..."
  kubectl apply -f "${KEY_BACKUP_FILE}"
else
  echo "  [OK] Trạng thái khóa hiện tại trên cluster: ${EXISTING_KEYS} active key(s)."
fi

# 2. Cài đặt ArgoCD tối giản qua Helm (pin phiên bản 7.7.21 -> ArgoCD v2.13.3)
echo "=== [2/4] Cài đặt / Cập nhật ArgoCD (Chart v${ARGOCD_CHART_VERSION}) ==="
helm repo add argo https://argoproj.github.io/argo-helm --force-update
helm repo update argo

helm upgrade --install argocd argo/argo-cd \
  --version "${ARGOCD_CHART_VERSION}" \
  --namespace argocd \
  -f "${REPO_ROOT}/bootstrap/argocd-values.yaml" \
  --wait --timeout 300s

# 3. Áp dụng Root Application (mẫu App-of-Apps kéo từ GitHub repo chính thức)
echo "=== [3/4] Kích hoạt ArgoCD Root Application (gitops/root-app.yaml) ==="
kubectl apply -f "${REPO_ROOT}/gitops/root-app.yaml"

# 4. Chờ ArgoCD tự kéo & triển khai Sealed Secrets rồi sao lưu Master Key ra ngoài repo
echo "=== [4/4] Chờ ArgoCD đồng bộ Sealed Secrets & Sao lưu Master Key ==="
for i in {1..45}; do
  if kubectl get deployment sealed-secrets -n sealed-secrets >/dev/null 2>&1; then
    break
  fi
  sleep 4
done
kubectl rollout status deployment/sealed-secrets -n sealed-secrets --timeout=180s

# Chờ controller sinh active keypair rồi tự động sao lưu ra ngoài Git repo
for i in {1..15}; do
  if [[ "$(kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key=active -o name 2>/dev/null | wc -l)" -ge 1 ]]; then
    break
  fi
  sleep 2
done

mkdir -p "${KEY_BACKUP_DIR}"
kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > "${KEY_BACKUP_FILE}"
chmod 600 "${KEY_BACKUP_FILE}"
chown -R "${TARGET_USER}:${TARGET_USER}" "${KEY_BACKUP_DIR}" 2>/dev/null || true

echo "============================================================"
echo " Hoàn tất Bootstrap GĐ2a!"
echo " - Giao diện ArgoCD : http://argocd.localtest.me (user: admin)"
echo " - Lấy mật khẩu     : make argocd-password"
echo " - Bản sao lưu khóa : ${KEY_BACKUP_FILE} (Nằm ngoài Git repo, quyền 0600)"
kubectl get applications -n argocd
echo "============================================================"
