SHELL := /bin/bash
PROFILE ?= tier1-laptop
KUBECONFIG ?= $(HOME)/.kube/config
SEALED_KEY_BACKUP ?= $(HOME)/.config/llmk8s/sealed-secrets-master-key.yaml

.PHONY: help check-env install-tools up down status test-gpu argocd-password argocd-ui grafana-password grafana-ui backup-sealed-key seal-secret bench

help: ## Hiển thị danh sách lệnh hỗ trợ
	@echo "LLMK8s Makefile (PROFILE=$(PROFILE))"
	@echo "------------------------------------------------------------"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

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

up: ## [GĐ1-GĐ2a] Khởi dựng K3s, GPU Runtime, Storage, ArgoCD & đồng bộ GitOps
	PROFILE=$(PROFILE) bash bootstrap/01-k3s.sh
	PROFILE=$(PROFILE) bash bootstrap/02-argocd.sh

down: ## [GĐ1] Dừng dịch vụ K3s trong WSL2 để giải phóng RAM/VRAM khi nghỉ
	@if command -v k3s-killall.sh >/dev/null 2>&1; then \
		sudo systemctl stop k3s && sudo k3s-killall.sh; \
		echo "Đã dừng toàn bộ K3s và container để giải phóng RAM/VRAM."; \
	else \
		echo "K3s chưa được cài đặt."; \
	fi

status: ## Xem trạng thái Node, GPU, ArgoCD Applications, PVC và toàn bộ Pod
	@if command -v kubectl >/dev/null 2>&1 && [ -f "$(KUBECONFIG)" ]; then \
		echo "=== NODES & GPU ALLOCATABLE ==="; \
		kubectl get nodes -o custom-columns='NAME:.metadata.name,STATUS:.status.conditions[-1].type,VERSION:.status.nodeInfo.kubeletVersion,CPU:.status.allocatable.cpu,MEM:.status.allocatable.memory,GPU:.status.allocatable.nvidia\.com/gpu'; \
		if kubectl get crd applications.argoproj.io >/dev/null 2>&1; then \
			echo "=== ARGOCD APPLICATIONS ==="; \
			kubectl get applications -n argocd; \
		fi; \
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

argocd-password: ## [GĐ2a] Hiển thị URL và mật khẩu admin ban đầu của ArgoCD UI
	@echo "URL (Windows port-forward) : http://localhost:8080  (chạy 'make argocd-ui')"
	@echo "URL (Traefik trong WSL2)   : http://argocd.localtest.me"
	@echo "Username                   : admin"
	@printf "Password                   : "
	@kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d && echo ""

argocd-ui: ## [GĐ2a] Mở cổng http://localhost:8080 ra trình duyệt Windows (tránh đụng HTTP.sys cổng 80)
	@echo "Mở trình duyệt Windows tại: http://localhost:8080 (Nhấn Ctrl+C để dừng)"
	kubectl port-forward svc/argocd-server -n argocd 8080:80

grafana-password: ## [GĐ2b] Hiển thị URL và mật khẩu admin của Grafana (giải mã từ SealedSecret)
	@echo "URL (Windows port-forward) : http://localhost:3000  (chạy 'make grafana-ui')"
	@echo "URL (Traefik trong WSL2)   : http://grafana.localtest.me"
	@printf "Username                   : "
	@kubectl -n observability get secret grafana-admin-secret -o jsonpath="{.data.admin-user}" | base64 -d && echo ""
	@printf "Password                   : "
	@kubectl -n observability get secret grafana-admin-secret -o jsonpath="{.data.admin-password}" | base64 -d && echo ""

grafana-ui: ## [GĐ2b] Mở cổng http://localhost:3000 ra trình duyệt Windows để xem Grafana & Loki
	@echo "Mở trình duyệt Windows tại: http://localhost:3000 (Nhấn Ctrl+C để dừng)"
	kubectl port-forward svc/kube-prometheus-stack-grafana -n observability 3000:80

backup-sealed-key: ## [GĐ2a] Sao lưu khóa giải mã của Sealed Secrets ra ngoài Git repo
	@mkdir -p "$$(dirname "$(SEALED_KEY_BACKUP)")"
	@kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > "$(SEALED_KEY_BACKUP)"
	@chmod 600 "$(SEALED_KEY_BACKUP)"
	@echo "Đã sao lưu khóa Sealed Secrets an toàn tại: $(SEALED_KEY_BACKUP)"

seal-secret: ## [GĐ2a] Mã hóa Secret (VD: make seal-secret IN=raw.yaml OUT=gitops/secrets/x.yaml)
	@test -n "$(IN)" && test -n "$(OUT)" || (echo "Cách dùng: make seal-secret IN=<secret-raw.yaml> OUT=gitops/secrets/<ten>.yaml" && exit 1)
	kubeseal --format=yaml --controller-name=sealed-secrets --controller-namespace=sealed-secrets < "$(IN)" > "$(OUT)"
	@echo "Đã tạo SealedSecret tại $(OUT). Hãy xóa ngay file plaintext $(IN)!"

bench: ## [GĐ7] Chạy công cụ đo TTFT, TPOT và Throughput
	python3 benchmarks/benchmark_llm.py --help
