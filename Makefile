SHELL := /bin/bash
PROFILE ?= tier1-laptop
KUBECONFIG ?= $(HOME)/.kube/config

.PHONY: help check-env install-tools up down status test-gpu bench seal-secret

help: ## Hiển thị danh sách lệnh hỗ trợ
	@echo "LLMK8s Makefile (PROFILE=$(PROFILE))"
	@echo "------------------------------------------------------------"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

check-env: ## [GĐ0] Kiểm tra GPU, systemd, ổ đĩa và các CLI trong WSL2
	@echo "=== 1. WSL2 Kernel & Systemd ==="
	@uname -r
	@ps -p 1 -o comm=
	@echo "=== 2. Dung lượng ổ đĩa trống ==="
	@df -h / /mnt/d 2>/dev/null || df -h /
	@echo "=== 3. NVIDIA GPU trong WSL2 ==="
	@nvidia-smi --query-gpu=name,driver_version,memory.total,memory.free --format=csv
	@echo "=== 4. Phiên bản CLI ==="
	@for cmd in kubectl helm k9s kubeseal argocd python3; do \
		if command -v $$cmd >/dev/null 2>&1; then \
			echo "  [OK] $$cmd -> $$(command -v $$cmd)"; \
		else \
			echo "  [MISSING] $$cmd"; \
		fi; \
	done

install-tools: ## [GĐ0] Cài đặt kubectl, helm, k9s, kubeseal, argocd CLI trong Ubuntu WSL2
	bash bootstrap/00-wsl-tools.sh

up: ## [GĐ1-GĐ2] Khởi dựng hoặc bật lại cụm K3s, GPU Runtime & Storage theo PROFILE
	PROFILE=$(PROFILE) bash bootstrap/01-k3s.sh
	@if [ -f bootstrap/02-argocd.sh ]; then \
		PROFILE=$(PROFILE) bash bootstrap/02-argocd.sh; \
	fi

down: ## [GĐ1] Dừng dịch vụ K3s trong WSL2 để giải phóng RAM/VRAM khi nghỉ
	@if command -v k3s-killall.sh >/dev/null 2>&1; then \
		sudo systemctl stop k3s && sudo k3s-killall.sh; \
		echo "Đã dừng toàn bộ K3s và container để giải phóng RAM/VRAM."; \
	else \
		echo "K3s chưa được cài đặt."; \
	fi

status: ## Xem trạng thái Node, GPU allocatable, PVC và toàn bộ Pod trên cluster
	@if command -v kubectl >/dev/null 2>&1 && [ -f "$(KUBECONFIG)" ]; then \
		echo "=== NODES & GPU ALLOCATABLE ==="; \
		kubectl get nodes -o custom-columns='NAME:.metadata.name,STATUS:.status.conditions[-1].type,VERSION:.status.nodeInfo.kubeletVersion,CPU:.status.allocatable.cpu,MEM:.status.allocatable.memory,GPU:.status.allocatable.nvidia\.com/gpu'; \
		echo "=== PERSISTENT VOLUME CLAIMS ==="; \
		kubectl get pvc -A; \
		echo "=== PODS ==="; \
		kubectl get pods -A; \
	else \
		echo "[Chưa có KUBECONFIG tại $(KUBECONFIG)] Hãy chạy 'make up' trước."; \
	fi

test-gpu: ## [GĐ1] Chạy Pod kiểm thử RTX 4060 + bind llm-model-cache-pvc rồi tự dọn Pod
	kubectl delete pod gpu-pvc-smoketest -n ai-platform --ignore-not-found
	kubectl apply -f platform/gpu/gpu-smoketest-pod.yaml
	@echo "Đang chờ Pod gpu-pvc-smoketest kéo image và chạy nvidia-smi..."
	@for i in $$(seq 1 60); do \
		PHASE=$$(kubectl get pod gpu-pvc-smoketest -n ai-platform -o jsonpath='{.status.phase}' 2>/dev/null || true); \
		if [ "$$PHASE" = "Succeeded" ] || [ "$$PHASE" = "Failed" ]; then break; fi; \
		sleep 2; \
	done
	kubectl logs gpu-pvc-smoketest -n ai-platform
	kubectl get pvc -n ai-platform
	kubectl delete pod gpu-pvc-smoketest -n ai-platform

seal-secret: ## [GĐ2a] Mã hóa Secret (VD: make seal-secret IN=raw.yaml OUT=gitops/secrets/x.yaml)
	@test -n "$(IN)" && test -n "$(OUT)" || (echo "Cách dùng: make seal-secret IN=<secret-raw.yaml> OUT=gitops/secrets/<ten>.yaml" && exit 1)
	kubeseal --format=yaml --controller-name=sealed-secrets --controller-namespace=sealed-secrets < "$(IN)" > "$(OUT)"
	@echo "Đã tạo SealedSecret tại $(OUT). Hãy xóa file plaintext $(IN)!"

bench: ## [GĐ7] Chạy công cụ đo TTFT, TPOT và Throughput
	python3 benchmarks/benchmark_llm.py --help
