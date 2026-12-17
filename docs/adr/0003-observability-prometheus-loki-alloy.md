# ADR-0003: Giám sát nền với kube-prometheus-stack, Loki SingleBinary và Grafana Alloy

- **Ngày:** 2026-12-17
- **Trạng thái:** Accepted
- **Giai đoạn:** GĐ2b

## 1. Bối cảnh (Context)
Theo nguyên tắc **Observability-Early**, nền tảng giám sát metrics và gom log phải hoạt động ổn định trước khi triển khai các thành phần dữ liệu và AI (Qdrant, Ollama, vLLM, LiteLLM, FastAPI). Ràng buộc lớn nhất ở `tier1-laptop` là toàn bộ tầng giám sát không được vượt quá ~2.1 GB RAM trên cụm K3s WSL2 10 GB RAM.

## 2. Quyết định (Decision)
Triển khai 100% qua ArgoCD Multi-Source Applications (tách Helm values theo profile tại `gitops/values/tier1-laptop/`):
1. **`kube-prometheus-stack` `v96.5.0`** (Prometheus Operator `v0.95.2`, Grafana `13.4.0`):
   - Đặt `retention: 2d`, `retentionSize: "4GB"`, PVC `5Gi` (`local-path`), và `serviceMonitorSelectorNilUsesHelmValues: false` để tự động thu thập `ServiceMonitor` từ mọi namespace ứng dụng về sau.
   - Bật `ServerSideApply=true` trên ArgoCD Application để xử lý các CRD lớn hơn 262 KB.
   - Tắt các target không tồn tại độc lập trên K3s (`kubeEtcd`, `kubeControllerManager`, `kubeScheduler`, `kubeProxy`) và đặt `hostRootFsMount.mountPropagation: None` cho `node-exporter` trên WSL2.
   - Quản lý tài khoản quản trị Grafana bằng `SealedSecret` (`gitops/secrets/grafana-admin-secret.yaml`).
2. **`grafana/loki` `v7.7.0`** (Loki `3.6.20`):
   - Chạy chế độ `SingleBinary` lưu trực tiếp trên `filesystem` (PVC `5Gi`, retention `48h`), tắt hoàn toàn Memcached (`chunksCache`, `resultsCache`) và MinIO để tiết kiệm >2 GB RAM.
3. **`grafana/alloy` `v1.17.0`** (Alloy `v1.23.0`):
   - Thay thế cho `Promtail` (đã ngừng phát triển tính năng mới / deprecated).
   - Thu thập log qua Kubernetes Pod Logs API với bộ nhãn tĩnh ít biến động (`namespace`, `pod`, `container`, `app`) và tắt `crds.create: false` để không xung đột CRD với Prometheus Operator.

## 3. Các phương án khác đã cân nhắc (Alternatives)
- **ELK / EFK Stack (Elasticsearch + Fluentd + Kibana):** Riêng JVM của Elasticsearch đã tiêu tốn tối thiểu 2–4 GB RAM và tốn nhiều CPU đánh chỉ mục toàn văn (full-text index), không phù hợp cho laptop 16 GB RAM chạy kèm LLM.
- **Loki SimpleScalable + MinIO + Memcached (mặc định của chart Loki v7):** Sinh ra >6 Pod và yêu cầu hàng GB RAM cho bộ đệm Memcached, dư thừa đối với quy mô 1 node.
- **Promtail:** Đã bước vào giai đoạn bảo trì/ngừng phát triển để nhường chỗ cho Grafana Alloy (hỗ trợ chuẩn OpenTelemetry và cấu hình thống nhất).

## 4. Hệ quả & Đánh đổi (Consequences)
- **Tích cực:** Tổng RAM thực tế đo được của toàn bộ `kube-prometheus-stack` (~957 MiB) + `Loki & Alloy` (~252 MiB) chỉ tốn **~1.18 GiB RAM** (tiết kiệm gần **900 MB** so với ngân sách 2.1 GB dự kiến!). Grafana tự động nhận sẵn cả Prometheus lẫn Loki Datasource ngay khi khởi động.
- **Hạn chế / Rủi ro cần theo dõi:**
  - Chế độ Loki `SingleBinary` + `filesystem` không mở rộng ngang (horizontal scale) qua nhiều node; khi chuyển lên cụm Production nhiều node cần đổi `storage.type` sang S3/MinIO.
