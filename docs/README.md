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
| scripts/xdesktop.sh | [xdesktop.md](xdesktop.md) |
| scripts/dsbot.sh | [dsbot.md](dsbot.md) |
| scripts/agent-desktop.sh | [agent-desktop.md](agent-desktop.md) |
| scripts/desktop-view.sh | [desktop-view.md](desktop-view.md) |

## 专题

- [ai-toolchain.md](ai-toolchain.md) — AI 推理容器（架构、工具、已知问题）
- [xdesktop.md](xdesktop.md) — 容器内 Xvnc + XFCE + noVNC 桌面（浏览器访问 / Hermes 接入 / 资源实测）
- [dsbot.md](dsbot.md) — DS Bot 应用（AppImage）部署与生命周期管理、skill 装载路径
- [agent-desktop.md](agent-desktop.md) — 容器内 agent 的桌面驱动层（cua-driver daemon 驱动 :90 桌面）
- [desktop-view.md](desktop-view.md) — 一键打开容器桌面（.desktop 入口 / vncviewer / noVNC 兜底）
