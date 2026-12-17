# Ghi chép Tuần 0 (GĐ0): Chuẩn bị máy và repo

## 1. Kiến thức cốt lõi đã học
- **Docker:** Image & Layer caching, multi-stage build, non-root user, volume vs bind mount.
- **Kubernetes cơ bản:**
  - `Pod`, `Deployment`, `ReplicaSet`, `Service` (`ClusterIP`, `NodePort`).
  - `ConfigMap` vs `Secret`, `Namespace`, `resources.requests` vs `resources.limits`.
- **GPU trên WSL2:** Driver NVIDIA cài trên Windows host, chia sẻ xuống Linux kernel WSL2 qua `/dev/dxg` và thư viện `/usr/lib/wsl/lib/libcuda.so`.

## 2. Kết quả kiểm tra máy ban đầu (16/12/2026)
- **GPU:** NVIDIA GeForce RTX 4060 Laptop GPU (8 GB VRAM, trống ~6.5 GB).
- **RAM / CPU:** 16 GB RAM, 16 luồng xử lý.
- **Tiến độ chuẩn bị môi trường GĐ0:**
  - [x] Chuyển distro `Ubuntu-24.04` từ ổ `C:` sang `D:\WSL\Ubuntu-24.04` (bật `sparseVhd`) và gỡ bản `Ubuntu` cũ (ổ `C:` tăng từ 18 GB lên ~27.6 GB trống; ổ `D:` còn ~49.5 GB trống).
  - [x] Áp dụng `%UserProfile%\.wslconfig` (`memory=10GB`, `processors=12`, `swap=4GB`, `autoMemoryReclaim=gradual`, `sparseVhd=true`) và xác nhận `systemd=true` trong `Ubuntu-24.04`.
  - [x] Cài đặt đủ 5 CLI (`kubectl v1.31.4`, `helm v3.16.4`, `k9s v0.32.7`, `kubeseal 0.27.3`, `argocd v2.13.3`) và chạy `make check-env` xanh toàn bộ.
  - [ ] Cập nhật Driver NVIDIA trên Windows từ `537.45` (CUDA 12.2) lên bản mới nhất (CUDA 12.6+).
  - [ ] Tự viết tay `Deployment` + `Service` cho `nginx`, chạy thử và xóa.

## 3. Trả lời câu hỏi tự kiểm tra GĐ0
1. **Pod khác Deployment ở điểm nào?**
   - *(Ghi câu trả lời của bạn vào đây sau khi thực hành)*
2. **Pod không đặt `limits` sẽ ra sao khi node hết RAM?**
   - *(Ghi câu trả lời của bạn vào đây sau khi thực hành)*

## 4. Nhật ký lỗi & Cách xử lý
- **Vướng mắc:** ...
- **Nguyên nhân & Cách khắc phục:** ...
