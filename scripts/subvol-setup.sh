#!/usr/bin/env bash

# ==============================================================================
# 脚本名称: subvol-setup (支持 Guix Root-on-tmpfs)
# 功能: 初始化 Btrfs 子卷并生成挂载脚本
# 用法: ./subvol-setup [distro] [路径，默认为/mnt]
# ==============================================================================

# 1. 参数处理
DISTRO="${1:?错误: 请指定发行版名称 (例如: Guix, Arch, Debian)}"
TARGET_MNT="${2:-/mnt}"
CONFIG_FILE="../../../source/information.scm"
MOUNT_SCRIPT="../mount-all.sh"

# 确保目标挂载点存在 (这里的 TARGET_MNT 是当前 Btrfs 分区挂载的位置，用于创建子卷)
if [ ! -d "$TARGET_MNT" ]; then
    echo "错误: 目录 $TARGET_MNT 不存在，请先将 Btrfs 分区挂载至此。"
    exit 1
fi

echo "正在为 [ $DISTRO ] 初始化子卷..."
echo "操作路径: $TARGET_MNT"

# ==============================================================================
# 2. 初始化 mount-all.sh 头部
# ==============================================================================
cat > "$MOUNT_SCRIPT" <<EOF
#!/usr/bin/env bash
# 自动生成的挂载脚本
# 生成时间: $(date)
# 对应发行版: $DISTRO

DEVICE="\$1"

if [ -z "\$DEVICE" ]; then
    echo "用法: ./mount-all.sh [device]"
    echo "示例: ./mount-all.sh /dev/sda2"
    exit 1
fi

# 清理环境
echo "正在卸载 $TARGET_MNT 下的旧挂载 (如果存在)..."
umount -R "$TARGET_MNT" 2>/dev/null || true

# 确保挂载根目录存在
if [ ! -d "$TARGET_MNT" ]; then
    mkdir -p "$TARGET_MNT"
fi

EOF

# 辅助函数：创建子卷并写入挂载命令
# 参数: $1=Subvol路径, $2=挂载点(系统内路径)
process_subvol() {
    local sv_path="$1"
    local mount_point="$2"

    # --- 1. 创建子卷 (在当前挂载的 Btrfs 上操作) ---
    local full_sv_path="$TARGET_MNT/$sv_path"
    local sv_dir=$(dirname "$full_sv_path")

    # 递归创建父目录
    if [ ! -d "$sv_dir" ]; then
        echo "  -> 创建父目录: $sv_dir"
        mkdir -p "$sv_dir"
    fi

    if [ ! -d "$full_sv_path" ]; then
        echo "  -> 创建子卷: $sv_path"
        btrfs subvol create "$full_sv_path"
    else
        echo "  -> 子卷已存在: $sv_path (跳过创建)"
    fi

    # --- 2. 写入挂载脚本 ---
    # 根据是否为根目录写入不同的挂载逻辑
    if [ "$mount_point" == "/" ]; then
        cat >> "$MOUNT_SCRIPT" <<EOF
# --- 挂载 Root (Btrfs) ---
echo "挂载 Root 子卷 -> $TARGET_MNT"
mount -o subvol=$sv_path "\$DEVICE" "$TARGET_MNT"
EOF
    else
        cat >> "$MOUNT_SCRIPT" <<EOF
# --- 挂载 $mount_point ---
echo "挂载 $mount_point"
mkdir -p "${TARGET_MNT}${mount_point}"
mount -o subvol=$sv_path,compress=zstd,noatime "\$DEVICE" "${TARGET_MNT}${mount_point}"
EOF
    fi
}

# ==============================================================================
# 3. 根据发行版处理逻辑
# ==============================================================================

if [ "$DISTRO" == "Guix" ]; then
    # --- Guix 模式 (Root on tmpfs) ---
    echo "检测到 Guix: 启用 Root on tmpfs 模式"

    if [ ! -f "$CONFIG_FILE" ]; then
        echo "错误: 找不到配置文件 $CONFIG_FILE"
        exit 1
    fi

    # [关键修改] 在挂载任何子卷之前，先将 tmpfs 挂载到根目录
    # mode=0755 确保普通用户无法随意写入根目录，但 root 可以
    cat >> "$MOUNT_SCRIPT" <<EOF
# --- [Guix 特有] 挂载 Root 为 tmpfs ---
echo "正在挂载 tmpfs 到 $TARGET_MNT (Volatile Root)..."
mount -t tmpfs -o mode=0755,size=4G tmpfs "$TARGET_MNT"
EOF

    echo "正在解析 $CONFIG_FILE ..."

    # 提取定义块内容并解析
    BLOCK_CONTENT=$(sed -n '/(define %btrfs-subvolumes/,/))/p' "$CONFIG_FILE")

    echo "$BLOCK_CONTENT" | grep '"' | while read -r line; do
        sv_name=$(echo "$line" | awk -F'"' '{print $2}')
        mnt_path=$(echo "$line" | awk -F'"' '{print $4}')

        if [ -n "$sv_name" ] && [ -n "$mnt_path" ]; then
            # 这里的 mnt_path 是 /gnu, /var/lib 等
            process_subvol "$sv_name" "$mnt_path"
        fi
    done

else
    # --- 其他发行版模式 (Root on Btrfs) ---
    echo "检测到 $DISTRO: 标准 Btrfs Root 模式"

    # 1. 先挂载根目录 @
    process_subvol "SYSTEM/$DISTRO/@" "/"

    # 2. 挂载其他标准目录
    process_subvol "SYSTEM/$DISTRO/@var" "/var"
    process_subvol "SYSTEM/$DISTRO/@opt" "/opt"
    process_subvol "SYSTEM/$DISTRO/@srv" "/srv"

    # 3. 挂载 Home
    process_subvol "DATA/Home/$DISTRO" "/home"
fi

# ==============================================================================
# 4. 收尾工作
# ==============================================================================

chmod +x "$MOUNT_SCRIPT"

echo "========================================"
echo "完成！"
echo "Root on tmpfs 模式提示: 生成的挂载脚本已配置为先挂载 tmpfs 作为根。"
echo "挂载脚本已生成: $MOUNT_SCRIPT"
echo "使用方法: ./mount-all.sh /dev/sdX"
echo "========================================"
