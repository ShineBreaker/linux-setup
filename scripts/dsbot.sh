#!/usr/bin/env bash
# dsbot.sh — 管理 DS Bot 应用（AppImage 解包 / 启动 / 停止 / 状态 / 日志）
# 详见 docs/dsbot.md
set -euo pipefail

APPDIR="${DSBOT_APPDIR:-/data/Programs/ds-bot}"
DATA_HOME="${DSBOT_HOME:-/data/ds-bot/data}"
PORT="${DSBOT_PORT:-3081}"
RUNDIR="${DSBOT_RUNDIR:-/data/ds-bot/run}"
LOGDIR="${DSBOT_LOGDIR:-/data/ds-bot/logs}"
APP_RES="$APPDIR/squashfs-root/resources/app"
NODE_BIN="$APPDIR/squashfs-root/resources/primary-runtime/dependencies/node/bin/node"
PID_FILE="$RUNDIR/dsbot.pid"
LOG_FILE="$LOGDIR/dsbot.log"

die() { echo "错误: $*" >&2; exit 1; }

# AppImage 主文件名（不含路径）；解包目标目录名固定 squashfs-root。
# || true：无匹配时 ls 非零，配 pipefail 会把调用方（set -e）直接带走，
# 那样就轮不到下面那句友好的 die 了
appimage() { ls "$APPDIR"/DS-Bot-*.AppImage 2>/dev/null | head -1 || true; }

# 端口探测：连上就算通（401 是要登录，不是没起）；不用 -f，它会把 4xx 判成失败
port_up() { curl -s -o /dev/null -m 2 "http://127.0.0.1:$PORT/" 2>/dev/null; }

running_pid() {
    [ -f "$PID_FILE" ] || return 1
    local pid; pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
    echo "$pid"
}

cmd_setup() {
    mkdir -p "$DATA_HOME" "$RUNDIR" "$LOGDIR"
    local img; img="$(appimage)"
    if [ -d "$APPDIR/squashfs-root" ]; then
        echo "已解包: $APPDIR/squashfs-root"
    else
        [ -n "$img" ] || die "未找到 AppImage（$APPDIR/DS-Bot-*.AppImage）"
        echo "==> 解包 $(basename "$img")"
        (cd "$APPDIR" && "./$(basename "$img")" --appimage-extract >/dev/null 2>&1)
        [ -x "$APP_RES" ] || die "解包后未见 $APP_RES"
    fi
    [ -x "$NODE_BIN" ] || die "缺少内置 node: $NODE_BIN"
    [ -f "$APP_RES/src/host.mjs" ] || die "缺少入口: $APP_RES/src/host.mjs"
    echo "完成。数据目录: $DATA_HOME  端口: $PORT"
    echo "下一步: just dsbot-start"
}

cmd_start() {
    if port_up; then
        echo "DS Bot 已在运行: http://127.0.0.1:$PORT/"
        return 0
    fi
    [ -x "$NODE_BIN" ] || die "未解包，先跑 just dsbot-setup"
    [ -f "$APP_RES/src/host.mjs" ] || die "缺少入口，先跑 just dsbot-setup"
    mkdir -p "$RUNDIR" "$LOGDIR"
    echo "==> 启动 DS Bot（端口 $PORT，数据 $DATA_HOME）"
    # profile 名由应用硬编码为 ds-bot；数据目录与端口经环境变量注入。
    # nohup 而非 setsid：setsid 会 fork，$! 记到的是它的瞬时 pid，stop 就失效了；
    # nohup exec 目标进程，$! 即真实 pid，且脱离终端 SIGHUP
    (cd "$APP_RES" && DS_BOT_HOME="$DATA_HOME" DS_BOT_PORT="$PORT" \
        nohup "$NODE_BIN" src/host.mjs >>"$LOG_FILE" 2>&1 & echo $! >"$PID_FILE")
    local i
    for i in $(seq 1 60); do
        port_up && break
        sleep 1
    done
    port_up || { tail -20 "$LOG_FILE" 2>/dev/null || true; die "启动失败，看 $LOG_FILE"; }
    echo "已启动: http://127.0.0.1:$PORT/  (pid $(cat "$PID_FILE"), 日志 $LOG_FILE)"
}

cmd_stop() {
    local pid
    if pid="$(running_pid)"; then
        kill -TERM "$pid" 2>/dev/null || true
        local i
        for i in $(seq 1 10); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
        kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
        mv "$PID_FILE" "$PID_FILE.stopped" 2>/dev/null || true
        echo "已停止 (pid $pid)"
    else
        echo "没有在跑的实例（pid 文件失效或不存在）"
    fi
    port_up && echo "注意: 端口 $PORT 仍有服务，可能是外部（非本脚本）启动的实例" || true
}

cmd_status() {
    echo "DS Bot 端口: $PORT"
    if port_up; then
        echo "  状态: 运行中 → http://127.0.0.1:$PORT/"
        curl -s -o /dev/null -w "  HTTP %{http_code}\n" -m 2 "http://127.0.0.1:$PORT/" 2>/dev/null || true
    else
        echo "  状态: 未运行"
    fi
    local pid
    if pid="$(running_pid)"; then echo "  pid: $pid"; else echo "  pid: 无（或外部启动）"; fi
    echo "  数据: $DATA_HOME"
    echo "  日志: $LOG_FILE"
}

cmd_logs() {
    [ -f "$LOG_FILE" ] || die "还没有日志: $LOG_FILE"
    tail -n "${1:-50}" "$LOG_FILE"
}

case "${1:-}" in
    setup)  cmd_setup ;;
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    logs)   shift; cmd_logs "$@" ;;
    *) echo "用法: dsbot.sh setup|start|stop|status|logs [行数]" >&2; exit 1 ;;
esac
