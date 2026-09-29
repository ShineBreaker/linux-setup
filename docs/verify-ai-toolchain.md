# verify-ai-toolchain.sh — AI 容器工具链逐项验证（pass/fail/warn）

- 源码：`scripts/verify-ai-toolchain.sh`
- 调用方：`just verify-ai [name]`（默认容器 `ai-fedora`）

## 检查项

包管理器（uv/bun）、Python 与 `~/.venv/ai` venv 内 OpenVINO、`~/llama.cpp/build/bin/llama-server` 与 `~/models/*.gguf`、`~/bin/start-llm`、tabby（可选 warn）、宿主与容器两侧 `/dev/dri`、`/dev/accel/accel0` 存在性与可读性、`http://localhost:8099` 的 `/v1/models`、`/v1/completions`、`/v1/chat/completions` 三个 OpenAI 端点。

容器不在运行即退出 1；末尾汇总，`FAIL>0` 时退出 1。AI 容器背景与已知问题见 `docs/ai-toolchain.md`。

## 设计决策与不变量

- **刻意 `set -uo pipefail` 不带 `-e`**：逐项探测必须全部跑完给完整报告；且 `((PASS++))` 首增量求值为 0 返回 1，`-e` 会误杀首个 pass。
- NPU/设备缺失多数降级为 warn（可选加速），HTTP API 失败为 fail（核心功能）。

## 变更记录

- 2026-09-29：仅补文件头说明；`shfmt -i 4` 统一缩进（行为不变）。
