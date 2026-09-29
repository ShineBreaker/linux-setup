#!/usr/bin/env bash
# restore-flatpak-apps.sh — 从备份清单恢复 flatpak 应用（交互式确认）；见 docs/restore-flatpak-apps.md
set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-./backup}"
BACKUP_FILE="${1:-}"

if ! command -v flatpak &>/dev/null; then
    echo "错误: flatpak 未安装"
    exit 1
fi

if [ -z "$BACKUP_FILE" ]; then
    if [ ! -d "$BACKUP_DIR" ]; then
        echo "错误: 备份目录不存在: $BACKUP_DIR"
        exit 1
    fi
    # || true：无匹配时 ls 失败，set -e + pipefail 会跳过下面的友好报错
    # shellcheck disable=SC2012  # 需要 -t 按时间排序取最新备份，find 无等价
    BACKUP_FILE=$(ls -t "$BACKUP_DIR"/flatpak-apps-backup-*.txt 2>/dev/null | head -n1 || true)

    if [ -z "$BACKUP_FILE" ]; then
        echo "错误: 在 $BACKUP_DIR 中找不到备份文件"
        exit 1
    fi
fi

if [ ! -f "$BACKUP_FILE" ]; then
    echo "错误: 备份文件不存在: $BACKUP_FILE"
    exit 1
fi

echo "正在从备份文件恢复 flatpak 应用..."
echo "备份文件: $BACKUP_FILE"
echo

echo "=== 备份信息 ==="
grep -E "备份时间|系统|Flatpak 版本" "$BACKUP_FILE" || true
echo "================"
echo

echo "开始恢复应用..."
echo

RESTORE_COMMANDS=$(sed -n '/^恢复命令:/,$p' "$BACKUP_FILE" | tail -n +2)

if [ -z "$RESTORE_COMMANDS" ]; then
    echo "警告: 备份文件中没有找到恢复命令"
    exit 1
fi

echo "即将执行以下恢复命令:"
echo "$RESTORE_COMMANDS"
echo
read -p "是否继续? (y/N): " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "取消恢复"
    exit 0
fi

echo
echo "正在安装应用..."

SUCCESS_COUNT=0
FAILED_COUNT=0

while IFS= read -r cmd; do
    if [ -n "$cmd" ] && [[ $cmd == flatpak* ]]; then
        echo "执行: $cmd"
        # shellcheck disable=SC2086  # 备份文件里存的是整行命令，需按词拆分执行
        if $cmd --noninteractive 2>&1; then
            SUCCESS_COUNT=$((SUCCESS_COUNT + 1))
        else
            FAILED_COUNT=$((FAILED_COUNT + 1))
            echo "  警告: 安装失败，请手动尝试: $cmd"
        fi
    fi
done <<<"$RESTORE_COMMANDS"

echo
echo "=== 恢复完成 ==="
echo "成功安装: $SUCCESS_COUNT 个应用"
echo "失败: $FAILED_COUNT 个应用"
echo
echo "注意: 部分应用可能需要重启后才能正常使用"
