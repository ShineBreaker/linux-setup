#!/usr/bin/env bash
# 修补 distrobox 自动生成的 /usr/local/bin/xdg-open 包装脚本
#
# 背景（已实测钉死的根因）：
#   容器内 App 点链接 → 容器内 xdg-open → 经 host-spawn 转发到宿主 xdg-open。
#   但 distrobox 的 xdg-open 包装只把 XDG_RUNTIME_DIR / DBUS_SESSION_BUS_ADDRESS
#   重映射成宿主路径（/run/host/...），漏了 DISPLAY / WAYLAND_DISPLAY：
#   1) 容器本身无 X/Wayland server，其环境里 DISPLAY 为空；host-spawn 默认只透传
#      TERM（-env 白名单），DISPLAY/WAYLAND_DISPLAY 不过去 → 宿主 xdg-open 收到空
#      DISPLAY → "no DISPLAY / no method available"。
#   2) host-spawn 对 WAYLAND_DISPLAY 有硬编码的 /run/host 路径重写（无论给什么值都
#      拼成 /run/host/<path>），而宿主没有 /run/host 目录 → Wayland socket 连不上。
#   3) 脚本前段把 XDG_RUNTIME_DIR 设成 /run/host/run/user/1000，Gecko 拼 wayland
#      socket 时用它 → 同样失败。
#
# 修复（绕过 host-spawn 的两处限制）：
#   不放 DISPLAY/WAYLAND_DISPLAY 进 host-spawn 的 -env 白名单，而是让转发过去的
#   *命令本身* 在宿主侧硬编码这两个变量：
#       host-spawn ... sh -c 'WAYLAND_DISPLAY=/run/user/1000/wayland-1 DISPLAY=:0 xdg-open "$@"' sh "$@"
#   - 命令字符串内的赋值不被 host-spawn 路径重写，宿主 zen 直接拿宿主真实 wayland-1。
#   - WAYLAND_DISPLAY 用绝对路径，Gecko 不依赖被改坏的 XDG_RUNTIME_DIR 拼接。
#   - DISPLAY=:0 作为 fallback（宿主 XWayland 提供）。
#   -env 白名单只保留 DBUS_SESSION_BUS_ADDRESS / XDG_RUNTIME_DIR（这两条 host-spawn
#    重映射是对的，与脚本前段逻辑一致）。
#
# 幂等：每次先整行重写为标准形态，重复运行安全。
#
# 用法：scripts/patch-xdg-open.sh <container-name>
#   通常由 just patch-xdg-open 调用。容器重建/镜像更新会重写 xdg-open，需重跑本脚本。

set -euo pipefail

NAME="${1:-my-distrobox}"
TARGET="/usr/local/bin/xdg-open"

# 宿主真实 display（如宿主显示配置变更，改这里）
HOST_WAYLAND="/run/user/1000/wayland-1"
HOST_DISPLAY=":0"

# 用 python 做精确、幂等的整行重写（避免 shell sed 对制表符/引号的转义地狱）
distrobox-enter -nw "$NAME" -- sudo python3 - <<PYEOF
import io
p = "$TARGET"
s = open(p, encoding="utf-8").read().split("\n")
new_no_pty = r'\tcd "${HOME}" > /dev/null 2>&1; host-spawn --no-pty -env TERM,DBUS_SESSION_BUS_ADDRESS,XDG_RUNTIME_DIR sh -c \'WAYLAND_DISPLAY=$HOST_WAYLAND DISPLAY=$HOST_DISPLAY xdg-open "\$@"\' sh "\$@"'
new_plain  = r'cd "${HOME}" > /dev/null 2>&1; host-spawn -env TERM,DBUS_SESSION_BUS_ADDRESS,XDG_RUNTIME_DIR sh -c \'WAYLAND_DISPLAY=$HOST_WAYLAND DISPLAY=$HOST_DISPLAY xdg-open "\$@"\' sh "\$@"'
for i, line in enumerate(s):
    if "host-spawn" in line and "\${host_command}" in line:
        if "host-spawn --no-pty" in line:
            s[i] = new_no_pty
        else:
            s[i] = new_plain
open(p, "w", encoding="utf-8").write("\n".join(s))
print("patched xdg-open in $NAME")
PYEOF

echo "Done. Verify from inside the container: xdg-open https://example.com"
