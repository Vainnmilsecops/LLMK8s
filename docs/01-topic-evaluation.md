# Phân tích & Đánh giá Đề tài: Nền tảng LLM Tự Host trên Kubernetes

## 1. Bản chất của đề tài là gì?

Nhiều người mới tiếp cận thường hiểu nhầm việc "đưa LLM lên Kubernetes" chỉ đơn giản là đóng gói một container chạy Ollama hoặc HuggingFace Transformers vào `Deployment` rồi mở `Service`. Nếu chỉ dừng ở mức đó, một máy chủ chạy Docker Compose sẽ đơn giản và hiệu quả hơn nhiều.

**Nền tảng LLM tự host trên Kubernetes (Self-Hosted LLM Platform on K8s)** là việc xây dựng một **Private AI Cloud / Internal LLM-as-a-Service** (tương tự AWS Bedrock hoặc OpenAI API nội bộ). Nền tảng này giải quyết **5 điểm nghẽn kiến trúc cốt lõi** mà Kubernetes truyền thống (vốn thiết kế cho stateless web microservices) không thể xử lý tốt:

### 1.1. Stateful KV-Cache & Định tuyến nhận biết ngữ cảnh (KV-Cache-Aware Routing)
* **Vấn đề:** Quá trình suy luận LLM gồm 2 pha rất khác biệt:
  1. **Prefill Phase (Compute-bound):** Xử lý toàn bộ chuỗi token đầu vào để sinh ra bộ nhớ đệm **Key-Value Cache (KV-Cache)** lưu trên VRAM của GPU.
  2. **Decode Phase (Memory-bandwidth-bound):** Sinh từng token đầu ra dựa trên KV-Cache đã có.
* Nếu Kubernetes `Service` chia tải theo kiểu **Round-Robin** truyền thống, các request có chung System Prompt dài hoặc chung tài liệu RAG ngữ cảnh sẽ bị bắn ngẫu nhiên sang các Pod khác nhau. Hệ quả là mất hoàn toàn **Prefix Cache locality**, buộc GPU phải tính toán lại pha Prefill từ đầu, khiến độ trễ token đầu tiên (**TTFT**) tăng gấp nhiều lần.
* **Giải pháp của nền tảng:** Sử dụng bộ định tuyến thông minh (như *vLLM Production Stack Router*, *Gateway API Inference Extension / llm-d*) để định tuyến request về đúng Pod đang giữ sẵn Prefix KV-Cache nóng và có hàng đợi ngắn nhất.

### 1.2. Điều phối và Chia sẻ GPU (GPU Orchestration)
* Kubernetes mặc định chỉ quản lý CPU và RAM; nó không nhận biết VRAM, Tensor Cores hay nhiệt độ GPU, và mặc định cấp phát độc quyền nguyên card (`nvidia.com/gpu: 1`).
* Nền tảng sử dụng **NVIDIA GPU Operator** để tự động hóa toàn bộ tầng driver, container runtime, và hỗ trợ chia sẻ GPU qua **Time-Slicing / MPS** (cho môi trường Dev hoặc mô hình nhỏ như Embedding/Reranker) hoặc phân vùng cứng **MIG (Multi-Instance GPU)** trên dòng A100/H100, cũng như chạy **Multi-LoRA** (1 Base Model phục vụ hàng chục bản fine-tune LoRA trên cùng 1 GPU).

### 1.3. Autoscaling đặc thù LLM (Why CPU/Memory HPA Fails)
* **Vấn đề:** `HorizontalPodAutoscaler` (HPA) dựa trên CPU hoặc RAM/VRAM hoàn toàn vô tác dụng với LLM. Một engine hiện đại như **vLLM** sử dụng cơ chế *PagedAttention* sẽ cấp phát trước (pre-allocate) tới 85%–90% VRAM ngay khi Pod vừa khởi động xong để làm vùng nhớ KV-Cache, dù lúc đó có 0 request!
* **Giải pháp:** Phải dùng **KEDA** kết nối với Prometheus để scale dựa trên metrics nội tại của engine:
  * Số lượng request đang phải xếp hàng chờ GPU: `vllm:num_requests_waiting`
  * Tỷ lệ lấp đầy vùng nhớ KV-Cache thực tế: `vllm:gpu_cache_usage_perc`

### 1.4. Bài toán Cold-Start hàng chục Gigabyte
* Trọng số (weights) của một mô hình 7B–70B nặng từ **14GB đến 140GB**. Nếu mỗi lần scale thêm Pod mới lại tải trực tiếp từ Internet (Hugging Face Hub), thời gian Cold-Start mất từ 5–20 phút — quá chậm khi tải tăng đột biến.
* Nền tảng giải quyết bằng tầng **Shared Model Cache PVC** (NVMe cục bộ, NFS/CephFS RWX hoặc S3/MinIO nội bộ) kết hợp Pre-loader Job và cấu hình `startupProbe` tách biệt hoàn toàn với `livenessProbe`.

### 1.5. Quản trị Đa người dùng & Kiểm soát Chi phí theo Token (AI Gateway & FinOps)
* Rate-limit của API Gateway truyền thống đếm theo *Request/giây (RPS)*. Với LLM, 1 request tóm tắt tài liệu 64,000 tokens tiêu tốn tài nguyên GPU gấp hàng trăm lần 1 câu chào 20 tokens.
* Nền tảng tích hợp lớp **AI Gateway (LiteLLM Proxy)**: Chuẩn hóa mọi mô hình mã nguồn mở về chuẩn OpenAI API, cấp Virtual Key theo phòng ban, giới hạn hạn ngạch theo **Tokens-Per-Minute (TPM)** và ngân sách USD quy đổi, hỗ trợ **Semantic Caching** (trả kết quả ngay từ Redis/Vector Cache cho câu hỏi tương đồng) và tự động **Fallback** khi mô hình chính quá tải.

---

## 2. Đánh giá Đề tài: Đề tài này có tốt không?

> **Đánh giá tổng quan: 9.5 / 10 — Rất xuất sắc, thực tiễn cao và tạo lợi thế cạnh tranh lớn.**

| Tiêu chí đánh giá | Mức độ | Phân tích chi tiết |
| :--- | :---: | :--- |
| **Tính xu hướng & Nhu cầu thực tế** | ⭐⭐⭐⭐⭐ | Các doanh nghiệp ngân hàng, tài chính, viễn thông, y tế, chính phủ đang chuyển mạnh từ gọi API công cộng sang **Private/Self-hosted LLM** để đảm bảo chủ quyền dữ liệu (Data Privacy) và giảm chi phí khi lưu lượng lớn. |
| **Độ sâu kỹ thuật (Technical Depth)** | ⭐⭐⭐⭐⭐ | Vượt xa các đề tài "làm web chatbot gọi API OpenAI" vốn đã bão hòa. Đề tài kết hợp sâu sắc giữa **Distributed Systems / Kubernetes**, **GPU Systems Performance** và **LLMOps**. |
| **Khả năng đo lường & Chứng minh (Benchmark)** | ⭐⭐⭐⭐⭐ | Rất dễ làm thực nghiệm khoa học đối chứng (A/B Benchmark): có biểu đồ định lượng rõ ràng về mức giảm độ trễ **TTFT**, tốc độ sinh chữ **TPOT**, và mức tăng **Throughput (tokens/s)** khi bật Continuous Batching, Quantization, Prefix Caching và KEDA. |
| **Giá trị CV / Tuyển dụng** | ⭐⭐⭐⭐⭐ | Kỹ sư nắm vững đồng thời K8s + vLLM + GPU Operator + AI Gateway + Observability hiện đang thuộc nhóm nhân sự khan hiếm nhất (AI Infrastructure / MLOps / Platform Engineer). |
| **Rào cản chi phí phần cứng** | ⚠️ Trung bình - Cao | Rào cản lớn nhất là GPU VRAM. Tuy nhiên hoàn toàn **hóa giải được** bằng chiến lược **Hybrid 2-Tier Lab** bên dưới. |

---

## 3. Công thức Quy hoạch Phần cứng & Tính toán VRAM chuẩn xác

Trước khi triển khai bất kỳ mô hình nào lên Kubernetes, kỹ sư nền tảng cần tính toán ngân sách VRAM theo công thức thực tế:

$$\text{VRAM}_{\text{total}} \approx \text{VRAM}_{\text{weights}} + \text{VRAM}_{\text{KV-Cache}} + \text{VRAM}_{\text{overhead (CUDA/Activations)}}$$

1. **Dung lượng Model Weights:**
   * `FP16 / BF16` (16-bit): $\approx \text{Số tỷ tham số (B)} \times 2\text{ GB}$ (VD: Model 7B cần ~14–15 GB).
   * `FP8 / INT8` (8-bit): $\approx \text{Số tỷ tham số (B)} \times 1\text{ GB}$ (VD: Model 7B cần ~7.5 GB).
   * `INT4 — AWQ / GPTQ` (4-bit): $\approx \text{Số tỷ tham số (B)} \times 0.55\text{ GB}$ (VD: Model 7B chỉ cần ~4.2 GB, giữ được ~98-99% chất lượng gốc!).
2. **Dung lượng KV-Cache & Overhead:**
   * Cần chừa tối thiểu **30% – 45% VRAM** còn lại cho KV-Cache để xử lý nhiều request đồng thời (Concurrent Batching) mà không bị tràn bộ nhớ (OOM) hoặc Preemption.

### Bảng chọn Model tham chiếu theo cấu hình phần cứng

| Phân khúc Hạ tầng | GPU khả dụng | Danh mục Model đề xuất (Model Catalog) | Mục đích sử dụng |
| :--- | :--- | :--- | :--- |
| **Tier 0: Laptop / CPU-only** | Không có GPU rời (RAM 16GB+) | `Qwen2.5-0.5B-Instruct` hoặc `Llama-3.2-1B-Instruct` (vLLM CPU / llama.cpp) | Phát triển kiến trúc K8s, test AI Gateway, Auth, GitOps, Grafana với chi phí 0đ. |
| **Tier 1: PC / Laptop Gaming** | 1x RTX 3060 / 4060 / 4070 (8GB–12GB VRAM) | `Qwen2.5-3B-Instruct-AWQ` hoặc `Qwen2.5-7B-Instruct-AWQ` (giới hạn `max-model-len=4096`) + `bge-small` | Chạy đầy đủ toàn bộ hệ thống trên K3s / WSL2 cục bộ và đo benchmark cơ bản. |
| **Tier 2: Single Cloud / Lab GPU** | 1x NVIDIA L4 / RTX 3090 / 4090 / A10G (24GB VRAM) | `Qwen2.5-7B-Instruct-AWQ` + `Qwen2.5-Coder-7B-AWQ` + `BAAI/bge-m3` (chia sẻ hoặc chạy Multi-LoRA) | Cấu hình chuẩn mực nhất để demo Đồ án xuất sắc hoặc MVP doanh nghiệp vừa. |
| **Tier 3: Production Cluster** | 2x–4x NVIDIA L40S (48GB) hoặc A100/H100 (80GB) | `Qwen2.5-32B/72B-AWQ`, `Llama-3.3-70B-FP8` (Tensor Parallelism `--tp=2` hoặc `4`) | Phục vụ hàng trăm người dùng đồng thời trong môi trường Production doanh nghiệp. |

> **Mẹo tối ưu chi phí khi làm Đồ án / R&D:** Xây dựng và kiểm thử 100% mã nguồn Infrastructure-as-Code ở **Tier 0 / Tier 1** tại máy cá nhân. Khi cần thu thập số liệu thực nghiệm và quay video demo tải lớn, thuê 2 node GPU L4/A10G dạng **Spot Instance** trên Cloud trong 4–5 giờ (tổng chi phí chỉ khoảng **5 – 10 USD**), dùng Helm/ArgoCD triển khai tự động toàn bộ stack lên để chạy benchmark rồi hủy cụm.
