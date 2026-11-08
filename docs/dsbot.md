# dsbot.sh — DS Bot 应用管理

DS Bot 是 DeepSeek Harness 的桌面应用（AppImage 打包），跑 Bot 团队（主 Bot + 子 Bot + 群聊）。
本脚本管它的**部署与生命周期**；容器与桌面的关系见
[agent-desktop.md](agent-desktop.md) 与 [xdesktop.md](xdesktop.md)。

## 布局

| 路径 | 内容 |
| ---- | ---- |
| `/data/Programs/ds-bot/DS-Bot-<版本>-linux-x86_64.AppImage` | 安装包（用户放置） |
| `/data/Programs/ds-bot/squashfs-root/` | 解包产物（`--appimage-extract`） |
| `/data/ds-bot/data/` | 数据目录（`DS_BOT_HOME`）：sessions / bot 团队 state / automations / attachments |
| `/data/ds-bot/logs/dsbot.log` | 运行日志 |
| `/data/ds-bot/run/dsbot.pid` | pid 文件（仅本脚本启动的实例） |

## 启动契约（反推自 `resources/app/src/host.mjs`）

- 入口：`<squashfs-root>/resources/app/src/host.mjs`，用 AppImage **内置 node**
  （`resources/primary-runtime/dependencies/node/bin/node`，v24）跑，cwd 必须是 `resources/app`
- 环境变量：`DS_BOT_HOME`（数据目录）、`DS_BOT_PORT`（端口，**不设则随机**）
- profile 名由应用硬编码为 `ds-bot`，无需环境变量
- Web GUI 默认 `http://127.0.0.1:3081/`，返回 401 是正常的（要登录）

## 任务

```bash
just dsbot-setup     # 解包 AppImage + 建数据/日志/运行目录（幂等）
just dsbot-start     # 启动（已在跑则直接报状态）
just dsbot-stop      # 停本脚本起的实例
just dsbot-status    # 端口/pid/数据目录/日志
just dsbot-logs 100  # 看日志
```

环境变量覆盖：`DSBOT_APPDIR`（默认 `/data/Programs/ds-bot`）、`DSBOT_HOME`、
`DSBOT_PORT`（默认 3081）、`DSBOT_RUNDIR`、`DSBOT_LOGDIR`。

## 升级

换新 AppImage 到 `$APPDIR` → `rm -rf squashfs-root` → `just dsbot-setup`。
数据目录不动，会话/团队/定时任务全保留。

## Skill 装载路径（DS Bot 特有，无同步任务）

应用启动时合并两个来源：

1. `/data/Programs/ds-bot/squashfs-root/resources/office-skills/`（应用自带，升级会重置）
2. `~/.agents/skills/<名字>/SKILL.md`（用户级，持久；每个会话回合自动加载）

要加 skill 就放第 2 个路径，属主保持 `1000:1000`（容器内 root 复制过来的文件要
`chown`，否则宿主侧管理工具改不动）。

## 已知状态（2026-11-08 实测）

- 既有实例以 **root** 跑在宿主（`/proc` 属主 root）；本脚本不主动降权，与既有实例一致
- 端口探测用 `curl http://127.0.0.1:$PORT/`：通了即算在跑（401 也算通）
- Bot 团队的定时任务在 `$DSBOT_HOME/automations/`，与应用同生命周期，无需额外守护
