# LLMK8s — Nền tảng RAG & Self-Hosted LLM chuẩn DevSecOps/GitOps trên K3s

**LLMK8s** là kiến trúc hoàn chỉnh kết hợp **DevSecOps / GitOps (`CI + Trivy Scan + ArgoCD`)** với **Self-Hosted AI Platform (`FastAPI RAG + Qdrant + LiteLLM + Ollama/vLLM`)** và **Observability (`Prometheus + Grafana + Loki` + `Langfuse Cloud`)** trên cụm **Kubernetes (K3s)**.

---

## 1. Kiến trúc Luồng Hệ thống Hoàn chỉnh (Upgraded Production Flow)

Sơ đồ dưới đây nâng cấp từ thiết kế gốc, bổ sung các mắt xích chuẩn Production (Pull-based GitOps qua Registry, Traefik Ingress, luồng Embedding 2 chiều, Redis Semantic Cache, PVC lưu trữ bền vững và Dual-Engine Ollama/vLLM):

```mermaid
flowchart TD
    %% Luồng Vận hành CI/CD & GitOps
    subgraph CICD["Luồng Vận hành: DevSecOps & Pull-based GitOps"]
        DEV["Git Push Code"] --> CI["CI Pipeline (Unit Test, SAST, Trivy Scan)"]
        CI -->|"Push Image"| REG[("Container Registry (GHCR / Harbor)")]
        CI -->|"Bump Image Tag"| GITOPS[("GitOps Repo (Helm / Kustomize)")]
    end

    %% Cụm Kubernetes K3s
    subgraph K3S["Cụm Kubernetes (K3s)"]
        ARGO["ArgoCD (Auto Sync & Self-Heal)"]

        subgraph APP_PLANE["Luồng Xử lý AI & RAG"]
            ING["Traefik Ingress (TLS, Rate-Limit, SSE Stream)"]
            RAG["App RAG - FastAPI (Query & Document Ingestion)"]
            QDRANT[("Qdrant Vector DB + PVC")]
            GW["LiteLLM AI Gateway (/v1/chat & /v1/embeddings)"]
            PG[("PostgreSQL (Virtual Keys & Spend)")]
            REDIS[("Redis Stack (Semantic Cache & TPM Quota)")]

            subgraph SERVING["Pluggable Model Serving + Shared Model PVC (subPath)"]
                OLLAMA["Ollama (GGUF: Engine chính ở Tier 0/1)"]
                VLLM["vLLM (AWQ: Benchmark / Tier 2 Cloud GPU + KEDA)"]
            end
        end

        subgraph OBS_PLANE["Luồng Giám sát trong Cụm"]
            PLG["Prometheus + Grafana + Loki (Alloy)"]
        end
    end

    LF["Langfuse Cloud (RAG Tracing & Prompt Audit)"]

    USER(["Người dùng (Chat / Upload Tài liệu)"]) --> ING
    ING --> RAG
    RAG <-->|"1. Lưu & Truy vấn Vector"| QDRANT
    RAG -->|"2. Embed & Generate (OpenAI SDK)"| GW
    GW <--> PG
    GW <--> REDIS
    GW --> OLLAMA
    GW --> VLLM

    GITOPS -->|"Pull Sync"| ARGO
    REG -.->|"Pull Image"| K3S
    ARGO -.->|"Quản lý toàn cụm"| APP_PLANE & OBS_PLANE
    RAG & GW & VLLM -.->|"Metrics & Logs"| PLG
    RAG & GW -.->|"Async RAG Trace"| LF
```

---

## 2. Cấu trúc Thư mục Dự án

```text
LLMK8s/
├── Makefile                                  # up, down, status, check-env, bench, seal-secret
├── bootstrap/                                # Cài 1 lần: .wslconfig mẫu, CLI tools, k3s, ArgoCD
├── gitops/                                   # ArgoCD root-app, apps/, values/<profile>/, secrets/
├── platform/                                 # Manifest nền: gateway (LiteLLM), gpu, storage (PVC)
├── charts/llm-serving/                       # Helm Chart cho vLLM + ServiceMonitor + KEDA
├── apps/rag-api/                             # FastAPI RAG service, Dockerfile, pytest (GĐ5)
├── scripts/                                  # Tiện ích kiểm thử gateway, nạp tài liệu & eval
├── eval/questions.yaml                       # Bộ 10 câu hỏi mẫu đánh giá chất lượng RAG (GĐ5)
├── benchmarks/                               # Công cụ bắn tải SSE đo TTFT, TPOT & Throughput
├── docs/                                     # Đánh giá đề tài, lộ trình 12 tuần, notes/, adr/
└── .github/workflows/                        # CI pipeline: ruff, pytest, Trivy, Gitleaks (GĐ6)
```

---

## 3. Lộ trình xây dựng (12 tuần, vừa học vừa làm)

Chi tiết từng tuần (học gì, làm gì, tiêu chí nghiệm thu, câu tự kiểm tra), hiện trạng repo, ngân sách VRAM/RAM và rủi ro xem tại [`docs/02-implementation-roadmap.md`](./docs/02-implementation-roadmap.md).

**Profile mặc định: `tier1-laptop`** (GPU 8GB VRAM, RAM 16GB, K3s trong WSL2): Ollama dùng GPU làm engine chính, vLLM chỉ bật khi benchmark.

| Tuần | Giai đoạn | Kết quả cần đạt | Trạng thái |
|---|---|---|---|
| 0 | GĐ0. Chuẩn bị máy và repo | WSL2, driver, công cụ, cấu trúc repo, `Makefile` | Hoàn thành |
| 1 | GĐ1. K3s, GPU runtime, storage | Pod thấy GPU qua `nvidia-smi`, PVC bind được | Hoàn thành |
| 2 | GĐ2a. ArgoCD và Sealed Secrets | Mọi thay đổi cluster đi qua Git | Chưa bắt đầu |
| 3 | GĐ2b. Prometheus, Grafana, Loki | Xem được metrics và log của cluster | Chưa bắt đầu |
| 4 | GĐ3. Qdrant, Redis, Ollama, vLLM | Sinh text và embedding từ trong cluster | Chưa bắt đầu |
| 5 | GĐ4. LiteLLM Gateway | 1 URL, API key, rate limit, cache | Chưa bắt đầu |
| 6–7 | GĐ5. App RAG (FastAPI) | Đạt ≥ 7/10 câu hỏi mẫu, có trích dẫn | Chưa bắt đầu |
| 8 | GĐ6. CI/CD khép kín | Push code là tự deploy < 5 phút | Chưa bắt đầu |
| 9–10 | GĐ7. LLMOps, autoscale, benchmark | Dashboard, cảnh báo, bảng benchmark | Chưa bắt đầu |
| 11 | GĐ8. Hoàn thiện và demo | `make up` dựng lại từ đầu, README, ADR, video | Chưa bắt đầu |

> Repo hiện mới có bản nháp chart vLLM, config LiteLLM, PVC, time-slicing và công cụ benchmark. Các thành phần còn lại được xây dần theo lộ trình trên.
