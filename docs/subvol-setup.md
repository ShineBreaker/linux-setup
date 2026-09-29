# subvol-setup.sh — 初始化 Btrfs 子卷并生成 mount-all.sh

- 源码：`scripts/subvol-setup.sh`
- 调用方：`just subvol-setup <distro> [path]`（justfile 先 `cd scripts`——**必须**经 just 调用或自行 cd 到 `scripts/`）

## 用法

```bash
just subvol-setup Guix /mnt    # Guix：Root-on-tmpfs 布局
just subvol-setup Arch /mnt    # 其他发行版：标准 Btrfs root 布局
```

参数：`distro` 必填，`path` 为 Btrfs 分区当前挂载点（默认 `/mnt`，子卷在其上创建）。

## 相对路径契约

| 路径 | 解析（CWD=`scripts/`） | 说明 |
| ---- | ---------------------- | ---- |
| `CONFIG_FILE=../../../source/information.scm` | 父仓库 `source/information.scm` | Guix 模式解析 `%btrfs-subvolumes` 定义块 |
| `MOUNT_SCRIPT=../mount-all.sh` | 本目录 `mount-all.sh` | 生成的挂载脚本，由 `just mount-all` 消费 |

> 注意：本 AGENTS.md 旧版写的 `../configs/information.scm` 是过期路径——实际代码用 `../../../source/information.scm`（从 `scripts/` 上三级到父仓库根），该文件存在且含 `%btrfs-subvolumes`。

## 两种布局

- **Guix（Root on tmpfs）**：生成的脚本先 `mount -t tmpfs ... /mnt`（`mode=0755,size=4G`），再按 `%btrfs-subvolumes` 逐项 `mkdir -p` + `mount -o subvol=...,compress=zstd,noatime`。
- **其他发行版**：固定建 `SYSTEM/<distro>/{@,@var,@opt,@srv}` + `DATA/Home/<distro>`，`/` 走 `subvol=`（无 compress 参数）。

`process_subvol` 对已存在子卷跳过创建只写挂载命令。

## 变更记录

- 2026-09-29：补 `set -euo pipefail`；配置解析管道包 `{ grep '"' || true; }`（pipefail 下配置缺引号行不致静默终止）；`local x=$(cmd)` 拆行。
