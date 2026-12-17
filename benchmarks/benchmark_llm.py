#!/usr/bin/env python3
"""
LLMK8s Streaming Benchmark Tool (Zero External Dependencies)
Đo lường chuẩn xác 4 chỉ số vàng của nền tảng LLM tự host qua giao thức OpenAI SSE Streaming:
  1. TTFT (Time To First Token) - p50, p95, p99 (ms)
  2. TPOT / ITL (Time Per Output Token) - p50, p95 (ms/token)
  3. E2E Latency (Tổng thời gian hoàn tất request)
  4. System Throughput (Tổng số token/chunk sinh ra mỗi giây trên toàn cụm)

Hỗ trợ cờ --shared-prefix để kiểm thử hiệu quả của Prefix KV-Cache & Intelligent Routing.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
import json
import math
import statistics
import time
import urllib.error
import urllib.request
from typing import List, Optional


SHARED_SYSTEM_CONTEXT = (
    "Bạn là kiến trúc sư hệ thống Cloud-Native và AI Infrastructure cấp cao. "
    "Dưới đây là tài liệu kiến trúc nội bộ dài dùng chung giữa nhiều truy vấn RAG để kiểm thử Prefix KV-Cache:\n"
    + (
        "Kubernetes điều phối các workload suy luận LLM cần tách biệt pha Prefill (tính toán ma trận song song "
        "trên Tensor Cores để khởi tạo bộ nhớ đệm Key-Value Cache) và pha Decode (băng thông bộ nhớ VRAM HBM). "
        "Cơ chế PagedAttention chia nhỏ KV-Cache thành các block không liên tục giúp triệt tiêu phân mảnh bộ nhớ, "
        "cho phép Continuous Batching ghép động nhiều luồng sinh token ở các bước thời gian khác nhau. "
    )
    * 25
)

SAMPLE_PROMPTS = [
    "Giải thích ngắn gọn tại sao HPA theo CPU không hiệu quả cho LLM trên Kubernetes?",
    "So sánh vai trò của TTFT và TPOT trong trải nghiệm người dùng ứng dụng Chat AI.",
    "Nêu 3 lợi ích chính của lượng tử hóa AWQ 4-bit khi triển khai mô hình 7B lên GPU.",
    "Tại sao Pod chạy vLLM trên Kubernetes bắt buộc phải cấu hình /dev/shm lớn hơn 64MB mặc định?",
    "Cơ chế Prefix Caching giúp giảm tải pha Prefill trong hệ thống RAG như thế nào?",
]


@dataclass
class RequestResult:
    success: bool
    ttft_ms: float = 0.0
    tpot_ms: float = 0.0
    e2e_ms: float = 0.0
    output_chunks: int = 0
    error: Optional[str] = None


def percentile(sorted_data: List[float], p: float) -> float:
    if not sorted_data:
        return 0.0
    k = (len(sorted_data) - 1) * (p / 100.0)
    f = math.floor(k)
    c = math.ceil(k)
    if f == c:
        return sorted_data[int(k)]
    return sorted_data[f] * (c - k) + sorted_data[c] * (k - f)


def run_single_request(
    req_id: int,
    url: str,
    api_key: str,
    model: str,
    max_tokens: int,
    shared_prefix: bool,
    timeout: float,
) -> RequestResult:
    system_prompt = (
        SHARED_SYSTEM_CONTEXT
        if shared_prefix
        else "Bạn là trợ lý kỹ thuật trả lời súc tích, chính xác."
    )
    user_prompt = SAMPLE_PROMPTS[req_id % len(SAMPLE_PROMPTS)]

    payload = {
        "model": model,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        "max_tokens": max_tokens,
        "temperature": 0.2,
        "stream": True,
    }

    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
        },
        method="POST",
    )

    t_start = time.perf_counter()
    t_first_token: Optional[float] = None
    output_chunks = 0

    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            for raw_line in resp:
                line = raw_line.decode("utf-8", errors="ignore").strip()
                if not line or not line.startswith("data:"):
                    continue
                data_str = line[5:].strip()
                if data_str == "[DONE]":
                    break

                try:
                    chunk = json.loads(data_str)
                except json.JSONDecodeError:
                    continue

                choices = chunk.get("choices") or []
                if not choices:
                    continue
                delta = choices[0].get("delta") or {}
                content = delta.get("content") or delta.get("reasoning_content")
                if content:
                    now = time.perf_counter()
                    if t_first_token is None:
                        t_first_token = now
                    output_chunks += 1

        t_end = time.perf_counter()
        if t_first_token is None:
            return RequestResult(success=False, error="No token chunks received in SSE stream")

        ttft_ms = (t_first_token - t_start) * 1000.0
        e2e_ms = (t_end - t_start) * 1000.0
        tpot_ms = (
            ((t_end - t_first_token) * 1000.0) / (output_chunks - 1)
            if output_chunks > 1
            else 0.0
        )
        return RequestResult(
            success=True,
            ttft_ms=ttft_ms,
            tpot_ms=tpot_ms,
            e2e_ms=e2e_ms,
            output_chunks=output_chunks,
        )

    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="ignore")[:200]
        return RequestResult(success=False, error=f"HTTP {e.code}: {body}")
    except Exception as e:
        return RequestResult(success=False, error=str(e))


def main() -> None:
    parser = argparse.ArgumentParser(description="LLMK8s OpenAI-Compatible SSE Streaming Benchmark")
    parser.add_argument(
        "--url",
        default="http://localhost:8000/v1/chat/completions",
        help="Endpoint /v1/chat/completions của LiteLLM Gateway hoặc vLLM Service",
    )
    parser.add_argument("--api-key", default="sk-internal-test", help="Bearer API Key")
    parser.add_argument("--model", required=True, help="Tên model cần benchmark")
    parser.add_argument("--requests", type=int, default=30, help="Tổng số lượng request bắn thử")
    parser.add_argument("--concurrency", type=int, default=5, help="Số lượng luồng đồng thời")
    parser.add_argument("--max-tokens", type=int, default=128, help="Số token đầu ra tối đa mỗi request")
    parser.add_argument(
        "--shared-prefix",
        action="store_true",
        help="Đính kèm ngữ cảnh dài dùng chung để kiểm thử tốc độ Prefix KV-Cache",
    )
    parser.add_argument("--timeout", type=float, default=120.0, help="Timeout mỗi request (giây)")
    args = parser.parse_args()

    print("=" * 72)
    print(" LLMK8s STREAMING BENCHMARK")
    print("=" * 72)
    print(f" Target URL     : {args.url}")
    print(f" Model          : {args.model}")
    print(f" Requests       : {args.requests} (Concurrency: {args.concurrency})")
    print(f" Max Tokens     : {args.max_tokens} | Shared Prefix KV-Cache Test: {args.shared_prefix}")
    print("-" * 72)

    results: List[RequestResult] = []
    wall_start = time.perf_counter()

    with ThreadPoolExecutor(max_workers=args.concurrency) as executor:
        futures = [
            executor.submit(
                run_single_request,
                i,
                args.url,
                args.api_key,
                args.model,
                args.max_tokens,
                args.shared_prefix,
                args.timeout,
            )
            for i in range(args.requests)
        ]
        for idx, future in enumerate(as_completed(futures), start=1):
            res = future.result()
            results.append(res)
            status = "OK" if res.success else f"FAIL ({res.error})"
            print(f" [{idx:03d}/{args.requests:03d}] {status} | TTFT={res.ttft_ms:.1f}ms | Chunks={res.output_chunks}")

    wall_duration = time.perf_counter() - wall_start
    ok_results = [r for r in results if r.success]
    fail_results = [r for r in results if not r.success]

    print("=" * 72)
    print(" KẾT QUẢ ĐO LƯỜNG TỔNG HỢP (BENCHMARK SUMMARY)")
    print("=" * 72)
    print(f" Tổng thời gian chạy  : {wall_duration:.2f} s")
    print(f" Tỷ lệ thành công     : {len(ok_results)}/{len(results)} ({(len(ok_results)/len(results))*100:.1f}%)")

    if not ok_results:
        print(" Không có request nào thành công. Vui lòng kiểm tra lại kết nối / model name.")
        return

    ttfts = sorted(r.ttft_ms for r in ok_results)
    tpots = sorted(r.tpot_ms for r in ok_results if r.tpot_ms > 0)
    e2es = sorted(r.e2e_ms for r in ok_results)
    total_chunks = sum(r.output_chunks for r in ok_results)

    print(f" Request Throughput   : {len(ok_results) / wall_duration:.2f} req/s")
    print(f" Token/Chunk Speed    : {total_chunks / wall_duration:.2f} output tokens/s (toàn cụm)")
    print("-" * 72)
    print(
        f" TTFT (Time-To-First-Token) : Avg={statistics.mean(ttfts):7.1f} ms | "
        f"p50={percentile(ttfts, 50):7.1f} ms | p95={percentile(ttfts, 95):7.1f} ms | p99={percentile(ttfts, 99):7.1f} ms"
    )
    if tpots:
        print(
            f" TPOT (Inter-Token Latency) : Avg={statistics.mean(tpots):7.1f} ms | "
            f"p50={percentile(tpots, 50):7.1f} ms | p95={percentile(tpots, 95):7.1f} ms"
        )
    print(
        f" E2E Request Latency        : Avg={statistics.mean(e2es):7.1f} ms | "
        f"p50={percentile(e2es, 50):7.1f} ms | p95={percentile(e2es, 95):7.1f} ms"
    )
    if fail_results:
        print("-" * 72)
        print(f" Mẫu lỗi ghi nhận ({len(fail_results)} lỗi): {fail_results[0].error}")
    print("=" * 72)


if __name__ == "__main__":
    main()
