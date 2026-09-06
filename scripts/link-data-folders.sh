#!/usr/bin/env bash

# ==============================================================================
# 脚本名称: link-data-folders.sh
# 功能: 扫描 /data 目录下的文件夹并链接到 ~ 目录下
#       特别处理 /data/.local/share 目录，将其子文件夹挂载到 ~/.local/share
#       自动备份 ~ 下同名文件夹到 ~/backup
# ==============================================================================

set -e  # 遇到错误立即退出

SOURCE_DIR="/data"
TARGET_DIR="$HOME"
BACKUP_DIR="$HOME/backup"

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

log_backup() {
    echo -e "${BLUE}[BACKUP]${NC} $1"
}

# 检查源目录是否存在
if [ ! -d "$SOURCE_DIR" ]; then
    log_error "源目录 $SOURCE_DIR 不存在！"
    exit 1
fi

# 创建备份目录
if [ ! -d "$BACKUP_DIR" ]; then
    log_info "创建备份目录: $BACKUP_DIR"
    mkdir -p "$BACKUP_DIR"
fi

log_info "开始扫描 $SOURCE_DIR 目录..."

# 辅助函数：备份目标项
backup_target() {
    local target="$1"
    local backup_target="$2"

    if [ -e "$target" ]; then
        # 检查是否是挂载点
        if mountpoint -q "$target" 2>/dev/null; then
            log_warn "目标 $target 是挂载点，尝试卸载..."
            umount "$target" || {
                log_error "无法卸载 $target，跳过处理"
                return 1
            }
        fi

        # 如果是符号链接，删除
        if [ -L "$target" ]; then
            log_warn "删除现有符号链接: $target"
            rm "$target"
        # 如果是普通目录或文件，移动到备份
        elif [ -f "$target" ] || [ -d "$target" ]; then
            # 确保备份目标目录存在
            local backup_parent=$(dirname "$backup_target")
            if [ ! -d "$backup_parent" ]; then
                mkdir -p "$backup_parent"
            fi

            # 检查备份位置是否已存在
            if [ -e "$backup_target" ]; then
                local timestamp=$(date +%Y%m%d_%H%M%S)
                log_warn "备份位置已存在，添加时间戳: $backup_target.$timestamp"
                backup_target="${backup_target}.${timestamp}"
            fi

            log_backup "移动 $target 到 $backup_target"
            mv "$target" "$backup_target"
        fi
    fi

    return 0
}

# 辅助函数：添加 fstab 条目
add_to_fstab() {
    local source="$1"
    local target="$2"
    local fstab_file="/etc/fstab"

    # 路径含 fstab 元字符（空白/换行/#）即拒绝：换行可注入整行条目，
    # `\ ` 空格转义对 fstab 无效（fstab 需要 \040）。请先重命名目录。
    if printf '%s' "$source$target" | grep -qE '[[:space:]#]'; then
        log_error "路径含空白/#，拒绝写入 fstab: $source -> $target"
        return 1
    fi

    # 检查条目是否已存在（字面匹配，避免路径被当正则解释）
    if grep -qF "$source" "$fstab_file" 2>/dev/null && grep -qF "$target" "$fstab_file" 2>/dev/null; then
        log_info "fstab 条目已存在，跳过添加"
        return 0
    fi

    # 添加 fstab 条目
    log_info "添加 fstab 条目: $source -> $target"
    echo "$source  $target  none  bind  0  0" | sudo tee -a "$fstab_file" > /dev/null
}

# 启用 dotglob 以包含点开头的文件/文件夹
shopt -s dotglob

# 1. 处理 /data 下的普通文件夹（排除 .local）
for item in "$SOURCE_DIR"/*; do
    # 获取文件/文件夹名称
    basename_item=$(basename "$item")

    # 跳过 . 和 .. 目录
    if [ "$basename_item" == "." ] || [ "$basename_item" == ".." ]; then
        continue
    fi

    # 跳过 .local 目录（后面单独处理）
    if [ "$basename_item" == ".local" ]; then
        continue
    fi

    # 只处理目录
    if [ -d "$item" ]; then
        target_link="$TARGET_DIR/$basename_item"
        backup_path="$BACKUP_DIR/$basename_item"

        # 备份现有目标
        if ! backup_target "$target_link" "$backup_path"; then
            log_warn "备份失败，跳过处理 $basename_item"
            continue
        fi

        # 创建目标目录（如果不存在）
        if [ ! -d "$target_link" ]; then
            mkdir -p "$target_link"
        fi

        # 检查是否已经挂载
        if ! mountpoint -q "$target_link" 2>/dev/null; then
            # 使用 --bind 挂载
            log_info "挂载: $item -> $target_link"
            sudo mount --bind "$item" "$target_link"
            # 添加到 fstab 实现持久化
            add_to_fstab "$item" "$target_link"
        else
            log_info "目录已挂载: $target_link"
        fi
    fi
done

# 2. 处理 /data/.local/share 目录
local_share_dir="$SOURCE_DIR/.local/share"
target_local_share="$TARGET_DIR/.local/share"

if [ -d "$local_share_dir" ]; then
    log_info "处理 $local_share_dir 目录..."

    # 确保 ~/.local/share 目录存在
    if [ ! -d "$target_local_share" ]; then
        log_info "创建目录: $target_local_share"
        mkdir -p "$target_local_share"
    fi

    # 遍历 /data/.local/share 下的所有子文件夹
    for item in "$local_share_dir"/*; do
        if [ -d "$item" ]; then
            basename_item=$(basename "$item")
            target_mount="$target_local_share/$basename_item"
            backup_path="$BACKUP_DIR/.local/share/$basename_item"

            # 备份现有目标
            if ! backup_target "$target_mount" "$backup_path"; then
                log_warn "备份失败，跳过处理 $basename_item"
                continue
            fi

            # 创建目标目录（如果不存在）
            if [ ! -d "$target_mount" ]; then
                mkdir -p "$target_mount"
            fi

            # 检查是否已经挂载
            if ! mountpoint -q "$target_mount" 2>/dev/null; then
                # 使用 --bind 挂载
                log_info "挂载: $item -> $target_mount"
                sudo mount --bind "$item" "$target_mount"
                # 添加到 fstab 实现持久化
                add_to_fstab "$item" "$target_mount"
            else
                log_info "目录已挂载: $target_mount"
            fi
        fi
    done
else
    log_warn "$local_share_dir 目录不存在，跳过处理"
fi

log_info "操作完成！"

# 显示当前挂载的目录
log_info "当前挂载的目录:"
mount | grep "$SOURCE_DIR" || echo " (无)"

# 显示备份的目录
if [ -d "$BACKUP_DIR" ] && [ "$(ls -A "$BACKUP_DIR" 2>/dev/null)" ]; then
    log_info "备份的目录:"
    find "$BACKUP_DIR" -maxdepth 3 -type d | head -20 | while read dir; do
        if [ "$dir" != "$BACKUP_DIR" ]; then
            echo "  $dir"
        fi
    done
fi
