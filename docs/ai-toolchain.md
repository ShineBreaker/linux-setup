# AI 推理容器工具链 (ai-fedora)

## 完成状态

| 功能                      | 状态        | 说明                                          |
|---------------------------|-------------|-----------------------------------------------|
| CPU 推理 (llama.cpp GGML) | ✅ 可用     | 39.9 tok/s (Qwen2.5-Coder-1.5B Q4_0)          |
| OpenAI 兼容 HTTP API      | ✅ 可用     | :8099, /v1/completions + /v1/chat/completions |
| uv (Python 包管理)        | ✅ 可用     | 交互/非交互模式均正常                         |
| bun (npm 包管理)          | ✅ 可用     | 符号链接到 \~/.local/bin                      |
| NPU 加速                  | ⛔ Blocked  | 需宿主 udev 规则 + OpenVINO 上游修复          |
| OpenVINO 后端             | ⛔ Blocked  | llama.cpp PR \#15307 + OV 2026.1.0 兼容性问题 |
| Tabby                     | ⚠️ 独立服务 | 自带模型，不连接 llama.cpp                    |

## 架构

    IDE Extension (Continue/Cline/etc.)
        │ OpenAI-compatible HTTP
    llama-server (llama.cpp, CPU GGML) :8099
        │
    ~/models/*.gguf

## 快速开始

``` bash
# 初始化容器
just init-ai

# 验证工具链
just verify-ai

# 启动 LLM 服务
distrobox-enter ai-fedora -- bash -lc '~/bin/start-llm'
```

> **注意**：`verify-ai` 正常情况下会显示 1–2 个 warning（NPU 相关）， 这是预期行为。仅宿主不可访问时通常 1 个；宿主+容器都不可访问时 2 个。 NPU 需要宿主机 udev 规则才能解锁。

## 已安装工具

| 工具      | 版本     | 路径                       | 安装方式     |
|-----------|----------|----------------------------|--------------|
| uv        | 0.11.7   | \~/.local/bin/uv           | standalone   |
| bun       | 1.3.13   | \~/.local/bin/bun          | standalone   |
| OpenVINO  | 2026.1.0 | \~/.venv/ai/ (Python venv) | uv pip       |
| llama.cpp | 98dc141  | \~/llama.cpp/build/bin/    | source build |
| Tabby     | 0.32.0   | \~/.local/bin/tabby        | standalone   |
| GCC       | 15.2.1   | /usr/bin/g++               | dnf          |
| Clang     | 21.1.8   | /usr/bin/clang++           | dnf          |
| CMake     | 3.31.11  | /usr/bin/cmake             | dnf          |

## Python 环境

``` bash
source ~/.venv/ai/bin/activate
uv pip install <package>
```

## 构建 llama.cpp

Fedora 43 GCC 15 有 `#include_next <stdlib.h>` bug，需 `-isystem` workaround：

``` bash
cd ~/llama.cpp
cmake -B build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_CXX_FLAGS="-isystem /usr/include/c++/15 -isystem /usr/include"
cmake --build build --config Release -j$(nproc)
```

## NPU 解锁步骤（需宿主操作）

### 1. 添加 udev 规则

在 Guix `configuration.scm` 的 udev-services 列表中添加：

``` scheme
(udev-rules-service 'intel-vpu
    (udev-rule "60-intel-vpu.rules"
               "SUBSYSTEM==\"accel\", MODE=\"0660\", GROUP=\"video\""))
```

执行 `sudo guix system reconfigure configuration.scm`

### 2. 验证 NPU 可见

``` bash
distrobox-enter ai-fedora -- bash -lc 'source ~/.venv/ai/bin/activate
python3 -c "from openvino import Core; print(Core().available_devices)"'
# 期望输出: ['CPU', 'NPU']
```

### 3. 重建 llama.cpp（OpenVINO 后端）

当前 Blocked：llama.cpp + OpenVINO 2026.1.0 存在兼容性问题。 追踪：<https://github.com/ggerganov/llama.cpp/pull/15307>

修复后构建命令：

``` bash
source ~/.venv/ai/bin/activate
OV_CMAKE_DIR=$(python3 -c "import openvino, os; print(os.path.dirname(openvino.__file__))")/cmake
cmake -B build \
  -DGGML_OPENVINO=ON \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PREFIX_PATH="$OV_CMAKE_DIR" \
  -DCMAKE_CXX_FLAGS="-isystem /usr/include/c++/15 -isystem /usr/include"
```

启动时设置 `GGML_OPENVINO_DEVICE=NPU`

## Tabby（独立服务）

Tabby 是独立的代码补全服务器，不连接 llama.cpp，不在主架构链路中。

``` bash
tabby download --model Qwen/Qwen2.5-Coder-1.5B
tabby serve --model Qwen/Qwen2.5-Coder-1.5B --device cpu
```

IDE 如需连接 llama.cpp，应使用支持 OpenAI 兼容接口的扩展（Continue、Cline 等）。

## 性能（CPU）

| 模型                    | 提示处理 | 生成       |
|-------------------------|----------|------------|
| Qwen2.5-Coder-1.5B Q4_0 | 59 tok/s | 39.9 tok/s |

## 已知问题

1.  OpenVINO 2026.1.0 + llama.cpp: node index out of range
2.  NPU 需宿主 udev 规则
3.  GCC 15 需 `-isystem` workaround
