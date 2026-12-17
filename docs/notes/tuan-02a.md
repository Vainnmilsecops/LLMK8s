# Ghi chép Tuần 2 (GĐ2a): ArgoCD và Sealed Secrets

## 1. Kiến thức cốt lõi đã nắm
- **Mô hình App-of-Apps & Sync Wave:** Chỉ cần bootstrap duy nhất 1 `Application` gốc (`gitops/root-app.yaml`) trỏ vào thư mục `gitops/apps/`. Dùng annotation `argocd.argoproj.io/sync-wave` để ép thứ tự khởi tạo (ví dụ `sealed-secrets` chạy ở wave `-5` trước khi các ứng dụng ở wave `0` nạp `SealedSecret`).
- **3 trụ cột tự động hóa của ArgoCD:**
  - `auto-sync`: Tự áp dụng cấu hình mới khi Git có commit mới.
  - `selfHeal: true`: Liên tục đối chiếu trạng thái thực trên K3s với Git; nếu ai đó sửa/xóa tay bằng `kubectl`, ArgoCD tự động ghi đè lại đúng chuẩn Git.
  - `prune: true`: Khi xóa file manifest khỏi Git, ArgoCD tự động xóa tài nguyên tương ứng trên K3s để không tồn đọng rác.
- **Cơ chế khóa bất đối xứng của Sealed Secrets:** Controller sinh cặp khóa Private/Public lưu trong `Secret` của namespace `sealed-secrets`. Lệnh `kubeseal` lấy Public Cert để mã hóa (mỗi secret gắn cứng với `name` + `namespace` mặc định chống copy sang namespace khác), chỉ Controller trong cluster có Private Key mới giải mã ra `Secret` thật.

## 2. Kết quả thực nghiệm & Nghiệm thu (17/12/2026)
- [x] `bootstrap/02-argocd.sh` + `bootstrap/argocd-values.yaml`: Cài ArgoCD `v2.13.3` (chart `7.7.21`) tối giản, chu kỳ poll `60s`.
- [x] `gitops/root-app.yaml` & `gitops/apps/sealed-secrets.yaml` (chart `2.17.0` -> `0.27.3`): Đạt trạng thái **`Synced | Healthy`**.
- [x] **Kiểm thử Self-Heal thực tế:** Triển khai `nginx-demo` qua Git, sau đó chạy `kubectl delete deployment nginx-demo -n demo-nginx` -> ArgoCD phát hiện sai lệch và **tự tạo lại Deployment + Pod `1/1 Running` sau 36 giây**.
- [x] **Kiểm thử Sao lưu khóa & `make seal-secret`:** Đã sao lưu khóa tại `/home/vainnm/.config/llmk8s/sealed-secrets-master-key.yaml` (quyền `0600`, nằm ngoài Git repo) và mã hóa thử thành công `SealedSecret` bằng `make seal-secret`.
- [x] **Kiểm thử Xóa ứng dụng qua Git (`prune: true`):** Xóa `gitops/apps/nginx-demo.yaml` ở commit `5671a9d` và `git push` (không đụng `kubectl`) -> **Sau 63 giây**, ArgoCD tự động gỡ sạch `nginx-demo` khỏi cụm K3s.

## 3. Trả lời câu hỏi tự kiểm tra GĐ2a
1. **Self-heal giải quyết vấn đề gì?**
   - Giải quyết bài toán **Configuration Drift (Trôi dạt cấu hình)**: Trong thực tế vận hành, kỹ sư thường dùng `kubectl edit` hoặc `kubectl delete` nóng để chữa cháy lúc sự cố rồi quên cập nhật lại vào Git, khiến trạng thái thật của cluster lệch dần khỏi mã nguồn và không thể dựng lại giống hệt khi gặp thảm họa. `selfHeal: true` biến Git thành nguồn sự thật duy nhất (Single Source of Truth) bằng cách tự động khôi phục mọi thay đổi thủ công trái phép về đúng trạng thái trên Git.
2. **Vì sao deploy kiểu Pull (ArgoCD kéo từ Git) an toàn hơn việc cho CI giữ `kubeconfig` (Push)?**
   - **Không lộ quyền tối cao ra ngoài cụm:** Với mô hình Push, hệ thống CI bên ngoài (GitHub Actions) phải giữ `kubeconfig` / token có quyền `cluster-admin` để tạo/sửa mọi thứ trên K8s. Nếu CI bị lộ secret hoặc dính lỗ hổng supply-chain ở một thư viện thứ 3, kẻ tấn công chiếm quyền điều khiển toàn bộ cụm sản xuất.
   - **Không cần mở cổng API Server ra Internet:** Với mô hình Pull, ArgoCD nằm sẵn **bên trong** mạng nội bộ K3s và chỉ mở kết nối chiều đi (outbound HTTPS 443) ra GitHub/Registry. K8s API Server hoàn toàn đóng kín trước Internet (đặc biệt phù hợp cho cụm On-prem / WSL2 sau NAT).

## 4. Nhật ký lỗi & Cách xử lý
- **Sự cố #2 (WSL2 tự ngủ ngầm khi không giữ phiên terminal):**
  - *Hiện tượng:* Các Pod của K3s và ArgoCD bị tăng số lần `RESTARTS` và báo `lookup argocd-redis: i/o timeout` giữa các lệnh chạy rời rạc.
  - *Nguyên nhân:* Windows WSL2 mặc định tự động tạm dừng/tắt distro nền sau ~8–15 giây khi tất cả tiến trình `wsl.exe` đóng lại, khiến `systemd` và `k3s` bị tắt/bật lại.
  - *Cách xử lý:* Thêm `vmIdleTimeout=-1` vào `.wslconfig` và giữ 1 tab terminal `Ubuntu-24.04` mở trong suốt phiên làm việc với K3s.
- **Sự cố #3 (URL Helm repo mới & cờ `ServerSideApply` của Sealed Secrets):**
  - *Hiện tượng:* URL cũ `https://bitnami-labs.github.io/sealed-secrets` trả về `404 Not Found`; sau khi đổi sang URL mới, `Deployment/sealed-secrets` báo `OutOfSync` dù `Healthy`.
  - *Cách xử lý:* Cập nhật `repoURL` sang `https://bitnami.github.io/sealed-secrets` và bỏ cờ `ServerSideApply=true` không cần thiết trong `gitops/apps/sealed-secrets.yaml` -> Ứng dụng chuyển sang `Synced | Healthy` 100%.
- **Lưu ý truy cập UI từ Windows:** Trên máy Windows hiện tại, tiến trình hệ thống `System (PID 4 / HTTP.sys)` đang chiếm cổng `127.0.0.1:80`, nên mở `http://argocd.localtest.me` từ trình duyệt Windows sẽ bị Windows chặn trả về 404 (dù bên trong WSL2 gọi Traefik vẫn trả 200 OK). Đã bổ sung lệnh `make argocd-ui` mở `http://localhost:8080` ra trình duyệt Windows cực gọn.
