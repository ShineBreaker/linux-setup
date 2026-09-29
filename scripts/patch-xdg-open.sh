#!/usr/bin/env bash
# patch-xdg-open.sh — 修补 distrobox 生成的容器内 /usr/local/bin/xdg-open 包装
# host-spawn 透传/路径重写的根因与修复原理见 docs/patch-xdg-open.md（幂等，可重跑）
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
