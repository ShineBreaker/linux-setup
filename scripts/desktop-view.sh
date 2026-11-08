#!/usr/bin/env bash
# desktop-view.sh — 一键打开容器桌面查看：桌面没起先拉起，再选查看器
# （原生 vncviewer 优先，浏览器开 noVNC 兜底）。install 子命令装 .desktop 入口。
# 详见 docs/desktop-view.md
set -euo pipefail

CONTAINER="${DESKTOP_VIEW_CONTAINER:-my-distrobox}"
# 与 xdesktop.sh 的契约：端口与运行目录在那里定义
VNC_PORT="${XDESKTOP_VNC_PORT:-5977}"
WEB_PORT="${XDESKTOP_WEB_PORT:-6080}"
RUNTIME_DIR="/tmp/xdesktop"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { echo "错误: $*" >&2; exit 1; }

# vncviewer 解析：PATH 优先；Guix 宿主上它常常只在 store 里（系统 profile 装了
# tigervnc-client 但没链接到 PATH），这时 glob store 取一个可用的。
# 两个前缀都试：/gnu/store 是宿主视角，/run/host/gnu/store 是容器视角。
resolve_vncviewer() {
    command -v vncviewer 2>/dev/null && return 0
    local p
    for p in /gnu/store/*tigervnc-client*/bin/vncviewer /run/host/gnu/store/*tigervnc-client*/bin/vncviewer; do
        [ -x "$p" ] && { echo "$p"; return 0; }
    done
    return 0
}

cmd_open() {
    # 桌面没起就先拉起来（xdesktop.sh start 自带就绪等待）
    if [ ! -S "$RUNTIME_DIR/rfb.sock" ]; then
        echo "==> 桌面未运行，先启动"
        bash "$HERE/xdesktop.sh" start "$CONTAINER"
    fi
    local viewer; viewer="$(resolve_vncviewer)"
    if [ -n "$viewer" ]; then
        echo "==> vncviewer → 127.0.0.1:$VNC_PORT"
        exec "$viewer" "127.0.0.1:$VNC_PORT"
    fi
    # 兜底：浏览器开 noVNC（静态网页 + websocket 桥，只监听回环）
    local url="http://127.0.0.1:$WEB_PORT/vnc.html?autoconnect=1&resize=scale"
    echo "==> 没有 vncviewer，改用浏览器: $url"
    if command -v xdg-open >/dev/null 2>&1; then
        exec xdg-open "$url"
    fi
    die "既没有 vncviewer 也没有 xdg-open，请手动访问 $url"
}

cmd_install() {
    local bin_dir="$HOME/.local/bin" app_dir="$HOME/.local/share/applications"
    local repo; repo="$(cd "$HERE/.." && pwd)"
    mkdir -p "$bin_dir" "$app_dir"

    # 包装脚本：.desktop 只认绝对路径，包装里再解析仓库位置（仓库搬家不断入口）
    cat > "$bin_dir/container-desktop" <<WRAP
#!/usr/bin/env bash
# 打开容器桌面（由 linux-setup desktop-view-install 生成；仓库: $repo）
exec bash "${repo}/scripts/desktop-view.sh" open "\${DESKTOP_VIEW_CONTAINER:-$CONTAINER}"
WRAP
    chmod 755 "$bin_dir/container-desktop"

    cat > "$app_dir/container-desktop.desktop" <<ENTRY
[Desktop Entry]
Type=Application
Name=容器桌面
GenericName=Container Desktop
Comment=打开 my-distrobox 容器内的 Xvnc 桌面（DS Bot agent 工作区）
Exec=$bin_dir/container-desktop
Icon=computer
Terminal=false
Categories=System;Utility;
StartupNotify=true
ENTRY

    command -v update-desktop-database >/dev/null 2>&1 \
        && update-desktop-database "$app_dir" >/dev/null 2>&1 || true
    echo "已安装:"
    echo "  启动器: $bin_dir/container-desktop"
    echo "  桌面项: $app_dir/container-desktop.desktop"
    echo "在应用菜单里搜「容器桌面」即可打开"
}

case "${1:-}" in
    open)    cmd_open ;;
    install) cmd_install ;;
    *) echo "用法: desktop-view.sh open|install" >&2; exit 1 ;;
esac
