#!/usr/bin/env bash
# agent-desktop.sh — 容器内 agent 的桌面驱动层：复用 xdesktop 的 :90 桌面，
# 在容器内起一个专用 cua-driver daemon，让 agent 能截图、读窗口树、发真实输入。
# 与 xdesktop.sh 的分工：那个管桌面本身，这个管「谁来驱动」。
# 详见 docs/agent-desktop.md
set -euo pipefail

CONTAINER="${2:-${AGENT_DESKTOP_CONTAINER:-my-distrobox}}"
# 与 xdesktop.sh 的契约：显示号、运行目录、XAUTHORITY、dbus 地址文件都在那里定义
DISPLAY_NUM="${XDESKTOP_DISPLAY:-90}"
RUNTIME_DIR="/tmp/xdesktop"
XAUTH="$RUNTIME_DIR/Xauthority"
DBUS_FILE="$RUNTIME_DIR/dbus-address"
CUA_SOCK="$RUNTIME_DIR/cua-driver.sock"
CUA_PID_FILE="$RUNTIME_DIR/cua-driver.pid"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { echo "错误: $*" >&2; exit 1; }

require_container() {
    podman container exists "$CONTAINER" 2>/dev/null || die "容器 '$CONTAINER' 不存在"
    podman ps --format '{{.Names}}' 2>/dev/null | grep -qx "$CONTAINER" \
        || die "容器未运行（podman start $CONTAINER）"
}

# 桌面不在就跑起来（xdesktop.sh start 自带就绪等待）
ensure_desktop() {
    if [ -S "$RUNTIME_DIR/rfb.sock" ]; then return 0; fi
    echo "==> 桌面未运行，先启动 xdesktop"
    bash "$HERE/xdesktop.sh" start "$CONTAINER"
}

# cua-driver 与桌面会话同 uid（1000）：AT-SPI 的 EXTERNAL 认证按 uid 放行，
# 用 root 起 daemon 会拿到进程列表但拿不到窗口元素树
as_user() { podman exec -u 1000 -e HOME=/home/brokenshine "$CONTAINER" bash -lc "$1"; }

cua_alive() {
    [ -S "$CUA_SOCK" ] || return 1
    as_user "cua-driver call --socket $CUA_SOCK get_screen_size" >/dev/null 2>&1
}

cmd_start() {
    require_container
    ensure_desktop
    [ -f "$DBUS_FILE" ] || die "缺少 $DBUS_FILE（桌面会话总线地址），看 $RUNTIME_DIR/session.log"
    local dbus; dbus="$(cat "$DBUS_FILE")"
    if cua_alive; then
        echo "驱动 daemon 已在运行: $CUA_SOCK"
        cmd_status
        return 0
    fi
    echo "==> 启动 cua-driver daemon（DISPLAY=:$DISPLAY_NUM）"
    # socket 放共享 /tmp：宿主与容器都能 call；daemon 只在容器内跑
    podman exec -d -u 1000 -e HOME=/home/brokenshine \
        -e "DISPLAY=:$DISPLAY_NUM" -e "XAUTHORITY=$XAUTH" -e "DBUS_SESSION_BUS_ADDRESS=$dbus" \
        "$CONTAINER" setsid -f bash -c "
            echo \$\$ > $CUA_PID_FILE
            exec cua-driver serve --socket $CUA_SOCK"
    local i
    for i in $(seq 1 20); do cua_alive && break; sleep 0.5; done
    cua_alive || die "daemon 未就绪，检查容器内 cua-driver 是否安装（pacman -S cua-driver 或 /usr/local/bin）"
    echo "驱动 daemon 就绪"
    cmd_status
}

cmd_stop() {
    if [ -f "$CUA_PID_FILE" ]; then
        local pid; pid="$(cat "$CUA_PID_FILE" 2>/dev/null || true)"
        [ -n "$pid" ] && podman exec "$CONTAINER" kill -TERM "$pid" 2>/dev/null || true
        mv "$CUA_PID_FILE" "$CUA_PID_FILE.stopped" 2>/dev/null || true
        echo "驱动 daemon 已停"
    else
        echo "没有 daemon pid 文件"
    fi
}

cmd_status() {
    echo "容器: $CONTAINER"
    if [ -S "$RUNTIME_DIR/rfb.sock" ]; then
        echo "  桌面  : :$DISPLAY_NUM（$RUNTIME_DIR/rfb.sock）"
    else
        echo "  桌面  : 未运行（just agent-desktop-start 会先拉起）"
    fi
    if cua_alive; then
        echo "  daemon: $CUA_SOCK（容器内 uid 1000）"
        echo "  屏幕  : $(as_user "cua-driver call --socket $CUA_SOCK get_screen_size" 2>/dev/null | tr -d '\n ')"
        echo "  驱动命令（宿主执行）:"
        echo "    podman exec -u 1000 $CONTAINER cua-driver call --socket $CUA_SOCK list_windows '{}'"
        echo "    podman exec -u 1000 $CONTAINER cua-driver call --socket $CUA_SOCK get_desktop_state --screenshot-out-file /tmp/s.png '{}'"
        echo "    podman exec -u 1000 $CONTAINER cua-driver call --socket $CUA_SOCK click '{\"x\":330,\"y\":300,\"scope\":\"desktop\"}'"
    else
        echo "  daemon: 未运行"
    fi
}

# 截图便利命令：输出到宿主路径。参数位：shot <容器名> <输出路径>，
# 输出路径是第 3 个参数（第 2 个是容器名，别取错）
cmd_shot() {
    local out="${3:-/tmp/agent-desktop.png}"
    require_container
    cua_alive || die "daemon 未运行，先 just agent-desktop-start"
    # get_desktop_state 在容器内写文件；/tmp 共享，直接落到宿主同路径
    as_user "cua-driver call --socket $CUA_SOCK get_desktop_state --screenshot-out-file $out '{}'" >/dev/null 2>&1
    [ -s "$out" ] || die "截图失败: $out"
    echo "截图: $out"
}

cmd_windows() {
    require_container
    cua_alive || die "daemon 未运行，先 just agent-desktop-start"
    as_user "cua-driver call --socket $CUA_SOCK list_windows '{}'"
}

case "${1:-}" in
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    shot)   cmd_shot "$@" ;;
    windows) cmd_windows ;;
    *) echo "用法: agent-desktop.sh start|stop|status|shot [输出路径]|windows" >&2; exit 1 ;;
esac
