#!/usr/bin/env bash
# [GĐ0] Cài đặt bộ công cụ CLI chuẩn (pinned version) trên Ubuntu-24.04 WSL2
set -euo pipefail

KUBECTL_VERSION="v1.31.4"
HELM_VERSION="v3.16.4"
K9S_VERSION="v0.32.7"
KUBESEAL_VERSION="0.27.3"
ARGOCD_VERSION="v2.13.3"

echo "=== [1/6] Cài gói nền tảng (curl, ca-certificates, jq, make, tar) ==="
sudo apt-get update -y
sudo apt-get install -y curl ca-certificates jq make tar gzip

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "=== [2/6] Cài đặt kubectl ${KUBECTL_VERSION} ==="
if ! command -v kubectl >/dev/null 2>&1; then
  curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" -o "${TMP_DIR}/kubectl"
  sudo install -o root -g root -m 0755 "${TMP_DIR}/kubectl" /usr/local/bin/kubectl
fi
kubectl version --client

echo "=== [3/6] Cài đặt Helm ${HELM_VERSION} ==="
if ! command -v helm >/dev/null 2>&1; then
  curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz" -o "${TMP_DIR}/helm.tar.gz"
  tar -xzf "${TMP_DIR}/helm.tar.gz" -C "${TMP_DIR}"
  sudo install -o root -g root -m 0755 "${TMP_DIR}/linux-amd64/helm" /usr/local/bin/helm
fi
helm version --short

echo "=== [4/6] Cài đặt k9s ${K9S_VERSION} ==="
if ! command -v k9s >/dev/null 2>&1; then
  curl -fsSL "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/k9s_Linux_amd64.tar.gz" -o "${TMP_DIR}/k9s.tar.gz"
  tar -xzf "${TMP_DIR}/k9s.tar.gz" -C "${TMP_DIR}"
  sudo install -o root -g root -m 0755 "${TMP_DIR}/k9s" /usr/local/bin/k9s
fi
k9s version --short

echo "=== [5/6] Cài đặt kubeseal v${KUBESEAL_VERSION} ==="
if ! command -v kubeseal >/dev/null 2>&1; then
  curl -fsSL "https://github.com/bitnami-labs/sealed-secrets/releases/download/v${KUBESEAL_VERSION}/kubeseal-${KUBESEAL_VERSION}-linux-amd64.tar.gz" -o "${TMP_DIR}/kubeseal.tar.gz"
  tar -xzf "${TMP_DIR}/kubeseal.tar.gz" -C "${TMP_DIR}"
  sudo install -o root -g root -m 0755 "${TMP_DIR}/kubeseal" /usr/local/bin/kubeseal
fi
kubeseal --version

echo "=== [6/6] Cài đặt argocd CLI ${ARGOCD_VERSION} ==="
if ! command -v argocd >/dev/null 2>&1; then
  curl -fsSL "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_VERSION}/argocd-linux-amd64" -o "${TMP_DIR}/argocd"
  sudo install -o root -g root -m 0755 "${TMP_DIR}/argocd" /usr/local/bin/argocd
fi
argocd version --client --short

echo "=== Hoàn tất cài đặt CLI cho GĐ0! ==="
