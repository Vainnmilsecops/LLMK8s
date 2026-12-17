# Ghi chép Tuần 3 (GĐ2b): Giám sát nền với Prometheus, Grafana và Loki

## 1. Kiến thức cốt lõi đã nắm
- **Phân biệt 3 trụ cột Observability:**
  - **Metrics (Prometheus):** Các con số tổng hợp theo chuỗi thời gian (CPU%, RAM, RPS, phân vị p95 TTFT) — rất rẻ về lưu trữ, dùng để vẽ biểu đồ xu hướng và bắn cảnh báo (Alerting).
  - **Logs (Loki + Alloy):** Dòng sự kiện văn bản/JSON chi tiết phát sinh tại từng thời điểm — dùng để tìm nguyên nhân cụ thể khi metrics báo đỏ.
  - **Traces (Langfuse ở GĐ7):** Theo dõi vòng đời của **1 request đơn lẻ** đi xuyên qua nhiều bước (FastAPI $\rightarrow$ Embed $\rightarrow$ Qdrant $\rightarrow$ LiteLLM $\rightarrow$ Ollama/vLLM) để biết bước nào gây trễ hoặc prompt nào gây ảo giác.
- **Loki Low-Cardinality Labels:**
  - Loki chỉ đánh chỉ mục (index) trên **bộ nhãn (stream labels)** chứ không đánh chỉ mục toàn văn nội dung log như Elasticsearch.
  - Nếu gắn nhãn có giá trị thay đổi liên tục theo từng request (như `request_id`, `user_id`, `ip`), mỗi request sẽ tạo ra một stream/chunk riêng biệt làm nổ bộ nhớ RAM index (High-Cardinality explosion). Cách đúng là chỉ gắn nhãn tĩnh (`namespace`, `pod`, `container`, `app`) và lọc `request_id` ở lúc đọc bằng pipeline LogQL: `{namespace="rag-app"} | json | request_id="abc-123"`.

## 2. Bảng đo RAM thực tế so với Ngân sách Mục 3 (`kubectl top pods -A`)

Đo thực tế sau khi cả 6 ArgoCD Applications đạt **`Synced | Healthy`** (Node `desktop-9fc3v8m`: tổng tiêu thụ **2889 MiB / 9947 MiB = 29% RAM**, CPU **1%**, còn trống **~6.8 GiB RAM** cho các giai đoạn AI phía sau!):

| Nhóm thành phần | Ngân sách ước tính (Mục 3) | Đo thực tế (`kubectl top`) | Chênh lệch / Đánh giá |
|---|---|---|---|
| **ArgoCD** (5 pods) | ~800 MiB (0.8 GB) | **444 MiB** (`controller` 332Mi, `repo-server` 53Mi, `server` 26Mi, `appset` 28Mi, `redis` 5Mi) | **Tiết kiệm ~356 MiB** |
| **kube-prometheus-stack** (6 pods) | ~1536 MiB (1.5 GB) | **957 MiB** (`grafana` 453Mi, `prometheus` 437Mi, `alertmanager` 24Mi, `operator` 19Mi, `kube-state-metrics` 15Mi, `node-exporter` 9Mi) | **Tiết kiệm ~579 MiB** |
| **Loki SingleBinary + Alloy** (2 pods) | ~614 MiB (0.6 GB) | **252 MiB** (`alloy` 131Mi, `loki-0` 121Mi) | **Tiết kiệm ~362 MiB** |
| **Sealed Secrets + Device Plugin + Kube-System Pods** | (Tính trong K3s ~0.7 GB) | **126 MiB** (pods) + daemon K3s nền | Rất gọn nhẹ |
| **Tổng toàn cụm hiện tại** | ~3.6 GB | **2889 MiB (~2.82 GiB)** | **Dư hơn ~780 MiB so với dự tính!** |

## 3. Trả lời câu hỏi tự kiểm tra GĐ2b
1. **Vì sao nên dựng giám sát trước ứng dụng (Observability-Early)?**
   - Khi triển khai các thành phần phức tạp ở GĐ3–GĐ5 (Qdrant, Ollama/vLLM ngốn RAM/VRAM, LiteLLM, FastAPI), lỗi khởi động, tràn bộ nhớ (`OOMKilled`) hoặc nghẽn mạng sẽ xảy ra thường xuyên. Có sẵn Prometheus, Grafana và Loki ngay từ đầu giúp ta nhìn thấy ngay biểu đồ RAM dâng tới đâu trước khi Pod chết và tra cứu lại được cả log của container đã bị xóa/restart mà không bị "mù thông tin".
2. **Retention dài ảnh hưởng gì tới RAM và ổ đĩa?**
   - **Ổ đĩa:** TSDB của Prometheus (mỗi 2 giờ nén thành block trên PVC) và các chunk log của Loki tăng tuyến tính theo số ngày retention; nếu để mặc định 15–30 ngày trên ổ WSL2 hạn hẹp sẽ gây đầy đĩa >85% (`DiskPressure`).
   - **RAM:** Dù dữ liệu cũ đã ghi xuống đĩa, khi chạy truy vấn trên khoảng thời gian dài (hoặc khi Compactor gộp chỉ mục TSDB), Prometheus và Loki phải ánh xạ (`mmap`) các chỉ mục series/label và giải nén nhiều chunk vào RAM, làm tăng mức tiêu thụ bộ nhớ đỉnh và dễ gây `OOMKilled`. Giữ retention `2d` (`48h`) và `retentionSize: 4GB` là điểm cân bằng tối ưu cho môi trường laptop.

## 4. Nhật ký lỗi & Cách xử lý
- **Sự cố #4 (`prometheus-node-exporter` lỗi `CreateContainerError` trên WSL2):**
  - *Hiện tượng:* Pod `node-exporter` báo `path "/" is mounted on "/" but it is not a shared or slave mount`.
  - *Nguyên nhân:* Phân vùng gốc `/` trong máy ảo WSL2 không bật chế độ shared mount propagation mặc định như Linux bare-metal, khiến cấu hình mặc định `mountPropagation: HostToContainer` bị containerd từ chối.
  - *Cách xử lý:* Sửa bằng GitOps commit `7d00ca3` thêm `hostRootFsMount.mountPropagation: None` vào `gitops/values/tier1-laptop/kube-prometheus-stack.yaml` -> ArgoCD tự đồng bộ và Pod lên `1/1 Running`.
- **Sự cố #5 (Timeout DNS nội bộ do `/etc/resolv.conf` tự sinh của WSL2 chứa search domain rác):**
  - *Hiện tượng:* Grafana kết nối `http://loki.observability.svc.cluster.local:3100` bị lỗi `lookup loki.observability.svc.cluster.local: i/o timeout` và `coredns` ghi log lỗi `loki.observability.svc.cluster.local.192.168.1.1 -> 10.255.255.254:53: i/o timeout`.
  - *Nguyên nhân:* WSL2 tự sinh `/etc/resolv.conf` có `nameserver 10.255.255.254` kèm `search tail85b0dc.ts.net 192.168.1.1` (từ DHCP router & Tailscale). Vì tên miền `loki.observability.svc.cluster.local` có 4 dấu chấm (`< ndots:5`), Pod tự nối thêm hậu tố `.192.168.1.1` rồi đẩy qua CoreDNS ra stub `10.255.255.254` không định tuyến được từ mạng Pod `10.42.0.0/16`, gây treo 5–10 giây.
  - *Cách xử lý:* Tách riêng `/etc/rancher/k3s/resolv.conf` sạch (`1.1.1.1`, `8.8.8.8`, không chứa search domain rác) và khai báo `resolv-conf` trong `/etc/rancher/k3s/config.yaml` (đã tích hợp vào `bootstrap/01-k3s.sh`). Kết quả: Grafana $\rightarrow$ Loki trả về `200 OK` tức thì và tốc độ fetch Git của ArgoCD giảm còn `25ms`!
