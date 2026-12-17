# ADR-0001: Chọn K3s và NVIDIA Device Plugin thay cho GPU Operator trên WSL2

- **Ngày:** 2026-12-17
- **Trạng thái:** Accepted
- **Giai đoạn:** GĐ1

## 1. Bối cảnh (Context)
Môi trường phát triển mặc định (`tier1-laptop`) chạy trên laptop Windows 11 có 16 GB RAM (cấp 10 GB cho Ubuntu-24.04 WSL2) và 1 card NVIDIA GeForce RTX 4060 Laptop (8 GB VRAM, trống ~6.5 GB). Cụm Kubernetes cần:
1. Tiêu tốn ít RAM nhất cho Control Plane để nhường tài nguyên cho giám sát, cơ sở dữ liệu vector và mô hình LLM.
2. Cho phép Pod truy cập được GPU NVIDIA và cho phép chia sẻ 1 card vật lý cho tối đa 2 Pod nhẹ khi cần.

## 2. Quyết định (Decision)
- Chọn **K3s `v1.31.4+k3s1`** (tích hợp sẵn `containerd`, `Traefik Ingress` và `Local-Path Provisioner`).
- Chọn **`nvidia-container-toolkit 1.20.3` + Helm chart `nvdp/nvidia-device-plugin v0.17.0`** với cấu hình **Time-Slicing (`replicas: 2`)** và gắn label `nvidia.com/gpu.present=true` trên Node.

## 3. Các phương án khác đã cân nhắc (Alternatives)
- **Kind / Minikube:** Chạy Kubernetes bên trong một lớp Docker container nữa (Docker-in-Docker), cấu hình GPU passthrough phức tạp hơn trên WSL2 và tốn thêm overhead của Docker Desktop.
- **Kubeadm đầy đủ:** Control Plane ngốn 1.5–2 GB RAM, phải cài thêm CNI, Ingress và StorageClass rời.
- **NVIDIA GPU Operator:** Không tương thích trên WSL2 vì GPU Operator mặc định cố biên dịch/nạp Linux kernel driver và chạy DCGM/NFD dựa trên bus PCIe vật lý, trong khi ở WSL2 driver thuộc về Windows host và được ảo hóa qua `/dev/dxg` cùng `/usr/lib/wsl/lib`.

## 4. Hệ quả & Đánh đổi (Consequences)
- **Tích cực:** Control Plane K3s chỉ chiếm ~650 MB RAM; cài đặt tự động hóa trọn gói trong `bootstrap/01-k3s.sh`; Pod sử dụng được RTX 4060 qua `runtimeClassName: nvidia` với `allocatable: nvidia.com/gpu = 2`.
- **Hạn chế / Rủi ro cần theo dõi:**
  - Time-Slicing chỉ chia sẻ thời gian thực thi GPU, **không cô lập VRAM**. Ở `tier1-laptop`, tuyệt đối không chạy đồng thời `Ollama` và `vLLM` trên GPU.
  - Vì WSL2 không phơi bày thiết bị PCIe `0x10de`, script bootstrap phải chủ động gắn label `nvidia.com/gpu.present=true` để DaemonSet của `nvidia-device-plugin` lập lịch được Pod.
