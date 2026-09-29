#!/usr/bin/env bash
# verify-ai-toolchain.sh — AI 容器工具链逐项验证（pass/fail/warn）；见 docs/verify-ai-toolchain.md
# 刻意不带 -e：逐项探测必须全部跑完，((PASS++)) 首增量返回 1 会误杀
set -uo pipefail

CONTAINER="${1:-ai-fedora}"
PASS=0
FAIL=0
WARN=0

if ! distrobox-enter -nw "$CONTAINER" -- true 2>/dev/null; then
    echo "✗ Container '$CONTAINER' not running or does not exist."
    echo "  Create with: just init-ai"
    exit 1
fi

pass() {
    echo "  ✓ $1"
    ((PASS++))
}
fail() {
    echo "  ✗ $1"
    ((FAIL++))
}
warn() {
    echo "  ⚠ $1"
    ((WARN++))
}

echo "=== AI Toolchain Verification: $CONTAINER ==="

echo "[Package Managers]"
if distrobox-enter -nw "$CONTAINER" -- bash -lc 'which uv >/dev/null 2>&1 && uv --version >/dev/null 2>&1'; then
    pass "uv ($(distrobox-enter -nw "$CONTAINER" -- bash -lc 'uv --version 2>&1'))"
else
    fail "uv not found or broken"
fi

if distrobox-enter -nw "$CONTAINER" -- bash -lc 'which bun >/dev/null 2>&1 && bun --version >/dev/null 2>&1'; then
    pass "bun ($(distrobox-enter -nw "$CONTAINER" -- bash -lc 'bun --version 2>&1'))"
else
    fail "bun not found or broken"
fi

echo ""
echo "[Python]"
if distrobox-enter -nw "$CONTAINER" -- bash -lc 'python3 --version >/dev/null 2>&1'; then
    pass "python3 ($(distrobox-enter -nw "$CONTAINER" -- bash -lc 'python3 --version 2>&1'))"
else
    fail "python3 not found"
fi

if distrobox-enter -nw "$CONTAINER" -- bash -lc '[ -d ~/.venv/ai ]' 2>/dev/null; then
    pass "venv (~/.venv/ai)"
else
    fail "venv (~/.venv/ai) not found"
fi

if distrobox-enter -nw "$CONTAINER" -- bash -lc 'source ~/.venv/ai/bin/activate && python3 -c "import openvino" 2>/dev/null'; then
    pass "OpenVINO in venv"
else
    fail "OpenVINO not importable in venv"
fi

echo ""
echo "[llama.cpp]"
if distrobox-enter -nw "$CONTAINER" -- bash -lc '[ -x ~/llama.cpp/build/bin/llama-server ]' 2>/dev/null; then
    pass "llama-server binary"
else
    fail "llama-server binary not found"
fi

if distrobox-enter -nw "$CONTAINER" -- bash -lc 'ls ~/models/*.gguf >/dev/null 2>&1' 2>/dev/null; then
    pass "GGUF model ($(distrobox-enter -nw "$CONTAINER" -- bash -lc 'ls ~/models/*.gguf 2>/dev/null | wc -l') file(s))"
else
    fail "No GGUF models in ~/models/"
fi

if distrobox-enter -nw "$CONTAINER" -- bash -lc '[ -x ~/bin/start-llm ]' 2>/dev/null; then
    pass "start-llm script"
else
    fail "start-llm script not found"
fi

echo ""
echo "[Tabby]"
if distrobox-enter -nw "$CONTAINER" -- bash -lc 'which tabby >/dev/null 2>&1 && tabby --version >/dev/null 2>&1'; then
    pass "tabby ($(distrobox-enter -nw "$CONTAINER" -- bash -lc 'tabby --version 2>&1'))"
else
    warn "tabby not found (optional, independent service)"
fi

echo ""
echo "[Devices — Host]"
if [ -e /dev/accel/accel0 ]; then
    if [ -r /dev/accel/accel0 ] 2>/dev/null; then
        pass "/dev/accel/accel0 (NPU) accessible on host"
    else
        warn "/dev/accel/accel0 (NPU) not accessible — needs udev rule (see docs/ai-toolchain.md)"
    fi
else
    warn "/dev/accel/accel0 not found on host"
fi

if [ -d /dev/dri ]; then
    pass "/dev/dri (iGPU) on host"
else
    warn "/dev/dri not found on host"
fi

echo ""
echo "[Devices — Container Passthrough]"
if distrobox-enter -nw "$CONTAINER" -- bash -c 'test -e /dev/dri' 2>/dev/null; then
    pass "/dev/dri visible inside container"
else
    fail "/dev/dri NOT visible inside container — device passthrough missing"
fi

if distrobox-enter -nw "$CONTAINER" -- bash -c 'test -e /dev/accel/accel0' 2>/dev/null; then
    if distrobox-enter -nw "$CONTAINER" -- bash -c 'test -r /dev/accel/accel0' 2>/dev/null; then
        pass "/dev/accel/accel0 (NPU) accessible inside container"
    else
        warn "/dev/accel/accel0 visible but not readable inside container — needs udev rule on host"
    fi
else
    warn "/dev/accel/accel0 not visible inside container (NPU passthrough not configured)"
fi

echo ""
echo "[HTTP API]"
if curl -sf --max-time 2 http://localhost:8099/v1/models >/dev/null 2>&1; then
    pass "GET /v1/models"
else
    fail "GET /v1/models — is llama-server running? (~/bin/start-llm)"
fi

FIM_RESP=$(curl -sf --max-time 10 http://localhost:8099/v1/completions \
    -H "Content-Type: application/json" \
    -d '{"prompt":"def hello_world():","max_tokens":5,"temperature":0}' 2>/dev/null || true)
if echo "$FIM_RESP" | grep -q '"choices"' 2>/dev/null && echo "$FIM_RESP" | grep -q '"text"' 2>/dev/null; then
    pass "POST /v1/completions (FIM) — OpenAI-compatible response with choices"
else
    fail "POST /v1/completions (FIM) — missing choices/text in response"
fi

CHAT_RESP=$(curl -sf --max-time 10 http://localhost:8099/v1/chat/completions \
    -H "Content-Type: application/json" \
    -d '{"messages":[{"role":"user","content":"say hi"}],"max_tokens":5}' 2>/dev/null || true)
if echo "$CHAT_RESP" | grep -q '"choices"' 2>/dev/null && echo "$CHAT_RESP" | grep -q '"content"' 2>/dev/null; then
    pass "POST /v1/chat/completions — OpenAI-compatible response with choices"
else
    fail "POST /v1/chat/completions — missing choices/content in response"
fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed, $WARN warnings ==="

if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
