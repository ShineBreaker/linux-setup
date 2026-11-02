#!/usr/bin/env bash
# hermes-desktop.sh — 在 Distrobox 容器内运行 Xvnc + XFCE 桌面（Hermes Bot Screen / computer_use / VNC 共用）
# 详见 docs/hermes-desktop.md
set -euo pipefail

CONTAINER="${2:-${HERMES_DESKTOP_CONTAINER:-my-distrobox}}"
# 90 起跳：Hermes bot_desktop 自己占用 20-89 的 display 段
DISPLAY_NUM="${HERMES_DESKTOP_DISPLAY:-90}"
GEOMETRY="${HERMES_DESKTOP_GEOMETRY:-1440x900}"
VNC_PORT="${HERMES_DESKTOP_VNC_PORT:-5977}"
SSH_PORT="${HERMES_DESKTOP_SSH_PORT:-2222}"

# 宿主与容器共享 /tmp（distrobox 默认挂载），运行态都放这里
RUNTIME_DIR="/tmp/hermes-desktop"
RUNTIME_DIR_IN="$RUNTIME_DIR"

PACKAGES=(
    tigervnc xfce4-panel xfwm4 xfdesktop xfce4-settings xfce4-terminal
    xorg-xsetroot xorg-xset xorg-xdpyinfo xorg-xprop xorg-xauth xorg-setxkbmap
    dbus ttf-dejavu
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

cmd_setup() {
    require_container
    ensure_running
    echo "==> 在 $CONTAINER 内同步 Arch 并安装显示栈"
    podman exec "$CONTAINER" bash -lc '
        pacman-key --init >/dev/null 2>&1 || true
        pacman-key --populate archlinux >/dev/null 2>&1 || true
        pacman -Syu --noconfirm --needed
    '
    podman exec "$CONTAINER" pacman -S --noconfirm --needed "${PACKAGES[@]}"
    echo "==> 校验必需二进制"
    local missing=0
    for b in Xvnc xfwm4 xfce4-panel xfdesktop xfsettingsd dbus-run-session xauth xdpyinfo setxkbmap xprop; do
        if ! podman exec "$CONTAINER" bash -lc "command -v $b >/dev/null 2>&1"; then
            echo "  缺失: $b"; missing=1
        fi
    done
    [ "$missing" -eq 0 ] || die "显示栈不完整"
    echo "完成。下一步: just hermes-desktop-start $CONTAINER"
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

    mkdir -p "$RUNTIME_DIR"

    # 启动脚本写进共享 /tmp，容器内以 uid 1000 执行
    cat > "$RUNTIME_DIR/launcher.sh" <<LAUNCHER
#!/bin/sh
set -e
export DISPLAY=:$DISPLAY_NUM
export XAUTHORITY=$RUNTIME_DIR_IN/Xauthority
export XDG_SESSION_TYPE=x11 XDG_CURRENT_DESKTOP=XFCE
export GDK_BACKEND=x11 QT_QPA_PLATFORM=xcb NO_AT_BRIDGE=1 GTK_A11Y=none
mkdir -p "$RUNTIME_DIR_IN"
echo \$\$ > "$RUNTIME_DIR_IN/launcher.pid"
[ -e "\$XAUTHORITY" ] || : > "\$XAUTHORITY"
chmod 600 "\$XAUTHORITY"
xauth -q -f "\$XAUTHORITY" add "\$DISPLAY" . "\$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
# 残留的 X lock 会让 Xvnc 拒绝启动；活着的进程不动，死的挪走（不用 rm，便于审计）
xlock="/tmp/.X${DISPLAY_NUM}-lock"
if [ -e "\$xlock" ] && ! kill -0 "\$(tr -d ' ' < "\$xlock" 2>/dev/null)" 2>/dev/null; then
    mv "\$xlock" "\$xlock.stale.\$\$"
fi
Xvnc :$DISPLAY_NUM -geometry $GEOMETRY -depth 24 \\
     -rfbunixpath "$RUNTIME_DIR_IN/rfb.sock" \\
     -rfbport $VNC_PORT -localhost \\
     -SecurityTypes None -AlwaysShared \\
     > "$RUNTIME_DIR_IN/xvnc.log" 2>&1 &
sleep 2
dbus-run-session -- sh -c 'xfsettingsd & xfwm4 & xfdesktop & xfce4-panel & exec sleep infinity' \\
     > "$RUNTIME_DIR_IN/session.log" 2>&1 &
wait
LAUNCHER
    chmod 755 "$RUNTIME_DIR/launcher.sh"

    echo "==> 启动 Xvnc :$DISPLAY_NUM + XFCE"
    podman exec -d -u 1000 "$CONTAINER" setsid -f "$RUNTIME_DIR_IN/launcher.sh"

    local i
    for i in $(seq 1 40); do
        if [ -S "$RUNTIME_DIR/rfb.sock" ]; then break; fi
        sleep 0.25
    done
    [ -S "$RUNTIME_DIR/rfb.sock" ] || { podman exec "$CONTAINER" tail -30 "$RUNTIME_DIR_IN/xvnc.log" 2>/dev/null || true; die "Xvnc 未就绪"; }

    # Xvnc 先于 xfwm4 就绪，等窗口管理器真正注册再报成功
    for i in $(seq 1 40); do
        if podman exec -u 1000 "$CONTAINER" bash -lc \
            "DISPLAY=:$DISPLAY_NUM XAUTHORITY=$RUNTIME_DIR_IN/Xauthority xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q 'window id'" 2>/dev/null; then
            break
        fi
        sleep 0.25
    done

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
        echo "  X socket : $RUNTIME_DIR/rfb.sock"
        echo "  VNC      : 127.0.0.1:$VNC_PORT"
        echo "  DISPLAY  : :$DISPLAY_NUM"
        podman exec -u 1000 "$CONTAINER" bash -lc \
            "DISPLAY=:$DISPLAY_NUM XAUTHORITY=$RUNTIME_DIR_IN/Xauthority xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | head -1" || true
        echo "  进程:"
        podman exec -u 1000 "$CONTAINER" bash -lc \
            "ps -eo pid,rss,stat,comm --no-headers | grep -E 'Xvnc|xfwm4|xfce4-panel|xfdesktop|xfsettingsd' | grep -v -e grep -e defunct" || true
    else
        echo "  未运行"
    fi
}

cmd_vnc() {
    require_container
    if [ ! -S "$RUNTIME_DIR/rfb.sock" ]; then die "桌面未运行，先 just hermes-desktop-start $CONTAINER"; fi
    cat <<EOF
VNC 连接信息
  地址: 127.0.0.1:$VNC_PORT
  密码: 无（仅绑定 localhost）

客户端任选:
  gvncviewer 127.0.0.1:$VNC_PORT
  remmina -c vnc://127.0.0.1:$VNC_PORT
  vncviewer 127.0.0.1:$VNC_PORT

从其它机器访问请走 SSH 隧道，不要暴露端口:
  ssh -L $VNC_PORT:127.0.0.1:$VNC_PORT <本机用户>@<本机地址>
EOF
}

cmd_ssh() {
    require_container
    ensure_running
    echo "==> 容器内配置 sshd（Hermes terminal.backend=ssh 用）"
    podman exec "$CONTAINER" bash -lc "ssh-keygen -A >/dev/null 2>&1 || true"
    podman exec "$CONTAINER" bash -lc "cat > /etc/ssh/sshd_config.d/hermes-desktop.conf <<'EOF'
Port $SSH_PORT
ListenAddress 127.0.0.1
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
UsePAM no
EOF"
    podman exec "$CONTAINER" bash -lc "sshd -t" && echo "  sshd 配置校验通过"
    # pid namespace 与宿主共享，pgrep -x sshd 会误匹配宿主 sshd；只认自己的监听端口
    if podman exec "$CONTAINER" bash -lc "ss -ltn 2>/dev/null | grep -q ':$SSH_PORT '"; then
        echo "  sshd 已在运行（端口 $SSH_PORT）"
    else
        podman exec "$CONTAINER" bash -lc "mkdir -p /run/sshd"
        podman exec -d "$CONTAINER" /usr/sbin/sshd
        sleep 1
        podman exec "$CONTAINER" bash -lc "ss -ltn 2>/dev/null | grep -q ':$SSH_PORT '" \
            && echo "  sshd 已启动（端口 $SSH_PORT）" \
            || die "sshd 启动失败，检查 /var/log/sshd.log"
    fi
    cat <<EOF

还差最后一步（需你手动执行，SSH 密钥不经过本脚本）:
  ssh-copy-id -p $SSH_PORT -i ~/.ssh/<你的公钥>.pub brokenshine@127.0.0.1

然后 Hermes 侧配置（~/.local/share/hermes/config.yaml）:
  terminal:
    backend: ssh
    cwd: /home/brokenshine
    ssh_host: 127.0.0.1
    ssh_port: $SSH_PORT
    ssh_user: brokenshine
    ssh_key: ~/.ssh/<你的私钥>

验证:
  ssh -p $SSH_PORT brokenshine@127.0.0.1 'echo ok; command -v Xvnc'
EOF
}

cmd_cua() {
    require_container
    ensure_running
    local version="${HERMES_DESKTOP_CUA_VERSION:-0.38.0}"
    echo "==> 在 $CONTAINER 内安装 cua-driver $version（Hermes computer_use 的 MCP driver）"
    podman exec "$CONTAINER" bash -lc "
        set -e
        case \$(uname -m) in x86_64|amd64) arch=x86_64 ;; aarch64|arm64) arch=arm64 ;;
            *) echo \"unsupported arch \$(uname -m)\" >&2; exit 1 ;; esac
        mkdir -p /opt/cua-driver
        if [ -x /opt/cua-driver/cua-driver ]; then
            cur=\$(/opt/cua-driver/cua-driver --version 2>/dev/null | awk '{print \$2}' || true)
            if [ \"\$cur\" = '$version' ]; then echo \"  已安装 \$cur\"; exit 0; fi
        fi
        curl -fsSL \"https://github.com/trycua/cua/releases/download/cua-driver-rs-v$version/cua-driver-rs-$version-linux-\$arch-binary.tar.gz\" \
            | tar -xz -C /opt/cua-driver
        ln -sf /opt/cua-driver/cua-driver /usr/local/bin/cua-driver
        /usr/local/bin/cua-driver --version
    "
    echo "完成"
}

cmd_help() {
    cat <<EOF
用法: hermes-desktop.sh <action> [container]

  setup    在容器内安装 TigerVNC + XFCE 显示栈（幂等）
  start    启动 Xvnc + XFCE 桌面
  stop     停止桌面
  status   查看运行状态与内存
  vnc      打印 VNC 连接方式
  ssh      配置容器 sshd，输出 Hermes ssh backend 接入步骤
  cua      在容器内安装 cua-driver（computer_use 用）

环境变量:
  HERMES_DESKTOP_DISPLAY      默认 77
  HERMES_DESKTOP_GEOMETRY     默认 1440x900
  HERMES_DESKTOP_VNC_PORT     默认 5977
  HERMES_DESKTOP_SSH_PORT     默认 2222
  HERMES_DESKTOP_CUA_VERSION  默认 0.38.0
EOF
}

case "${1:-help}" in
    setup)  cmd_setup ;;
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    vnc)    cmd_vnc ;;
    ssh)    cmd_ssh ;;
    cua)    cmd_cua ;;
    help|-h|--help) cmd_help ;;
    *) die "未知 action: $1（用 help 查看）" ;;
esac
