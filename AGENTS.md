# AGENTS.md

本仓库是 Guix System 宿主上的 Linux 系统配置/初始化工具集，核心功能是通过 Distrobox 管理容器化开发环境，以及提供 Btrfs 子卷初始化、Flatpak 备份恢复等系统管理脚本。

## 关键命令

所有命令通过 `just`（justfile 任务运行器）执行：

```bash
just --list              # 查看所有可用任务（按 group 分类）
just --list -g distrobox  # 只看 distrobox 组
just --list -g flatpak    # 只看 flatpak 组
just --list -g system     # 只看 system 组
```

常用操作：

```bash
just init-arch [name]      # 一键创建+配置 Arch 容器
just init-fedora [name]    # 一键创建+配置 Fedora 容器
just init-davinci [name]   # 一键创建+配置 DaVinci Resolve 容器
just init-ai [name]        # 一键创建+配置 AI 推理容器（Fedora + iGPU/NPU 透传）
just verify-ai [name]      # 验证 AI 容器工具链完整性
just enter [name]          # 进入容器
just upgrade [name]        # 升级容器内包（自动检测 pacman/dnf）
```

## 仓库结构

```
├── justfile              # 所有任务定义（唯一入口点）
├── scripts/              # 独立 shell 脚本（被 justfile 调用）
│   ├── backup-flatpak-apps.sh    # Flatpak 应用备份
│   ├── restore-flatpak-apps.sh   # Flatpak 应用恢复（交互式确认）
│   ├── link-data-folders.sh      # 宿主 /data bind mount 到 $HOME（含 fstab 持久化）
│   ├── subvol-setup.sh           # Btrfs 子卷初始化 + 生成 mount-all.sh
│   └── verify-ai-toolchain.sh    # AI 容器工具链验证（pass/fail/warn 输出）
├── files/                # 容器环境变量模板（KEY=VALUE 格式）
│   ├── env-arch          # Arch Linux 环境变量（lib 路径前缀 /usr/lib）
│   └── env-fedora        # Fedora 环境变量（lib 路径前缀 /usr/lib64）
├── tools/                # 外部工具（Arch 安装脚本使用的 arch-chroot、genfstab）
└── docs/
    └── ai-toolchain.md   # AI 容器详细文档（架构、已安装工具、已知问题）
```

## 架构与设计决策

### 容器隔离模型

- 容器不共享宿主 `$HOME`。创建时通过 `init-hooks` 先 umount distrobox 强制挂载的宿主 home，再 bind mount 独立的 `/var/lib/distrobox-homes/<name>` 作为容器 home
- `/data` 分区通过 `--volume` 共享到所有容器，`link-data` 任务在容器内创建 `/data/*` → `$HOME/*` 的符号链接
- 所有容器均通过 `setup-env` 注入环境修正脚本（同时生成 bash `/etc/profile.d/` 和 fish `/etc/fish/conf.d/` 版本）

### 环境变量文件（files/env-*）

- **目的**：Guix System 宿主的 PATH 和其他变量会"污染"容器环境。env 文件将所有路径重写为容器内标准 FHS 路径，并显式清空 Guix/Nix 特有变量
- **格式**：`KEY=VALUE` 表示 export，`KEY=`（空值）表示 unset，`#` 开头为注释
- **Arch vs Fedora 的差异**：Arch 用 `/usr/lib`，Fedora 用 `/usr/lib64`；Arch 的 perl/git 有额外路径

### subvol-setup 的路径依赖

`subvol-setup.sh` 内部使用相对路径引用 `../configs/information.scm` 和输出到 `../mount-all.sh`，所以 justfile 中**必须先 `cd scripts` 再执行**。Guix 模式还会解析 Scheme 配置文件中的 `%btrfs-subvolumes` 定义块。

### xdg-open 修补

Guix System 宿主上 `host-spawn` 将容器内 CWD 路径（`/run/host/...`）原封不动传给宿主，而宿主不存在该路径。`patch-xdg-open` 在 host-spawn 调用前 `cd $HOME` 来规避。

### Scheme handler 同步

> 浏览器跳转 `zcode://callback` 时为何能正确回到容器内 ZCode —— 见 `justfile` 中 `register-scheme-handlers`

容器内 AppImage（如 ZCode）登录回调依赖 `x-scheme-handler/<scheme>` desktop entry，但 host-spawn 把 `xdg-open <scheme>://...` 转发到宿主时，宿主要么没有对应 desktop entry，要么 Exec 路径无效（如 `/home/.../squashfs-root/zcode`，AppImage 实际在容器内才可执行）。`register-scheme-handlers` 把容器内带 `x-scheme-handler/*` 的 desktop entry 写到宿主：

1. 创建 `<container>-<basename>.desktop`（Exec 加 `distrobox-enter` 前缀）
2. 修补宿主上同名的孤儿 `.desktop`（Exec 路径在宿主不存在时替换为 1 的 Exec）
3. 写 `~/.local/share/applications/defaults.list`（glib fallback，规避 home-manager 管的只读 `~/.config/mimeapps.list`）
4. `update-desktop-database` 刷新 `mimeinfo.cache`

边界：只在容器内 Exec 路径实际存在时注册（避免覆盖宿主原本可用的 handler，例如 `.cc-switch-real-handler.desktop` 不会被错误替换）。

### AppImage 包装

> 手动包装任意 AppImage 为 distrobox 启动的 .desktop —— 见 `justfile` 中 `wrap-appimage`

`wrap-appimage <path-to-AppImage>` 给单个 AppImage 快速生成 `~/.local/share/applications/<Name>.desktop`：

- Exec 加 `distrobox-enter -n <container> --` 前缀
- 已有同名 .desktop 时备份到 `.bak` 后原地修改 Exec
- 已包装（Exec 已是 distrobox-enter 形式）则跳过
- 冲突检测：若宿主上有大小写不敏感的同名 .desktop（如 `zcode.desktop` 是 `register-scheme-handlers` 留下的），复用之避免菜单重复
- Name 推断优先级：去 `-linux-x86_64` / `-x86_64` 架构 → 去版本号 `-1.2.3` → 兜底取第一个 `-` 前

与 `register-scheme-handlers` 的区别：后者是"从容器内 scheme handler 同步到宿主"（包括 scheme 注册），前者是"给裸 AppImage 手动建入口"（无 scheme 注册）。两者在 zcode 这种"AppImage + scheme handler"场景下互补，冲突检测保证不重复。

## 开发约定

- **语言**：脚本和文档主要使用中文注释/输出，代码标识符为英文
- **脚本风格**：所有 shell 脚本使用 `#!/usr/bin/env bash`，使用 `set -euo pipefail`（部分老脚本仅用 `set -e`）
- **包管理器优先级**：在容器内使用 `uv`（非 pip）、`pnpm`（非 npm）；宿主使用 `guix shell` + `manifest.scm`
- **测试**：无自动化测试套件。`verify-ai-toolchain.sh` 是唯一类似测试的脚本，验证 AI 容器运行时状态
- **tools/ 下的文件**：`arch-chroot` 和 `genfstab` 来自 Arch Linux 安装脚本（arch-install-scripts），不是本项目代码

## 注意事项

- AI 容器（`init-ai`）需要宿主存在 `/dev/dri` 和 `/dev/accel` 设备节点才能启用加速，否则只发出警告不会阻止创建
- GCC 15 有 `#include_next <stdlib.h>` 问题：当 `CPLUS_INCLUDE_PATH`/`C_INCLUDE_PATH` 包含 `/usr/include` 或 `CXXFLAGS` 中有 `-isystem /usr/include` 时，`<cstdlib>` 的 `#include_next <stdlib.h>` 会失败。env 文件中这些变量已设为空值（unset），但 distrobox 会从 Guix 宿主泄漏这些变量——仅在 login shell（`/etc/profile.d/`）中被清除，non-login shell 仍有泄漏风险
- `restore-flatpak-apps.sh` 是交互式脚本（需要用户确认 y/N），不应在非交互环境调用
- `link-data-folders.sh` 会修改 `/etc/fstab` 并执行 `sudo mount --bind`，属于系统级操作
