# ADR-0002: Quản trị cụm theo Pull-based GitOps với ArgoCD và Sealed Secrets

- **Ngày:** 2026-12-17
- **Trạng thái:** Accepted
- **Giai đoạn:** GĐ2a

## 1. Bối cảnh (Context)
Nền tảng LLMK8s gồm nhiều thành phần hạ tầng và ứng dụng (Monitoring, Qdrant, Redis, Postgres, LiteLLM, Ollama/vLLM, FastAPI RAG) chạy trên cụm K3s giới hạn 10 GB RAM trong WSL2, đồng thời mã nguồn đặt trên repository GitHub công khai (`https://github.com/Vainnmilsecops/LLMK8s`). Chúng tôi cần:
1. Mọi thay đổi trên cụm phải tái lập được 100% từ Git (`make up`), không dùng `kubectl apply` thủ công sau bước bootstrap.
2. Lưu trữ được mật khẩu/API key (Grafana, Postgres, LiteLLM, Langfuse) ngay trong Git công khai một cách an toàn tuyệt đối.
3. Không cần mở port NAT từ Internet vào laptop WSL2 mà cluster vẫn tự động cập nhật nhanh dưới 5 phút sau khi push code.

## 2. Quyết định (Decision)
- Chọn **ArgoCD `v2.13.3`** (Helm chart `argo/argo-cd` pin phiên bản **`7.7.21`**) triển khai theo mô hình **App-of-Apps** (`gitops/root-app.yaml` quản lý `gitops/apps/*.yaml`):
  - Bật `automated: { prune: true, selfHeal: true }` cho toàn bộ Application.
  - Tắt `dex` và `notifications` để tiết kiệm ~300 MB RAM; giảm `timeout.reconciliation` xuống **`60s`** để ArgoCD chủ động poll GitHub nhanh không cần Webhook.
- Chọn **Bitnami Sealed Secrets `0.27.3`** (Helm chart `sealed-secrets` pin phiên bản **`2.17.0`** từ `https://bitnami.github.io/sealed-secrets`, gắn `sync-wave: "-5"`):
  - Sử dụng khóa bất đối xứng (RSA 4096-bit): `kubeseal` dùng khóa công khai để mã hóa `Secret` thành `SealedSecret` an toàn để commit lên Git public; chỉ Controller bên trong cụm giữ khóa bí mật để giải mã.
  - Tự động sao lưu và khôi phục Master Key tại `~/.config/llmk8s/sealed-secrets-master-key.yaml` (`chmod 600`, nằm ngoài Git repo) trong `bootstrap/02-argocd.sh`.

## 3. Các phương án khác đã cân nhắc (Alternatives)
- **CI Push-based (`kubectl apply` / `helm upgrade` trực tiếp từ GitHub Actions):** Bắt buộc phải phơi bày K3s API Server của laptop ra Internet (qua tunnel) và lưu `kubeconfig` quyền cluster-admin trên GitHub Secrets — rủi ro bảo mật rất cao nếu lộ CI secret, và không có khả năng tự phục hồi (`self-heal`) khi ai đó sửa/xóa nhầm trên cluster.
- **FluxCD:** Rất nhẹ và tốt, nhưng ArgoCD có giao diện trực quan (UI cây tài nguyên, xem diff/log trực tiếp) thuận tiện hơn nhiều cho việc học, gỡ lỗi và quay video demo đồ án.
- **External Secrets Operator + HashiCorp Vault / Cloud KMS:** Quá nặng về vận hành (hoặc phụ thuộc tài khoản Cloud trả phí) so với quy mô cụm K3s một node trên laptop.

## 4. Hệ quả & Đánh đổi (Consequences)
- **Tích cực:** Mọi secret trên GitHub public đều ở dạng mã hóa `SealedSecret`; xóa/hỏng tài nguyên trên K3s được ArgoCD tự khôi phục trong ~30–40 giây; thêm/xóa ứng dụng chỉ cần `git push` (tự đồng bộ sau ~60 giây).
- **Hạn chế / Rủi ro cần theo dõi:**
  - Nếu mất file sao lưu `~/.config/llmk8s/sealed-secrets-master-key.yaml` đồng thời xóa trắng ổ đĩa WSL2, toàn bộ các file trong `gitops/secrets/` sẽ phải mã hóa lại. Cần giữ bản backup khóa cẩn thận ngoài repo.
