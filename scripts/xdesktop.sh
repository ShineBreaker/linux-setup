#!/usr/bin/env bash
# xdesktop.sh — 在 Distrobox 容器内运行 Xvnc + XFCE 桌面（noVNC 网页访问 / 原生 VNC / Hermes computer_use 共用）
# 详见 docs/xdesktop.md
set -euo pipefail

CONTAINER="${2:-${XDESKTOP_CONTAINER:-my-distrobox}}"
# 90 起跳：Hermes bot_desktop 自己占用 20-89 的 display 段
DISPLAY_NUM="${XDESKTOP_DISPLAY:-90}"
GEOMETRY="${XDESKTOP_GEOMETRY:-1440x900}"
VNC_PORT="${XDESKTOP_VNC_PORT:-5977}"
WEB_PORT="${XDESKTOP_WEB_PORT:-6080}"
NOVNC_VERSION="${XDESKTOP_NOVNC_VERSION:-v1.6.0}"
NOVNC_DIR="${XDESKTOP_NOVNC_DIR:-/opt/novnc}"
HERMES_DIR="${XDESKTOP_HERMES_DIR:-/home/brokenshine/.hermes/hermes-agent}"

# 宿主与容器共享 /tmp（distrobox 默认挂载），运行态都放这里
RUNTIME_DIR="/tmp/xdesktop"

PACKAGES=(
    tigervnc xfce4-panel xfwm4 xfdesktop xfce4-settings xfce4-terminal
    xorg-xsetroot xorg-xset xorg-xdpyinfo xorg-xprop xorg-xauth xorg-setxkbmap
    dbus ttf-dejavu unzip
)

die() { echo "错误: $*" >&2; exit 1; }

container_running() {
    podman ps --format '{{.Names}}' 2>/dev/null | grep -qx "$CONTAINER"
}

require_container() {
    podman container exists "$CONTAINER" 2>/dev/null || die "容器 '$CONTAINER' 不存在（先用 just create-arch 创建）"
}

ensure_running() {
    if ! container_running; then
        echo "启动容器 $CONTAINER ..."
        podman start "$CONTAINER" >/dev/null
        sleep 2
    fi
}

# 以容器内 uid 1000 执行 login shell
as_user() {
    podman exec -u 1000 -e HOME=/home/brokenshine "$CONTAINER" bash -lc "$1"
}

cmd_setup() {
    require_container
    ensure_running

    echo "==> 同步 Arch 并安装显示栈"
    podman exec "$CONTAINER" bash -lc '
        pacman-key --init >/dev/null 2>&1 || true
        pacman-key --populate archlinux >/dev/null 2>&1 || true
        pacman -Syu --noconfirm --needed
    '
    podman exec "$CONTAINER" pacman -S --noconfirm --needed "${PACKAGES[@]}"

    echo "==> 校验显示栈二进制"
    local missing=0 b
    for b in Xvnc xfwm4 xfce4-panel xfdesktop xfsettingsd dbus-run-session xauth xdpyinfo setxkbmap xprop; do
        if ! podman exec "$CONTAINER" bash -lc "command -v $b >/dev/null 2>&1"; then
            echo "  缺失: $b"; missing=1
        fi
    done
    [ "$missing" -eq 0 ] || die "显示栈不完整"

    cmd_setup_novnc
    echo "完成。下一步: just xdesktop-start $CONTAINER"
}

# noVNC：Arch 没有 novnc/websockify 包，网页端取静态发行包，代理端用 uv 装
cmd_setup_novnc() {
    echo "==> 安装 websockify（uv tool）"
    if as_user 'command -v websockify >/dev/null 2>&1'; then
        echo "  已安装 $(as_user 'websockify --version 2>/dev/null || echo ok')"
    else
        as_user 'uv tool install websockify 2>&1 | tail -3'
    fi

    echo "==> 安装 noVNC $NOVNC_VERSION 到 $NOVNC_DIR"
    if podman exec "$CONTAINER" test -f "$NOVNC_DIR/vnc.html"; then
        echo "  已存在"
    else
        podman exec "$CONTAINER" bash -lc "
            set -e
            tmp=\$(mktemp -d)
            curl -fsSL 'https://github.com/novnc/noVNC/archive/refs/tags/$NOVNC_VERSION.tar.gz' \
                | tar -xz -C \"\$tmp\"
            src=\$(find \"\$tmp\" -maxdepth 1 -mindepth 1 -type d | head -1)
            test -n \"\$src\"
            mv \"\$src\" '$NOVNC_DIR'
            chmod -R a+rX '$NOVNC_DIR'
        "
    fi
    podman exec "$CONTAINER" test -f "$NOVNC_DIR/vnc.html" || die "noVNC 安装失败"
    podman exec "$CONTAINER" test -f "$NOVNC_DIR/vnc_lite.html" 2>/dev/null \
        && echo "  入口: $NOVNC_DIR/vnc.html"
}

cmd_start() {
    require_container
    ensure_running

    local pid_file="$RUNTIME_DIR/launcher.pid"
    if [ -f "$pid_file" ] && podman exec "$CONTAINER" bash -lc "kill -0 $(cat "$pid_file") 2>/dev/null"; then
        echo "桌面已在运行（launcher pid $(cat "$pid_file")）"
        cmd_status
        return 0
    fi

    as_user 'command -v websockify >/dev/null 2>&1' || die "缺少 websockify，先跑 just xdesktop-setup"
    podman exec "$CONTAINER" test -f "$NOVNC_DIR/vnc.html" || die "缺少 noVNC，先跑 just xdesktop-setup"

    # uv tool 的 shim 在 ~/bin 下，/bin/sh 不带那个 PATH，这里固化成真实路径
    local WEBSOCKIFY
    WEBSOCKIFY="$(as_user 'readlink -f "$(command -v websockify)"')"
    podman exec "$CONTAINER" test -x "$WEBSOCKIFY" || die "websockify 路径不可执行: $WEBSOCKIFY"

    mkdir -p "$RUNTIME_DIR"

    # 启动脚本写进共享 /tmp，容器内以 uid 1000 执行
    cat > "$RUNTIME_DIR/launcher.sh" <<LAUNCHER
#!/bin/sh
set -e
export DISPLAY=:$DISPLAY_NUM
export XAUTHORITY=$RUNTIME_DIR/Xauthority
export XDG_SESSION_TYPE=x11 XDG_CURRENT_DESKTOP=XFCE
# 不设 NO_AT_BRIDGE/GTK_A11Y：Hermes 的 get_window_state 走 AT-SPI，
# 关掉 a11y 桥后 cua-driver 只能拿像素，拿不到窗口元素树
export GDK_BACKEND=x11 QT_QPA_PLATFORM=xcb
export GTK_MODULES=gail:atk-bridge
export QT_ACCESSIBILITY=1
mkdir -p "$RUNTIME_DIR"
echo \$\$ > "$RUNTIME_DIR/launcher.pid"
[ -e "\$XAUTHORITY" ] || : > "\$XAUTHORITY"
chmod 600 "\$XAUTHORITY"
xauth -q -f "\$XAUTHORITY" add "\$DISPLAY" . "\$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
# 残留的 X lock 会让 Xvnc 拒绝启动；活着的进程不动，死的挪走（不用 rm，便于审计）
xlock="/tmp/.X${DISPLAY_NUM}-lock"
if [ -e "\$xlock" ] && ! kill -0 "\$(tr -d ' ' < "\$xlock" 2>/dev/null)" 2>/dev/null; then
    mv "\$xlock" "\$xlock.stale.\$\$"
fi
Xvnc :$DISPLAY_NUM -geometry $GEOMETRY -depth 24 \\
     -rfbunixpath "$RUNTIME_DIR/rfb.sock" \\
     -rfbport $VNC_PORT -localhost \\
     -SecurityTypes None -AlwaysShared \\
     > "$RUNTIME_DIR/xvnc.log" 2>&1 &
sleep 2
# 把私有会话总线的地址写出来：外部进程（Hermes / cua-driver）要靠它找到 AT-SPI 总线
dbus-run-session -- sh -c 'echo "\$DBUS_SESSION_BUS_ADDRESS" > "$RUNTIME_DIR/dbus-address"; xfsettingsd & xfwm4 & xfdesktop & xfce4-panel & exec sleep infinity' \\
     > "$RUNTIME_DIR/session.log" 2>&1 &
# noVNC：静态网页 + websocket 到 VNC 的桥，只监听回环
# websockify 由 uv tool 装在 ~/.local/share/uv/tools 下，/bin/sh 的 PATH 里没有，用绝对路径
$WEBSOCKIFY --web=$NOVNC_DIR 127.0.0.1:$WEB_PORT 127.0.0.1:$VNC_PORT \\
     > "$RUNTIME_DIR/novnc.log" 2>&1 &
wait
LAUNCHER
    chmod 755 "$RUNTIME_DIR/launcher.sh"

    echo "==> 启动 Xvnc :$DISPLAY_NUM + XFCE + noVNC :$WEB_PORT"
    podman exec -d -u 1000 "$CONTAINER" setsid -f "$RUNTIME_DIR/launcher.sh"

    local i
    for i in $(seq 1 40); do
        if [ -S "$RUNTIME_DIR/rfb.sock" ]; then break; fi
        sleep 0.25
    done
    [ -S "$RUNTIME_DIR/rfb.sock" ] || { podman exec "$CONTAINER" tail -30 "$RUNTIME_DIR/xvnc.log" 2>/dev/null || true; die "Xvnc 未就绪"; }

    # Xvnc 先于 xfwm4 就绪；只等 WM 会看到黑屏（xfdesktop 还要几秒才画壁纸），
    # 所以等到 Desktop 窗口出现在 _NET_CLIENT_LIST 里再报成功
    for i in $(seq 1 60); do
        if podman exec -u 1000 "$CONTAINER" bash -lc "
            export DISPLAY=:$DISPLAY_NUM XAUTHORITY=$RUNTIME_DIR/Xauthority
            xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q 'window id' || exit 1
            for w in \$(xprop -root _NET_CLIENT_LIST 2>/dev/null | tr ',' ' ' | grep -o '0x[0-9a-f]*'); do
                xprop -id \"\$w\" WM_CLASS 2>/dev/null | grep -qi xfdesktop && exit 0
            done
            exit 1" 2>/dev/null; then
            break
        fi
        sleep 0.25
    done

    # noVNC 网页端口
    for i in $(seq 1 20); do
        if ss -ltn 2>/dev/null | grep -q ":$WEB_PORT "; then break; fi
        sleep 0.25
    done

    # xfdesktop 先映射窗口再画壁纸，中间约 2 秒是全黑帧。
    # X 侧没有可靠的「已绘制」信号（_XROOTPMAP_ID 恒为 0x0），只能等首帧。
    sleep 2

    echo "桌面已启动"
    cmd_status
}

cmd_stop() {
    require_container
    local pid_file="$RUNTIME_DIR/launcher.pid"
    if [ -f "$pid_file" ]; then
        local pid
        pid="$(cat "$pid_file" 2>/dev/null || true)"
        if [ -n "$pid" ]; then
            podman exec "$CONTAINER" kill -TERM -- "-$pid" 2>/dev/null || true
            sleep 1
        fi
        mv "$pid_file" "$pid_file.stopped" 2>/dev/null || true
    fi
    echo "桌面已停止"
}

cmd_status() {
    require_container
    echo "容器: $CONTAINER"
    if [ -S "$RUNTIME_DIR/rfb.sock" ]; then
        echo "  DISPLAY  : :$DISPLAY_NUM"
        echo "  X socket : $RUNTIME_DIR/rfb.sock"
        echo "  VNC      : 127.0.0.1:$VNC_PORT"
        if ss -ltn 2>/dev/null | grep -q ":$WEB_PORT "; then
            echo "  noVNC    : http://127.0.0.1:$WEB_PORT/vnc.html?autoconnect=1&resize=scale"
        else
            echo "  noVNC    : 未监听（看 $RUNTIME_DIR/novnc.log）"
        fi
        podman exec -u 1000 "$CONTAINER" bash -lc \
            "DISPLAY=:$DISPLAY_NUM XAUTHORITY=$RUNTIME_DIR/Xauthority xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | head -1" || true
        echo "  进程:"
        podman exec -u 1000 "$CONTAINER" bash -lc \
            "ps -eo pid,rss,stat,comm --no-headers | grep -E 'Xvnc|xfwm4|xfce4-panel|xfdesktop|xfsettingsd|websockify' | grep -v -e grep -e defunct" || true
    else
        echo "  未运行"
    fi
}

cmd_vnc() {
    require_container
    if [ ! -S "$RUNTIME_DIR/rfb.sock" ]; then die "桌面未运行，先 just xdesktop-start $CONTAINER"; fi
    cat <<EOF
桌面访问方式

1. 浏览器（noVNC，无需装客户端）
   http://127.0.0.1:$WEB_PORT/vnc.html?autoconnect=1&resize=scale

2. 原生 VNC 客户端（需宿主自备 vncviewer / remmina）
   vncviewer 127.0.0.1:$VNC_PORT

3. 从其它机器访问：走 SSH 隧道，不要直接暴露端口
   ssh -L $WEB_PORT:127.0.0.1:$WEB_PORT <本机用户>@<本机地址>
   然后浏览器打开 http://127.0.0.1:$WEB_PORT/vnc.html

两个端口都只绑定 127.0.0.1，无密码。
EOF
}

# 上游 scripts/_activation.sh 的 hermes_bootstrap_python() 按
# .venv/bin/python → venv/bin/python → pm store 的顺序取解释器。
# 仓库里若遗留一个用旧 Python 建的 venv/，它会抢在 pm 锁定的 3.14 之前被选中：
# pm 于是以 3.11 运行，而 pm 自身要求 >=3.14，uv sync 直接报
# "requested interpreter resolved to Python 3.11.x, incompatible ... ==3.14.*"。
# 这里在装之前把版本不符的环境挪走，让引导回退到 pm store 里的正确解释器。
guard_stale_venv() {
    local want got full d
    want="$(podman exec "$CONTAINER" sh -c "cat '$HERMES_DIR/.python-version' 2>/dev/null" | tr -d '[:space:]')"
    [ -n "$want" ] || return 0
    for d in venv .venv; do
        full="$(as_user "cd '$HERMES_DIR' && ./$d/bin/python -V 2>/dev/null" || true)"
        [ -n "$full" ] || continue
        got="${full#Python }"
        got="${got%.*}"
        if [ "$got" != "$want" ]; then
            echo "  ! $d 用的是 Python $got，与 .python-version ($want) 不一致"
            echo "  ! 上游引导会优先选它并让 pm 跑在错误解释器上，已挪到 $RUNTIME_DIR/$d.stale.$got"
            mkdir -p "$RUNTIME_DIR"
            as_user "cd '$HERMES_DIR' && mv '$d' '$RUNTIME_DIR/$d.stale.$got'"
        fi
    done
}

cmd_hermes() {
    require_container
    ensure_running
    if ! podman exec "$CONTAINER" test -d "$HERMES_DIR/.git"; then
        echo "==> 克隆 hermes-agent 到容器 $HERMES_DIR"
        as_user "mkdir -p $(dirname "$HERMES_DIR")"
        as_user "git clone --depth 1 https://github.com/NousResearch/hermes-agent.git '$HERMES_DIR'"
    else
        echo "==> 已有检出：$HERMES_DIR"
    fi
    guard_stale_venv
    echo "==> 安装运行时（pm，hash-verified；耗时数分钟）"
    as_user "cd '$HERMES_DIR' && bash setup-hermes.sh --runtime-only"
    echo "==> 校验"
    as_user "cd '$HERMES_DIR' && ./activate >/dev/null 2>&1; command -v hermes || ls -l .hermes/bin/hermes 2>/dev/null"
    cat <<EOF

Hermes 已装进容器。使用方式：

  distrobox-enter $CONTAINER -- bash -lc 'cd $HERMES_DIR && source ./activate && hermes --help'

让 Hermes 使用本桌面（关键：预置 DISPLAY，Hermes 就不会另起一套 Xvnc；
DBUS_SESSION_BUS_ADDRESS 是 AT-SPI 的入口，缺了 computer_use 只能拿像素、拿不到窗口元素）：

  distrobox-enter $CONTAINER -- bash -lc '
    export DISPLAY=:$DISPLAY_NUM XAUTHORITY=$RUNTIME_DIR/Xauthority
    export DBUS_SESSION_BUS_ADDRESS="\$(cat $RUNTIME_DIR/dbus-address)"
    cd $HERMES_DIR && source ./activate && hermes gateway run'
EOF
}

cmd_help() {
    cat <<EOF
用法: xdesktop.sh <action> [container]

  setup    安装显示栈 + noVNC/websockify（幂等）
  start    启动 Xvnc + XFCE + noVNC
  stop     停止桌面
  status   查看状态、端口与进程内存
  vnc      打印 noVNC / 原生 VNC / 隧道三种访问方式
  hermes   在容器内安装 Hermes agent 运行时（含 pm 管理的 cua-driver）

环境变量:
  XDESKTOP_DISPLAY         默认 90
  XDESKTOP_GEOMETRY        默认 1440x900
  XDESKTOP_VNC_PORT        默认 5977
  XDESKTOP_WEB_PORT        默认 6080
  XDESKTOP_NOVNC_VERSION   默认 v1.6.0
EOF
}

case "${1:-help}" in
    setup)  cmd_setup ;;
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    vnc)    cmd_vnc ;;
    hermes) cmd_hermes ;;
    help|-h|--help) cmd_help ;;
    *) die "未知 action: $1（用 help 查看）" ;;
esac
