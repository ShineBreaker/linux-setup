#!/usr/bin/env bash
# link-data-folders.sh — 扫描 /data 并 bind mount 到 $HOME（含 fstab 持久化与 ~/backup 备份）；见 docs/link-data-folders.md
set -euo pipefail

SOURCE_DIR="/data"
TARGET_DIR="$HOME"
BACKUP_DIR="$HOME/backup"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_backup() { echo -e "${BLUE}[BACKUP]${NC} $1"; }

if [ ! -d "$SOURCE_DIR" ]; then
    log_error "源目录 $SOURCE_DIR 不存在！"
    exit 1
fi

if [ ! -d "$BACKUP_DIR" ]; then
    log_info "创建备份目录: $BACKUP_DIR"
    mkdir -p "$BACKUP_DIR"
fi

log_info "开始扫描 $SOURCE_DIR 目录..."

backup_target() {
    local target="$1"
    local backup_target="$2"

    if [ -e "$target" ]; then
        if mountpoint -q "$target" 2>/dev/null; then
            log_warn "目标 $target 是挂载点，尝试卸载..."
            umount "$target" || {
                log_error "无法卸载 $target，跳过处理"
                return 1
            }
        fi

        if [ -L "$target" ]; then
            log_warn "删除现有符号链接: $target"
            rm "$target"
        elif [ -f "$target" ] || [ -d "$target" ]; then
            local backup_parent
            backup_parent=$(dirname "$backup_target")
            if [ ! -d "$backup_parent" ]; then
                mkdir -p "$backup_parent"
            fi

            if [ -e "$backup_target" ]; then
                local timestamp
                timestamp=$(date +%Y%m%d_%H%M%S)
                log_warn "备份位置已存在，添加时间戳: $backup_target.$timestamp"
                backup_target="${backup_target}.${timestamp}"
            fi

            log_backup "移动 $target 到 $backup_target"
            mv "$target" "$backup_target"
        fi
    fi

    return 0
}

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

    # 字面匹配，避免路径被当正则解释
    if grep -qF "$source" "$fstab_file" 2>/dev/null && grep -qF "$target" "$fstab_file" 2>/dev/null; then
        log_info "fstab 条目已存在，跳过添加"
        return 0
    fi

    log_info "添加 fstab 条目: $source -> $target"
    echo "$source  $target  none  bind  0  0" | sudo tee -a "$fstab_file" >/dev/null
}

# dotglob：包含点开头的文件/文件夹
shopt -s dotglob

# /data 下的普通目录（.local 单独处理）
for item in "$SOURCE_DIR"/*; do
    basename_item=$(basename "$item")

    if [ "$basename_item" == ".local" ]; then
        continue
    fi

    if [ -d "$item" ]; then
        target_link="$TARGET_DIR/$basename_item"
        backup_path="$BACKUP_DIR/$basename_item"

        if ! backup_target "$target_link" "$backup_path"; then
            log_warn "备份失败，跳过处理 $basename_item"
            continue
        fi

        if [ ! -d "$target_link" ]; then
            mkdir -p "$target_link"
        fi

        if ! mountpoint -q "$target_link" 2>/dev/null; then
            log_info "挂载: $item -> $target_link"
            sudo mount --bind "$item" "$target_link"
            add_to_fstab "$item" "$target_link"
        else
            log_info "目录已挂载: $target_link"
        fi
    fi
done

# /data/.local/share 的子目录逐个 bind 到 ~/.local/share
local_share_dir="$SOURCE_DIR/.local/share"
target_local_share="$TARGET_DIR/.local/share"

if [ -d "$local_share_dir" ]; then
    log_info "处理 $local_share_dir 目录..."

    if [ ! -d "$target_local_share" ]; then
        log_info "创建目录: $target_local_share"
        mkdir -p "$target_local_share"
    fi

    for item in "$local_share_dir"/*; do
        if [ -d "$item" ]; then
            basename_item=$(basename "$item")
            target_mount="$target_local_share/$basename_item"
            backup_path="$BACKUP_DIR/.local/share/$basename_item"

            if ! backup_target "$target_mount" "$backup_path"; then
                log_warn "备份失败，跳过处理 $basename_item"
                continue
            fi

            if [ ! -d "$target_mount" ]; then
                mkdir -p "$target_mount"
            fi

            if ! mountpoint -q "$target_mount" 2>/dev/null; then
                log_info "挂载: $item -> $target_mount"
                sudo mount --bind "$item" "$target_mount"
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

log_info "当前挂载的目录:"
mount | grep "$SOURCE_DIR" || echo " (无)"

if [ -d "$BACKUP_DIR" ] && [ "$(ls -A "$BACKUP_DIR" 2>/dev/null)" ]; then
    log_info "备份的目录:"
    # 进程替换：head 提前关管道时 find 的 SIGPIPE 不触发 pipefail/set -e
    while read -r dir; do
        if [ "$dir" != "$BACKUP_DIR" ]; then
            echo "  $dir"
        fi
    done < <(find "$BACKUP_DIR" -maxdepth 3 -type d | head -20)
fi
