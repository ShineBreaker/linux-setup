# linux-setup 文档索引

Distrobox 容器化开发环境与系统初始化工具的文档。

## 任务入口与系统脚本

| 对象 | 文档 |
| ---- | ---- |
| justfile（全部 recipe、隔离模型、env 文件契约） | [justfile.md](justfile.md) |
| scripts/backup-flatpak-apps.sh | [backup-flatpak-apps.md](backup-flatpak-apps.md) |
| scripts/restore-flatpak-apps.sh | [restore-flatpak-apps.md](restore-flatpak-apps.md) |
| scripts/link-data-folders.sh | [link-data-folders.md](link-data-folders.md) |
| scripts/subvol-setup.sh | [subvol-setup.md](subvol-setup.md) |
| scripts/verify-ai-toolchain.sh | [verify-ai-toolchain.md](verify-ai-toolchain.md) |
| scripts/patch-xdg-open.sh | [patch-xdg-open.md](patch-xdg-open.md) |
| scripts/hermes-desktop.sh | [hermes-desktop.md](hermes-desktop.md) |

## 专题

- [ai-toolchain.md](ai-toolchain.md) — AI 推理容器（架构、工具、已知问题）
- [hermes-desktop.md](hermes-desktop.md) — 容器内 Xvnc + XFCE 桌面（Hermes Bot Screen / VNC / 资源实测）
