# Lộ trình Xây dựng LLMK8s: Vừa học vừa làm, GitOps-First trên K3s

Lộ trình 12 tuần (tuần 0 đến tuần 11), mỗi tuần 8–10 giờ, để đi từ repo hiện tại đến một nền tảng RAG + LLM tự host chạy thật, có GitOps, CI/CD, giám sát và số liệu benchmark.

Nguyên tắc giữ nguyên từ bản trước: **GitOps-First & Observability-Early**. ArgoCD và giám sát có mặt trước khi deploy ứng dụng, để mọi bước sau đều đi qua Git và có log, metrics để gỡ lỗi.

```text
Git push → CI (lint, test, build, Trivy, Gitleaks) → Registry (GHCR) + commit tag vào gitops/
        → ArgoCD (pull, auto-sync, self-heal)
        → K3s [Traefik → FastAPI RAG → Qdrant + LiteLLM (Postgres, Redis) → Ollama | vLLM]
        → Prometheus + Grafana + Loki, Langfuse (cloud)
```

---

## 1. Bảng theo dõi tiến độ

Cập nhật cột Trạng thái mỗi cuối tuần. Chỉ sang giai đoạn mới khi đạt mục **Nghiệm thu**.

| Tuần | Giai đoạn | Kết quả cần đạt | Trạng thái |
|---|---|---|---|
| 0 | GĐ0. Chuẩn bị máy và repo | WSL2, driver, công cụ, cấu trúc repo, `Makefile` | Hoàn thành |
| 1 | GĐ1. K3s, GPU runtime, storage | Pod thấy GPU qua `nvidia-smi`, PVC bind được | Hoàn thành |
| 2 | GĐ2a. ArgoCD và Sealed Secrets | Mọi thay đổi cluster đi qua Git | Hoàn thành |
| 3 | GĐ2b. Prometheus, Grafana, Loki | Xem được metrics và log của cluster | Hoàn thành |
| 4 | GĐ3. Qdrant, Redis, Ollama, vLLM | Sinh text và embedding từ trong cluster | Chưa bắt đầu |
| 5 | GĐ4. LiteLLM Gateway | 1 URL, API key, rate limit, cache | Chưa bắt đầu |
| 6–7 | GĐ5. App RAG (FastAPI) | Đạt ≥ 7/10 câu hỏi mẫu, có trích dẫn | Chưa bắt đầu |
| 8 | GĐ6. CI/CD khép kín | Push code là tự deploy < 5 phút | Chưa bắt đầu |
| 9–10 | GĐ7. LLMOps, autoscale, benchmark | Dashboard, cảnh báo, bảng benchmark | Chưa bắt đầu |
| 11 | GĐ8. Hoàn thiện và demo | `make up` dựng lại từ đầu, README, ADR, video | Chưa bắt đầu |

---

## 2. Hiện trạng repo (17/12/2026)

| Thành phần | Trạng thái | Việc còn phải làm (giai đoạn) |
|---|---|---|
| `Makefile`, `bootstrap/00-wsl-tools.sh`, `01-k3s.sh`, `02-argocd.sh` | Hoàn thành (GĐ0–GĐ2a) | Tự động hóa trọn gói K3s, GPU, ArgoCD & sao lưu/khôi phục khóa Sealed Secrets |
| `gitops/root-app.yaml` & `gitops/apps/sealed-secrets.yaml` | Hoàn thành (GĐ2a) | Đã `Synced` & `Healthy`, kiểm thử xong Self-Heal (36s) và Auto-Prune (63s) |
| `platform/gpu/time-slicing-config.yaml` & `gpu-smoketest-pod.yaml` | Hoàn thành (GĐ1) | Đã chạy tốt với `nvidia-device-plugin v0.17.0` (`nvidia.com/gpu: 2`) |
| `platform/storage/model-cache-pvc.yaml` & `platform/namespaces.yaml` | Hoàn thành (GĐ1) | Đã `Bound` 40Gi `local-path`, tạo sẵn thư mục `ollama/` & `huggingface/` |
| `charts/llm-serving` (vLLM) | Bản nháp | GPU và `runtimeClassName` thành tùy chọn; resources theo profile; pin tag image; kiểm tra lại tên metric KEDA (GĐ3, GĐ7) |
| `platform/gateway/litellm-config.yaml` | Bản nháp | Thêm Postgres; bỏ `optional: true` của master key; sửa cache; thống nhất namespace; pin tag image (GĐ4) |
| `kube-prometheus-stack`, `loki`, `alloy` & `grafana-admin-secret` | Hoàn thành (GĐ2b) | Cả 6 ArgoCD Apps `Synced & Healthy`; tổng RAM cụm chỉ ~2.82 GiB (29%) |
| Ollama, Qdrant, Redis, Postgres | Chưa có | GĐ3, GĐ4 |
| `apps/rag-api` (FastAPI) | Đã có khung thư mục | GĐ5 |
| `.github/workflows/` | Đã có khung thư mục | GĐ6 |

---

## 3. Profile phần cứng

Cấu hình mặc định của repo là **Tier 1 (laptop có GPU nhỏ)**. Giá trị theo profile nằm ở `gitops/values/<profile>/`.

| Profile | Phần cứng | Engine chính | Model chat | Embedding | Ghi chú |
|---|---|---|---|---|---|
| `tier0-cpu` | Không GPU, RAM 16GB | Ollama (CPU) | `qwen2.5:1.5b` | `nomic-embed-text` | Chậm, đủ để làm toàn bộ phần hạ tầng |
| **`tier1-laptop`** (mặc định) | RTX 4060 Laptop 8GB VRAM, RAM 16GB, WSL2 | Ollama (GPU) | `qwen2.5:3b` (thử `7b` nếu VRAM đủ) | `bge-m3` (hỗ trợ tiếng Việt tốt) | vLLM chỉ bật khi benchmark, **không chạy cùng lúc với Ollama** |
| `tier2-cloud-gpu` | 1–2 GPU 24GB (L4, A10G), thuê theo giờ | vLLM | `Qwen2.5-7B-Instruct-AWQ` | `bge-m3` | Dùng để demo KEDA scale vLLM và benchmark tải lớn |

### Ngân sách VRAM cho Tier 1 (ước tính)

Card 8GB, Windows và các app đã chiếm khoảng 1.5GB, còn trống khoảng 6.5GB.

| Cấu hình | Chiếm dụng | Kết luận |
|---|---|---|
| Ollama `qwen2.5:3b` + `bge-m3` | ~2 + ~1.2 GB + KV-cache | An toàn, nên dùng mặc định |
| Ollama `qwen2.5:7b` + `bge-m3` | ~4.7 + ~1.2 GB + KV-cache | Rất sát; Ollama có thể đẩy một phần sang CPU và chậm đi |
| vLLM `Qwen2.5-3B-Instruct-AWQ`, `max-model-len 4096`, `gpu-memory-utilization 0.6`, `--enforce-eager` | ~4.8 GB (cố định) | Chạy được, tắt CUDA Graph tiết kiệm ~1GB VRAM; phải tắt Ollama trước |

### Ngân sách RAM cho Tier 1 (ước tính, giới hạn WSL2 ở 10–11GB)

| Thành phần | RAM |
|---|---|
| K3s (control plane, Traefik, CoreDNS) | ~0.7 GB |
| ArgoCD (cấu hình tối giản) | ~0.8 GB |
| kube-prometheus-stack (tắt exporter thừa, retention 2 ngày) | ~1.5 GB |
| Loki (single binary) + Alloy | ~0.6 GB |
| Postgres + Redis Stack + Qdrant | ~1.0 GB |
| LiteLLM (1 replica trên laptop) | ~0.6 GB |
| Ollama (phần RAM ngoài VRAM) | ~1.0–2.0 GB |
| FastAPI RAG (1–3 replica) | ~0.3–0.9 GB |
| **Tổng** | **~6.5–8.5 GB** |

Không bật đồng thời Langfuse tự host (dùng bản cloud) hoặc vLLM với `memory: 12Gi` như bản nháp hiện tại.

---

## 4. Quy ước chung

- **Namespace:** `argocd`, `observability`, `ai-platform` (Ollama, vLLM, LiteLLM, Postgres, Redis, Qdrant), `rag-app` (FastAPI), `sealed-secrets`, `nvidia-device-plugin`.
- **Tên service nội bộ:** `<service>.<namespace>.svc.cluster.local`, ví dụ `redis.ai-platform`, `litellm-gateway.ai-platform:4000`.
- **Phiên bản:** pin tag image và phiên bản Helm chart cụ thể cho mọi thành phần, không dùng `latest` hay `main-stable`. Ghi lý do chọn phiên bản vào ADR.
- **Secret:** không commit secret dạng plaintext. Mọi secret đi qua Sealed Secrets.
- **Cách làm mỗi tuần:** Học (~3 giờ, ghi vào `docs/notes/tuan-NN.md`), Làm (~5–6 giờ), Tổng kết (~1 giờ: trả lời câu tự kiểm tra, viết nhật ký lỗi: vướng gì, xử lý ra sao).

### Cấu trúc repo mục tiêu

```text
LLMK8s/
├── Makefile                    # up, down, status, bench, seal-secret
├── bootstrap/                  # Cài 1 lần: k3s, GPU runtime, ArgoCD, root app
├── gitops/
│   ├── root-app.yaml           # ArgoCD app-of-apps
│   ├── apps/                   # Mỗi thành phần một Application
│   ├── values/<profile>/       # Helm values theo profile
│   └── secrets/                # SealedSecret (đã mã hóa)
├── platform/                   # Manifest thô: gateway, gpu, storage, ...
├── charts/llm-serving/         # Helm chart vLLM
├── apps/rag-api/               # FastAPI, Dockerfile, tests
├── scripts/                    # Script nạp tài liệu, tiện ích
├── eval/questions.yaml         # Bộ câu hỏi mẫu kèm đáp án mong đợi
├── benchmarks/
├── docs/{notes,adr}/
└── .github/workflows/
```

---

## GĐ0 (Tuần 0): Chuẩn bị máy và repo

**Mục tiêu:** máy sẵn sàng chạy K3s có GPU trong WSL2, repo có khung.

**Học**
- Docker: image, layer, multi-stage build, volume, network.
- Kubernetes cơ bản: Pod, Deployment, Service, ConfigMap, Secret, Namespace, `requests/limits`.
- WSL2: cách GPU được chia sẻ từ Windows vào Linux (driver nằm ở phía Windows).

**Làm**
- [ ] Đảm bảo ổ đĩa chứa WSL2 còn trống tối thiểu **70–80GB** (image vLLM, model và monitoring khá nặng; K3s mặc định bật `DiskPressure` khi ổ đĩa đầy 85% và sẽ tự xóa image/evict pod).
- [ ] Cập nhật driver NVIDIA trên Windows lên bản mới nhất (bản 537 hiện tại chỉ hỗ trợ tới CUDA 12.2, chưa đủ cho image vLLM mới).
- [ ] Tạo `%UserProfile%\.wslconfig`: `memory=10GB` (nâng lên `11GB` khi tắt bớt trình duyệt để chạy benchmark), `processors=12`, `swap=4GB`, `autoMemoryReclaim=gradual`, `sparseVhd=true`.
- [ ] Trong Ubuntu-24.04 bật systemd (`/etc/wsl.conf`: `[boot] systemd=true`), kiểm tra `nvidia-smi` chạy được trong WSL.
- [ ] Cài `kubectl`, `helm`, `k9s`, `kubeseal`, `argocd` CLI.
- [ ] Tạo khung thư mục theo mục 4, `Makefile` có target `up`, `down`, `status` (để trống, điền dần).
- [ ] Viết tay Deployment + Service cho nginx, deploy trên một cluster thử, truy cập rồi xóa.

**Nghiệm thu:** `nvidia-smi` chạy trong WSL; tự viết được Deployment + Service không cần chép mẫu.

**Tự kiểm tra:** Pod khác Deployment ở điểm nào? Pod không đặt `limits` sẽ ra sao khi node hết RAM?

---

## GĐ1 (Tuần 1): K3s, GPU runtime và storage

**Mục tiêu:** cụm K3s một node trong WSL2, pod dùng được GPU, có PVC.

**Học**
- K3s: Traefik và Local-Path Provisioner có sẵn; containerd.
- `RuntimeClass` và device plugin: Kubernetes biết đến GPU như thế nào (`nvidia.com/gpu`).
- Vì sao **không dùng GPU Operator trên WSL2**: GPU Operator cài driver lên node, còn ở WSL2 driver thuộc Windows. Thay vào đó dùng NVIDIA Container Toolkit + nvidia-device-plugin.
- PV, PVC, StorageClass, access mode RWO và RWX.

**Làm**
- [x] `bootstrap/01-k3s.sh`: cài gói `nvidia-container-toolkit` (chỉ cài package để có binary, **không** chạy `nvidia-ctk runtime configure` ghi đè `/etc/containerd/config.toml` của hệ thống), sau đó cài K3s. K3s tự sinh cấu hình containerd riêng, nhận runtime `nvidia` và tạo `RuntimeClass nvidia` nếu toolkit đã có trước khi K3s khởi động.
- [x] Cài nvidia-device-plugin bằng Helm vào namespace `nvidia-device-plugin`, với `runtimeClassName: nvidia` (gắn label `nvidia.com/gpu.present=true` trên Node vì WSL2 không phơi bày bus PCIe `0x10de`).
- [x] Chuyển `platform/gpu/time-slicing-config.yaml` sang định dạng config của device plugin (2 replica). Ghi chú rõ: time-slicing **không chia VRAM**, hai pod dùng chung GPU vẫn có thể làm nhau hết bộ nhớ.
- [x] Sửa `platform/storage/model-cache-pvc.yaml` (đặt trong namespace `ai-platform`): `storageClassName: local-path`, dung lượng phù hợp ổ đĩa (`40Gi`), dùng chung cho cả Ollama và vLLM qua `subPath`.
- [x] Pod thử chạy `nvidia-smi` với `runtimeClassName: nvidia` và `nvidia.com/gpu: 1` (`make test-gpu`).
- [x] Ghi các bước vào `make up` (phần bootstrap).

**Nghiệm thu:** `kubectl get nodes` báo `Ready`; node có `nvidia.com/gpu: 2` trong `allocatable`; pod thử in ra thông tin RTX 4060; PVC ở trạng thái `Bound`.

**Tự kiểm tra:** Time-slicing khác MIG thế nào? Vì sao PVC `local-path` không dùng được khi có nhiều node?

---

## GĐ2a (Tuần 2): ArgoCD và Sealed Secrets

**Mục tiêu:** từ đây trở đi, mọi thay đổi trên cluster đều đi qua Git.

**Học**
- Helm: chart, values, template, release; dùng `helm template` để xem manifest thật.
- GitOps: Git là nguồn sự thật; deploy kiểu push và kiểu pull khác nhau thế nào.
- ArgoCD: Application, sync, self-heal, prune, app-of-apps, sync wave.
- Sealed Secrets: mã hóa bằng khóa công khai của controller, chỉ cluster giải mã được.

**Làm**
- [x] `bootstrap/02-argocd.sh`: cài ArgoCD bằng Helm (chart `7.7.21` -> `v2.13.3`, cấu hình tối giản: tắt Dex/Notifications, 1 replica, đặt `timeout.reconciliation: 60s` trong `argocd-cm`), apply `gitops/root-app.yaml`.
- [x] `gitops/apps/`: Application cho Sealed Secrets (`2.17.0` -> `0.27.3`) và một app `nginx-demo` mẫu; bật `auto-sync`, `self-heal`, `prune`.
- [x] Xóa tay deployment nginx, quan sát ArgoCD tự tạo lại (khôi phục sau 36 giây), sau đó xóa app qua Git commit (tự động prune sau 63 giây).
- [x] Sao lưu khóa của Sealed Secrets ra ngoài repo (`~/.config/llmk8s/sealed-secrets-master-key.yaml`, quyền `0600`, tự động khôi phục khi dựng lại cluster).
- [x] Thêm target `make seal-secret` và `make backup-sealed-key` để mã hóa & sao lưu khóa nhanh.

**Nghiệm thu:** thêm hoặc xóa một app chỉ bằng commit; không còn `kubectl apply` bằng tay ngoài `bootstrap/`.

**Tự kiểm tra:** Self-heal giải quyết vấn đề gì? Vì sao deploy kiểu pull an toàn hơn việc cho CI giữ kubeconfig?

---

## GĐ2b (Tuần 3): Giám sát nền với Prometheus, Grafana và Loki

**Mục tiêu:** có metrics và log của cluster trước khi deploy ứng dụng.

**Học**
- Metrics, logs và traces khác nhau thế nào.
- Prometheus: scrape, ServiceMonitor, PromQL cơ bản (`rate`, `sum by`, `histogram_quantile`).
- Loki: label, LogQL; vì sao không gắn label có giá trị thay đổi liên tục (như `request_id`).

**Làm**
- [x] Application cho kube-prometheus-stack (`96.5.0`) trong `observability`: retention 2 ngày, tắt các thành phần không cần, đặt `serviceMonitorSelectorNilUsesHelmValues: false` để nhận ServiceMonitor ở mọi namespace.
- [x] Application cho Loki (`7.7.0`, chế độ single binary, lưu trên filesystem) và Grafana Alloy (`1.17.0`) để gom log container.
- [x] Truy cập Grafana qua Traefik Ingress (`grafana.localtest.me` hoặc `make grafana-ui` port-forward), mật khẩu admin qua SealedSecret (`gitops/secrets/grafana-admin-secret.yaml`).
- [x] Ghi lại RAM thực tế của từng thành phần (`docs/notes/tuan-02b.md`), so với bảng ngân sách ở mục 3 (tổng cụm 2889 MiB / 29% RAM, tiết kiệm ~780 MiB so với dự tính).

**Nghiệm thu:** xem được CPU/RAM từng pod trên Grafana; xem log realtime của namespace `argocd` trong Explore (Loki).

**Tự kiểm tra:** Vì sao nên dựng giám sát trước ứng dụng? Retention dài ảnh hưởng gì tới RAM và ổ đĩa?

---

## GĐ3 (Tuần 4): Tầng dữ liệu và model serving

**Mục tiêu:** Qdrant, Redis, Ollama chạy trong `ai-platform`; chart vLLM chạy được theo profile.

**Học**
- LLM ở góc nhìn vận hành: token, context window, token/giây, TTFT, TPOT.
- Lượng tử hóa (GGUF Q4 so với AWQ 4-bit); vì sao 8GB VRAM chạy được model 3–7B.
- Ollama khác vLLM thế nào: Ollama dễ dùng, phục vụ ít người; vLLM có PagedAttention và continuous batching, chịu tải đồng thời cao.
- Model embedding khác model chat; vì sao RAG cần cả hai.
- StatefulSet, readiness/liveness/startup probe, Job.

**Làm**
- [ ] Qdrant (Helm chart chính thức) với PVC, bật `/metrics`, ServiceMonitor.
- [ ] Redis **Stack** (có module tìm kiếm vector, cần cho semantic cache ở GĐ4), PVC nhỏ.
- [ ] Ollama: Deployment 1 replica, `runtimeClassName: nvidia`, `nvidia.com/gpu: 1`, mount `llm-model-cache-pvc` với `subPath: ollama` vào `/root/.ollama`, Job pull `qwen2.5:3b` và `bge-m3`.
- [ ] Đo VRAM và token/giây với `qwen2.5:3b` và `qwen2.5:7b`, ghi vào `docs/notes`.
- [ ] Sửa `charts/llm-serving`:
  - [ ] Thêm `gpu.enabled`, `runtimeClassName` và `modelCache.subPath` (`huggingface`) vào values (tắt GPU thì không xin `nvidia.com/gpu`).
  - [ ] Pin tag image vLLM.
  - [ ] Thêm `gitops/values/tier1-laptop/vllm.yaml`: `Qwen2.5-3B-Instruct-AWQ`, `maxModelLen: 4096`, `gpuMemoryUtilization: 0.6`, `maxNumSeqs: 16`, `extraArgs: ["--enforce-eager"]` (bỏ bước capture CUDA Graph để không bị OOM lúc khởi động trên card 8GB), `memory` requests 4Gi, limits 6Gi, `shmSize: 2Gi`.
- [ ] Application vLLM để `replicas: 0` theo mặc định ở Tier 1, chỉ bật khi benchmark.

**Nghiệm thu:** từ một pod khác, gọi Ollama sinh được text và embedding; tạo được collection trong Qdrant; restart pod Ollama không phải tải lại model; bật vLLM (sau khi scale Ollama về 0) gọi được `/v1/chat/completions`.

**Tự kiểm tra:** Vì sao vLLM chiếm gần hết VRAM ngay khi khởi động dù chưa có request? Vì sao Tier 1 không chạy cùng lúc được Ollama và vLLM?

---

## GĐ4 (Tuần 5): LiteLLM Gateway

**Mục tiêu:** một URL và API key duy nhất cho mọi tác vụ AI; app không phụ thuộc engine.

**Học**
- Mẫu API gateway: xác thực, rate limit, routing, fallback.
- API tương thích OpenAI; lợi ích khi đổi model.
- LiteLLM: master key và virtual key; vì sao virtual key, ngân sách và thống kê chi tiêu cần Postgres.
- Cache chính xác (`redis`) khác semantic cache (`redis-semantic`) thế nào.

**Làm**
- [ ] Postgres (Helm, 1 replica, PVC), mật khẩu qua SealedSecret.
- [ ] Sửa `litellm-config.yaml`:
  - [ ] Thêm `database_url` từ secret; bỏ `optional: true` của master key để gateway không thể chạy mà không có xác thực.
  - [ ] Route `internal-chat` (Ollama) và `internal-embedding` (Ollama `bge-m3`); route `internal-chat-vllm` dùng khi benchmark.
  - [ ] Bật cache, trỏ tới `redis.ai-platform`. Bắt đầu với `type: redis` (cache chính xác), sau đó thử `redis-semantic` với `internal-embedding` và ghi lại tỉ lệ cache hit.
  - [ ] Pin tag image LiteLLM, giảm còn 1 replica ở Tier 1.
- [ ] Tạo 2 virtual key: `dev` và `demo` với `rpm` khác nhau.
- [ ] `scripts/test_gateway.sh`: không key thì 401, key sai thì 401, vượt giới hạn thì 429, gọi cả chat lẫn embedding.
- [ ] Bật ServiceMonitor cho `/metrics` của LiteLLM.

**Nghiệm thu:** script kiểm thử chạy đúng; dùng 1 URL `http://litellm-gateway.ai-platform:4000/v1` và 1 key gọi được cả `/v1/embeddings` lẫn `/v1/chat/completions`; không có secret plaintext trong repo.

**Tự kiểm tra:** Nếu thay Ollama bằng vLLM hoặc API ngoài, app có phải sửa code không? Semantic cache có thể trả lời sai trong trường hợp nào?

---

## GĐ5 (Tuần 6–7): App RAG (FastAPI)

**Mục tiêu:** dịch vụ FastAPI nạp tài liệu và trả lời câu hỏi có trích dẫn, có streaming.

**Học**
- RAG từng bước: chunking có chồng lấn, embedding, tìm top-k, ghép prompt, trích dẫn nguồn.
- Qdrant: collection, payload, lọc theo metadata; hybrid search (dense + sparse).
- FastAPI: async, Pydantic, `StreamingResponse` với SSE; pytest với mock.

**Làm**
- Tuần 6: luồng nạp tài liệu
  - [ ] `POST /api/v1/documents/ingest`: nhận PDF, DOCX, Markdown; tách văn bản; chunk khoảng 500 token, overlap khoảng 50; embed theo batch qua LiteLLM; upsert vào Qdrant kèm `file`, `page`.
  - [ ] Chọn bộ tài liệu thật: 20–30 runbook hoặc một phần docs Kubernetes.
  - [ ] Soạn `eval/questions.yaml`: 10 câu hỏi kèm đáp án mong đợi và tài liệu nguồn.
- Tuần 7: luồng hỏi đáp và đóng gói
  - [ ] `POST /api/v1/chat/stream`: embed câu hỏi, tìm trong Qdrant, ghép prompt có trích dẫn, stream SSE từ LiteLLM.
  - [ ] `GET /healthz`, `/metrics` (prometheus-fastapi-instrumentator); đo riêng thời gian tìm kiếm và thời gian sinh câu trả lời.
  - [ ] Log JSON có `request_id`.
  - [ ] Dockerfile multi-stage, user non-root; pytest cho chunking và ghép prompt.
  - [ ] `scripts/eval.py`: chạy 10 câu hỏi, chấm đúng/sai, in tỉ lệ.
  - [ ] Deploy vào `rag-app` qua ArgoCD, mở qua Traefik Ingress (tắt buffer để SSE chạy mượt).

**Nghiệm thu:** `scripts/eval.py` đạt ≥ 7/10 câu đúng và có trích dẫn đúng tài liệu; câu trả lời hiện dần (streaming) qua Ingress.

**Tự kiểm tra:** Chunk quá dài hoặc quá ngắn ảnh hưởng gì tới câu trả lời? Vì sao app gọi embedding qua LiteLLM thay vì gọi thẳng Ollama?

---

## GĐ6 (Tuần 8): CI/CD khép kín với GitOps

**Mục tiêu:** CI không chạm vào cluster; push code là phiên bản mới tự lên cluster.

**Học**
- GitHub Actions: workflow, job, cache, secrets, `permissions`.
- GHCR; tag image theo commit SHA.
- Bảo mật chuỗi cung ứng: Trivy, Gitleaks, image nhỏ, non-root.

**Làm**
- [ ] Giới hạn trigger workflow theo đường dẫn `paths: ['apps/rag-api/**', '.github/workflows/**']` để các commit chỉnh sửa manifest trong `gitops/` (của bạn hoặc của bot) không kích hoạt build lại image `rag-api`.
- [ ] Workflow cho pull request: `ruff`, `pytest`, build image (không push), Gitleaks.
- [ ] Workflow cho `main`: build, Trivy (dừng nếu có CRITICAL), push `ghcr.io/<user>/rag-api:sha-<short>`, commit `image.tag` mới vào `gitops/values/`.
- [ ] Nếu repo GHCR để private: tạo `imagePullSecret` bằng SealedSecret.
- [ ] Smoke test sau deploy: chạy 2 câu trong `eval/questions.yaml`.

**Nghiệm thu:** sửa một dòng code rồi merge; CI xanh; trong vòng 5 phút ArgoCD đưa phiên bản mới lên, không gián đoạn (rolling update, readiness probe).

**Tự kiểm tra:** Vì sao không dùng tag `latest`? Rollback trong GitOps làm thế nào?

---

## GĐ7 (Tuần 9–10): LLMOps, autoscale và benchmark

**Mục tiêu:** trả lời được bằng số liệu: hệ thống chậm ở đâu, chịu được bao nhiêu tải, mỗi tối ưu giúp được bao nhiêu.

**Học**
- SLI/SLO; vì sao dùng p95 thay vì trung bình.
- HPA so với KEDA; vì sao scale LLM theo CPU/RAM không hiệu quả.
- Tracing RAG với Langfuse.

**Làm**
- Tuần 9: giám sát chuyên sâu
  - [ ] Dashboard Grafana lưu dạng JSON trong Git: request/giây, p95 latency, tỉ lệ lỗi của FastAPI và LiteLLM; thời gian tìm kiếm so với thời gian sinh; token/giây; VRAM (Tier 1 lấy từ metrics của Ollama/vLLM vì DCGM exporter không chạy trên WSL2).
  - [ ] SLO, ví dụ "95% câu hỏi có token đầu tiên dưới 3 giây"; 2 cảnh báo: vi phạm SLO, pod restart liên tục.
  - [ ] Kết nối LiteLLM và FastAPI với **Langfuse Cloud** (gói miễn phí), key qua SealedSecret.
- Tuần 10: autoscale và benchmark
  - [ ] HPA cho `rag-api` (1–3 replica) theo CPU.
  - [ ] KEDA cho vLLM: viết sẵn trong chart nhưng **chỉ bật ở `tier2-cloud-gpu`**. Kiểm tra tên metric trên `/metrics` của phiên bản vLLM đã pin (các bản mới đổi `vllm:gpu_cache_usage_perc` thành `vllm:kv_cache_usage_perc`).
  - [ ] Chạy `benchmarks/benchmark_llm.py` với 1, 5, 10 người dùng đồng thời cho các cấu hình, **chạy lần lượt**, không chạy song song:
    - Ollama so với vLLM (cùng model 3B).
    - Cache tắt so với bật (LiteLLM).
    - vLLM bật và tắt prefix caching (cờ `--shared-prefix`).
  - [ ] Lưu kết quả vào `benchmarks/results/` và bảng trong README.

**Nghiệm thu:** nhìn dashboard trả lời được "chậm ở bước tìm kiếm hay bước model"; có bảng benchmark trước/sau và giải thích được từng kết quả.

**Tự kiểm tra:** Nếu model là điểm nghẽn, vì sao tăng số pod `rag-api` gần như không giúp gì? Vì sao vLLM vượt Ollama khi có nhiều người dùng đồng thời?

---

## GĐ8 (Tuần 11): Hoàn thiện và demo

**Mục tiêu:** người khác đọc README là tự dựng lại được hệ thống.

**Làm**
- [ ] Xóa cluster, chạy `make up` dựng lại từ đầu; sửa mọi bước còn phải làm tay.
- [ ] README: mô tả ngắn, sơ đồ kiến trúc, yêu cầu phần cứng theo profile, hướng dẫn `make up`, bảng benchmark, hạn chế đã biết.
- [ ] `docs/adr/`: 5–7 ADR ngắn, ví dụ K3s trên WSL2, device plugin thay vì GPU Operator, Ollama làm engine mặc định ở Tier 1, LiteLLM, Qdrant, Sealed Secrets, Langfuse Cloud.
- [ ] Video demo 2–3 phút: nạp tài liệu, hỏi đáp có trích dẫn, xem dashboard, push code và xem tự deploy.
- [ ] Từ nhật ký lỗi, viết 3 câu chuyện "sự cố và cách xử lý".
- [ ] (Tùy chọn) Thuê 1–2 GPU 24GB trong vài giờ, dựng profile `tier2-cloud-gpu` bằng `make up`, demo KEDA scale vLLM, chạy benchmark tải lớn rồi xóa cluster.

**Nghiệm thu:** một người chưa biết dự án dựng được hệ thống chỉ bằng README.

**Tự kiểm tra:** Trình bày được toàn bộ dự án trong 2 phút không? Nếu làm lại, bạn sẽ đổi quyết định nào?

---

## 5. Rủi ro và cách xử lý

| Rủi ro | Dấu hiệu | Cách xử lý |
|---|---|---|
| Hết RAM trong WSL2 | Pod bị `OOMKilled`, WSL treo | Giảm retention Prometheus, 1 replica cho mọi thứ, tắt vLLM khi không benchmark, giữ `memory=10GB` khi mở nhiều app Windows |
| Đầy ổ đĩa WSL2 (>85%) | Node báo `DiskPressure`, pod bị evict, image lớn tự biến mất | Giữ trống ≥ 70GB, bật `sparseVhd=true`, dọn image cũ bằng `sudo k3s crictl rmi --prune` |
| Hết VRAM | Ollama chậm hẳn (đẩy sang CPU), vLLM lỗi khi khởi động | Dùng model 3B, bật `--enforce-eager`, giảm `max-model-len`, đóng app nặng GPU trên Windows |
| Driver không tương thích image vLLM | Lỗi CUDA khi khởi động | Cập nhật driver Windows, pin tag vLLM tương thích |
| K3s mất GPU sau khi khởi động lại WSL | Node không còn `nvidia.com/gpu` | Kiểm tra `nvidia-smi` trong WSL trước, restart pod device plugin |
| Mất khóa Sealed Secrets | Không giải mã được secret khi dựng lại cluster | Sao lưu khóa ra ngoài repo ngay ở GĐ2a |
| Chậm tiến độ | Kéo dài quá 2 tuần ở một giai đoạn | Cắt phần tùy chọn (semantic cache, hybrid search, Tier 2), giữ tiêu chí nghiệm thu cốt lõi |
