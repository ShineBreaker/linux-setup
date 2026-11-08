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
just xdesktop-setup [name]  # 容器内安装 TigerVNC + XFCE + noVNC
just xdesktop-start [name]  # 启动容器内桌面（Xvnc + XFCE + noVNC）
just xdesktop-vnc [name]    # 打印 noVNC / VNC / 隧道访问方式
just xdesktop-hermes [name] # 容器内安装 Hermes agent 运行时
just dsbot-start            # 启动 DS Bot 应用（默认 3081）
just agent-desktop-start    # 起容器内 agent 桌面驱动 daemon（复用 :90 桌面）
just desktop-view-install   # 装「容器桌面」.desktop 入口（应用菜单可搜）
just desktop-view            # 直接打开容器桌面查看
```

## 仓库结构

```
├── justfile              # 所有任务定义（唯一入口，手册见 docs/justfile.md）
├── scripts/              # 独立 shell 脚本（被 justfile 调用，各篇见 docs/）
│   ├── backup-flatpak-apps.sh    # Flatpak 应用备份
│   ├── restore-flatpak-apps.sh   # Flatpak 恢复（交互式确认）
│   ├── link-data-folders.sh      # /data bind mount 到 $HOME（含 fstab 持久化）
│   ├── subvol-setup.sh           # Btrfs 子卷初始化 + 生成 mount-all.sh
│   ├── patch-xdg-open.sh         # 容器 xdg-open 包装修补
│   ├── verify-ai-toolchain.sh    # AI 工具链验证（pass/fail/warn）
│   ├── xdesktop.sh               # 容器内 Xvnc + XFCE + noVNC 桌面
│   ├── dsbot.sh                  # DS Bot 应用解包/启停/状态/日志
│   ├── agent-desktop.sh          # 容器内 agent 桌面驱动层（cua-driver daemon 驱动 :90）
│   └── desktop-view.sh            # 一键打开容器桌面（.desktop 入口 + 查看器选择）
├── files/                # 容器环境变量模板（KEY=VALUE）
│   ├── env-arch          # Arch（lib 路径前缀 /usr/lib）
│   └── env-fedora        # Fedora（lib 路径前缀 /usr/lib64）
├── tools/                # arch-chroot、genfstab（来自 arch-install-scripts）
└── docs/                 # 脚本/任务手册与 AI 容器专题（索引 docs/README.md）
```

## 架构与设计决策

各机制的完整说明已迁至 `docs/`（索引：[docs/README.md](docs/README.md)）——容器隔离模型、env 文件契约、scheme handler 同步、AppImage 包装见 [docs/justfile.md](docs/justfile.md)；xdg-open 根因见 [docs/patch-xdg-open.md](docs/patch-xdg-open.md)；subvol 相对路径契约见 [docs/subvol-setup.md](docs/subvol-setup.md)。要点提醒：

- 容器不共享宿主 `$HOME`（`init-hooks` umount 后 bind 独立目录）；`/data` 是唯一共享卷。
- `subvol-setup.sh` 依赖 `cd scripts` 后的相对路径，必须经 `just subvol-setup` 调用。
- `register-scheme-handlers`/`wrap-appimage` 都写宿主 `~/.local/share/applications/`。

## 开发约定

- 语言：中文注释/输出、英文标识符；脚本统一 `#!/usr/bin/env bash` + `set -euo pipefail`（`verify-ai-toolchain.sh` 例外：探测器语义刻意不带 `-e`，见文件头注释）。
- 注释只留关键：文件头写一行用途和一行文档指针，正文只写「为什么」级别的陷阱。说明写进 `docs/<脚本名>.md`（justfile 写进 `docs/justfile.md`），并在 `docs/README.md` 登记。
- 修改脚本前先保存 HEAD 版本作基线，在 PATH 桩与临时 `HOME` 下对比新旧版本的输出与外部命令 argv。fstab、mount、distrobox、flatpak 一律不真跑。
- 包管理器：容器内 `uv`（非 pip）、`pnpm`（非 npm）；宿主用 `guix shell` + `manifest.scm`。
- 测试：无自动化测试套件；`verify-ai-toolchain.sh` 是唯一近似测试的脚本（验证 AI 容器运行时状态）。
- tools/ 下 `arch-chroot`、`genfstab` 来自 arch-install-scripts，非本项目代码。

## 注意事项

- AI 容器（`init-ai`）需宿主存在 `/dev/dri`、`/dev/accel` 设备节点才启用加速，缺失仅警告不阻止创建
- GCC 15 的 `#include_next <stdlib.h>` 坑：当 `CPLUS_INCLUDE_PATH`/`C_INCLUDE_PATH` 含 `/usr/include`、或 `CXXFLAGS` 带 `-isystem /usr/include` 时，`<cstdlib>` 的 `#include_next <stdlib.h>` 会失败。env 文件已把这些变量设为空值，但 distrobox 会从 Guix 宿主泄漏它们——仅在 login shell（`/etc/profile.d/`）被清除，non-login shell 仍有泄漏风险
- `restore-flatpak-apps.sh` 是交互式脚本（y/N 确认），勿在非交互环境调用；`link-data-folders.sh` 会修改 `/etc/fstab` 并执行 `sudo mount --bind`，属系统级操作
