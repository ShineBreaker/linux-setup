#!/usr/bin/env bash
#
# backup-flatpak-apps.sh
# 备份所有已安装的 flatpak 应用列表
#

# 设置输出文件路径
BACKUP_DIR="${BACKUP_DIR:-./backup}"
BACKUP_FILE="${BACKUP_FILE:-flatpak-apps-backup-$(date +%Y%m%d-%H%M%S).txt}"

# 创建备份目录
mkdir -p "$BACKUP_DIR"

# 完整的备份文件路径
FULL_PATH="$BACKUP_DIR/$BACKUP_FILE"

echo "正在备份 flatpak 应用列表..."
echo "备份文件: $FULL_PATH"
echo

# 检查 flatpak 是否安装
if ! command -v flatpak &> /dev/null; then
    echo "错误: flatpak 未安装"
    exit 1
fi

# 获取所有已安装的应用
echo "=== Flatpak 应用备份 ===" > "$FULL_PATH"
echo "备份时间: $(date)" >> "$FULL_PATH"
echo "系统: $(uname -a)" >> "$FULL_PATH"
echo "Flatpak 版本: $(flatpak --version)" >> "$FULL_PATH"
echo "================================" >> "$FULL_PATH"
echo >> "$FULL_PATH"

# 列出所有已安装的应用
echo "已安装的应用:" >> "$FULL_PATH"
flatpak list --app --columns=app,name,version,branch,origin >> "$FULL_PATH"
echo >> "$FULL_PATH"

# 列出所有已安装的运行时
echo "已安装的运行时:" >> "$FULL_PATH"
flatpak list --runtime --columns=app,name,version,branch,origin >> "$FULL_PATH"
echo >> "$FULL_PATH"

# 生成用于恢复的命令
echo "================================" >> "$FULL_PATH"
echo "恢复命令:" >> "$FULL_PATH"
flatpak list --app --columns=app,origin | awk '{print "flatpak install " $2 " " $1}' >> "$FULL_PATH"
echo >> "$FULL_PATH"

echo "备份完成!"
echo "共备份了 $(flatpak list --app | wc -l) 个应用和 $(flatpak list --runtime | wc -l) 个运行时"
echo "备份文件保存在: $FULL_PATH"
