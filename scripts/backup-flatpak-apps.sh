#!/usr/bin/env bash
# backup-flatpak-apps.sh — 备份已安装的 flatpak 应用/运行时清单；见 docs/backup-flatpak-apps.md
set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-./backup}"
BACKUP_FILE="${BACKUP_FILE:-flatpak-apps-backup-$(date +%Y%m%d-%H%M%S).txt}"

mkdir -p "$BACKUP_DIR"
FULL_PATH="$BACKUP_DIR/$BACKUP_FILE"

echo "正在备份 flatpak 应用列表..."
echo "备份文件: $FULL_PATH"
echo

if ! command -v flatpak &>/dev/null; then
    echo "错误: flatpak 未安装"
    exit 1
fi

{
    echo "=== Flatpak 应用备份 ==="
    echo "备份时间: $(date)"
    echo "系统: $(uname -a)"
    echo "Flatpak 版本: $(flatpak --version)"
    echo "================================"
    echo
    echo "已安装的应用:"
    flatpak list --app --columns=app,name,version,branch,origin
    echo
    echo "已安装的运行时:"
    flatpak list --runtime --columns=app,name,version,branch,origin
    echo
    echo "================================"
    echo "恢复命令:"
    flatpak list --app --columns=app,origin | awk '{print "flatpak install " $2 " " $1}'
    echo
} >"$FULL_PATH"

echo "备份完成!"
echo "共备份了 $(flatpak list --app | wc -l) 个应用和 $(flatpak list --runtime | wc -l) 个运行时"
echo "备份文件保存在: $FULL_PATH"
