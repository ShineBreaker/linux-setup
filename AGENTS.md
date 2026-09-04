# AGENTS.md

Guix System 宿主上的 Linux 系统配置/初始化工具集：通过 Distrobox 管理容器化开发环境，附带 Btrfs 子卷初始化、Flatpak 备份恢复等系统管理脚本。

## 关键命令

所有命令通过 `just` 执行，`just --list` 按 group 分类列出全部任务：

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
├── justfile              # 所有任务定义（唯一入口）
├── scripts/              # 独立 shell 脚本（被 justfile 调用）
│   ├── backup-flatpak-apps.sh    # Flatpak 应用备份
│   ├── restore-flatpak-apps.sh   # Flatpak 恢复（交互式确认）
│   ├── link-data-folders.sh      # /data bind mount 到 $HOME（含 fstab 持久化）
│   ├── subvol-setup.sh           # Btrfs 子卷初始化 + 生成 mount-all.sh
│   └── verify-ai-toolchain.sh    # AI 工具链验证（pass/fail/warn）
├── files/                # 容器环境变量模板（KEY=VALUE）
│   ├── env-arch          # Arch（lib 路径前缀 /usr/lib）
│   └── env-fedora        # Fedora（lib 路径前缀 /usr/lib64）
├── tools/                # arch-chroot、genfstab（来自 arch-install-scripts）
└── docs/ai-toolchain.md  # AI 容器文档（架构、工具、已知问题）
```

## 架构与设计决策

### 容器隔离模型
- 容器不共享宿主 `$HOME`：`init-hooks` 先 umount distrobox 强制挂载的宿主 home，再 bind mount `/var/lib/distrobox-homes/<name>` 作容器 home
- `/data` 经 `--volume` 共享给所有容器，`link-data` 在容器内建 `/data/*` → `$HOME/*` 软链；`setup-env` 给每个容器注入环境修正脚本（bash `/etc/profile.d/` + fish `/etc/fish/conf.d/` 双版本）

### 环境变量文件（files/env-*）
- 目的：宿主（Guix）的 PATH 等变量会污染容器环境，env 文件把路径重写为容器内标准 FHS 路径并清空 Guix/Nix 特有变量；格式：`KEY=VALUE` 为 export，`KEY=`（空值）为 unset，`#` 为注释
- Arch/Fedora 差异：lib 路径前缀分别为 `/usr/lib` 和 `/usr/lib64`；Arch 的 perl/git 另有额外路径

### subvol-setup 的路径依赖
`subvol-setup.sh` 用相对路径引用 `../configs/information.scm`、输出 `../mount-all.sh`，故 justfile 中必须先 `cd scripts` 再执行；Guix 模式还会解析 Scheme 配置里的 `%btrfs-subvolumes` 定义块。

### xdg-open 修补
`host-spawn` 把容器内 CWD（`/run/host/...`）原样传给宿主而该路径在宿主不存在，`patch-xdg-open` 在调用前 `cd $HOME` 规避。

### Scheme handler 同步
浏览器跳转 `zcode://callback` 能回到容器内 ZCode 即靠此机制（`register-scheme-handlers`）：容器内 AppImage 的登录回调依赖 `x-scheme-handler/<scheme>` desktop entry，但 host-spawn 把 `xdg-open <scheme>://...` 转发到宿主后，宿主要么无对应 entry、要么 Exec 路径无效（AppImage 只在容器内可执行）。该任务把容器内带 `x-scheme-handler/*` 的 entry 同步到宿主：

1. 生成 `<container>-<basename>.desktop`，Exec 加 `distrobox-enter` 前缀
2. 修补宿主同名孤儿 `.desktop`：其 Exec 在宿主不存在时替换为上一步的 Exec
3. 写 `~/.local/share/applications/defaults.list`（glib fallback，避开 home-manager 管的只读 `~/.config/mimeapps.list`），并 `update-desktop-database` 刷新 `mimeinfo.cache`

边界：仅当容器内 Exec 路径实际存在时注册，避免覆盖宿主原本可用的 handler（如 `.cc-switch-real-handler.desktop`）。

### AppImage 包装
`wrap-appimage <path-to-AppImage>` 给单个裸 AppImage 手动生成 distrobox 启动的 `~/.local/share/applications/<Name>.desktop`：

- Exec 加 `distrobox-enter -n <container> --` 前缀；已有同名则备份 `.bak` 后原地改 Exec，已包装（Exec 已是 distrobox-enter 形式）则跳过
- 冲突检测：宿主有大小写不敏感的同名 .desktop（如 `register-scheme-handlers` 留下的）时复用之，避免菜单重复
- Name 推断：去 `-linux-x86_64`/`-x86_64` 架构 → 去版本号 `-1.2.3` → 兜底取第一个 `-` 前
- 与 `register-scheme-handlers` 的区别：后者从容器同步 scheme handler 到宿主（含 scheme 注册），本任务给裸 AppImage 建入口（无 scheme 注册），二者在 zcode 这类场景互补

## 开发约定

- 语言：中文注释/输出、英文标识符；脚本统一 `#!/usr/bin/env bash` + `set -euo pipefail`（部分老脚本仅 `set -e`）
- 包管理器：容器内 `uv`（非 pip）、`pnpm`（非 npm）；宿主用 `guix shell` + `manifest.scm`
- 测试：无自动化测试套件；`verify-ai-toolchain.sh` 是唯一近似测试的脚本（验证 AI 容器运行时状态）
- tools/ 下 `arch-chroot`、`genfstab` 来自 arch-install-scripts，非本项目代码

## 注意事项

- AI 容器（`init-ai`）需宿主存在 `/dev/dri`、`/dev/accel` 设备节点才启用加速，缺失仅警告不阻止创建
- GCC 15 的 `#include_next <stdlib.h>` 坑：当 `CPLUS_INCLUDE_PATH`/`C_INCLUDE_PATH` 含 `/usr/include`、或 `CXXFLAGS` 带 `-isystem /usr/include` 时，`<cstdlib>` 的 `#include_next <stdlib.h>` 会失败。env 文件已把这些变量设为空值，但 distrobox 会从 Guix 宿主泄漏它们——仅在 login shell（`/etc/profile.d/`）被清除，non-login shell 仍有泄漏风险
- `restore-flatpak-apps.sh` 是交互式脚本（y/N 确认），勿在非交互环境调用；`link-data-folders.sh` 会修改 `/etc/fstab` 并执行 `sudo mount --bind`，属系统级操作
