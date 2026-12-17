# Ghi chép Tuần 1 (GĐ1): K3s, GPU Runtime và Storage

## 1. Kiến thức cốt lõi đã nắm
- **Kiến trúc K3s:** Gộp toàn bộ Control Plane, `containerd`, `Flannel CNI`, `CoreDNS`, `Traefik Ingress` và `Local-Path Provisioner` vào một binary gọn nhẹ (~700 MB RAM). Khi `/usr/bin/nvidia-container-runtime` có mặt trước lúc K3s khởi động, K3s tự động cấu hình handler `nvidia` trong `/var/lib/rancher/k3s/agent/etc/containerd/config.toml`.
- **`RuntimeClass` + `Device Plugin`:**
  - `RuntimeClass nvidia` báo cho `containerd` dùng `nvidia-container-runtime` để gắn `/dev/dxg` và thư viện `/usr/lib/wsl/lib` từ WSL2 vào container.
  - `nvidia-device-plugin` giao tiếp với `kubelet` qua Unix socket `/var/lib/kubelet/device-plugins/` để quảng bá tài nguyên `nvidia.com/gpu: 2` (nhờ cấu hình Time-Slicing 2 replicas).
- **Cơ chế `WaitForFirstConsumer` của `local-path`:** PVC mới tạo sẽ đứng ở trạng thái `Pending` cho tới khi Pod đầu tiên mount nó nhằm đảm bảo PV được tạo đúng trên Node mà Pod được lập lịch.

## 2. Kết quả thực hiện & Nghiệm thu (17/12/2026)
- [x] Viết `bootstrap/01-k3s.sh` (idempotent, pin `K3s v1.31.4+k3s1` và `nvidia-device-plugin v0.17.0`).
- [x] Khởi tạo đủ 6 namespaces chuẩn (`platform/namespaces.yaml`).
- [x] Cấu hình `platform/gpu/time-slicing-config.yaml` (`replicas: 2`) -> Node báo `nvidia.com/gpu: 2`.
- [x] Cấu hình `platform/storage/model-cache-pvc.yaml` (`40Gi`, `local-path`) -> Trạng thái `Bound`, đã tạo sẵn thư mục `ollama/` và `huggingface/`.
- [x] Pod kiểm thử `gpu-pvc-smoketest` in thành công bảng `nvidia-smi` của **RTX 4060 Laptop GPU (Driver 621.47)**.
- [x] Tích hợp vào `make up`, `make down`, `make status`, `make test-gpu`.

## 3. Trả lời câu hỏi tự kiểm tra GĐ1
1. **Time-Slicing khác MIG (Multi-Instance GPU) thế nào?**
   - **Time-Slicing:** Chia sẻ theo *thời gian* (time-multiplexing) bằng phần mềm trên cùng 1 GPU; các Pod dùng chung toàn bộ nhân tính toán và **dùng chung không gian VRAM** (không có cô lập bộ nhớ hay cô lập lỗi — một Pod ăn hết VRAM sẽ làm Pod kia bị OOM). Hỗ trợ hầu hết GPU NVIDIA (kể cả dòng GeForce RTX).
   - **MIG:** Phân vùng *phần cứng vật lý* (chỉ có trên dòng Datacenter như A100, H100, B200); mỗi phân vùng có SMs, bộ nhớ HBM VRAM và băng thông bộ nhớ riêng biệt hoàn toàn, đảm bảo QoS và cô lập lỗi tuyệt đối.
2. **Vì sao PVC `local-path` không dùng được khi có nhiều node (hoặc khi cần `ReadWriteMany`)?**
   - `local-path` thực chất tạo một thư mục cục bộ trên ổ đĩa của **1 Node duy nhất** (ví dụ `/var/lib/rancher/k3s/storage/...`) và gắn `nodeAffinity` cố định PV vào Node đó. Nếu cụm có Node 2 và Pod bị dời sang Node 2 (hoặc scale ra 2 Pod nằm trên 2 Node khác nhau cần đọc chung cache model `RWX`), Node 2 không thể truy cập ổ đĩa cục bộ của Node 1. Khi lên cụm nhiều Node phải dùng mạng lưu trữ phân tán như Longhorn, NFS, CephFS hoặc Cloud Filestore/EFS.

## 4. Nhật ký lỗi & Cách xử lý (Sự cố thực tế #1)
- **Hiện tượng:** Sau khi cài Helm chart `nvdp/nvidia-device-plugin v0.17.0` thành công, `kubectl get nodes` vẫn báo `GPU-ALLOCATABLE: <none>` và DaemonSet `nvidia-device-plugin` có `DESIRED = 0` Pod.
- **Nguyên nhân gốc rễ:** Chart chính thức có sẵn `nodeAffinity` yêu cầu Node phải có label phần cứng từ Node Feature Discovery (`feature.node.kubernetes.io/pci-10de.present=true` hoặc `nvidia.com/gpu.present=true`). Trên WSL2, GPU được Windows chia sẻ qua bus ảo hóa DirectX (`/dev/dxg`) chứ không đi qua PCIe passthrough (`0x10de`), nên mặc định Node không có label này.
- **Cách khắc phục:** Bổ sung lệnh gắn label chuẩn `kubectl label node --all nvidia.com/gpu.present=true --overwrite` vào `bootstrap/01-k3s.sh`. Ngay sau khi gắn label, DaemonSet lập tức chạy `1/1 Ready` và Node nhận `nvidia.com/gpu: 2`.
