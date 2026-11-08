# agent-desktop.sh — 容器内 agent 的桌面驱动层

给跑在容器里的 agent（DS Bot 团队、claude-code 等）一块**能驱动**的桌面：
复用 [xdesktop.sh](xdesktop.md) 起的 `:90` 桌面，在容器内起一个专用
cua-driver daemon。分工：**xdesktop 管桌面本身，本脚本管「谁来驱动」**。

## 与 xdesktop 的契约

| 项 | 值 | 来源 |
| -- | -- | -- |
| 显示号 | `:90`（避开 hermes bot_desktop 的 20–89 段） | xdesktop.sh |
| 运行目录 | `/tmp/xdesktop/`（宿主容器共享 /tmp） | xdesktop.sh |
| XAUTHORITY | `/tmp/xdesktop/Xauthority` | xdesktop.sh |
| 会话总线地址 | `/tmp/xdesktop/dbus-address` | xdesktop.sh 显式发布，供外部驱动进程找 AT-SPI |

启动前会检查 `rfb.sock`，桌面没起就自动调 `xdesktop.sh start`。

## 为什么 daemon 要用 uid 1000

AT-SPI 总线的 EXTERNAL 认证**按 uid 放行**。桌面会话（dbus-run-session + Xfce）
以容器内 uid 1000 跑；daemon 若以 root 起，能拿到进程列表但拿不到窗口元素树，
`list_windows` 返回空。所以 `podman exec -u 1000` 不能省。

## 任务

```bash
just agent-desktop-start  my-distrobox   # 桌面没起先拉起，再起 daemon，打印驱动命令
just agent-desktop-status my-distrobox   # 桌面/daemon 状态 + 驱动命令速查
just agent-desktop-shot   my-distrobox /tmp/s.png   # 截图到宿主路径
just agent-desktop-windows my-distrobox  # 列窗口（坐标计算/开关验证）
just agent-desktop-stop   my-distrobox   # 只停 daemon，不动桌面
```

驱动命令（status 也会打印，容器内执行）：

```bash
podman exec -u 1000 my-distrobox cua-driver call --socket /tmp/xdesktop/cua-driver.sock list_windows '{}'
podman exec -u 1000 my-distrobox cua-driver call --socket /tmp/xdesktop/cua-driver.sock \
    get_desktop_state --screenshot-out-file /tmp/s.png '{}'
podman exec -u 1000 my-distrobox cua-driver call --socket /tmp/xdesktop/cua-driver.sock \
    click '{"x":330,"y":300,"scope":"desktop"}'
```

socket 放共享 `/tmp`：宿主与容器都能 `call`，daemon 只在容器内跑。

## 使用要点

- **一个 daemon 一个后端**，启动时从环境固定（DISPLAY/XAUTHORITY/DBUS）。别拿这个
  socket 去驱动别的显示号——它不会报错，会静默操作另一块桌面
- 驱动前先 `list_windows` 确认看到的屏幕是对的
- AT-SPI 元素树依赖 xdesktop 启动时开着的 a11y 桥（`GTK_MODULES=gail:atk-bridge`），
  这是 xdesktop.sh 刻意保留的，不要关
- 容器内 cua-driver 装在 `/usr/local/bin/cua-driver`（0.38.0）；版本不低于
  hermes 便携工具链里的 0.21.0，无需另外搬

## 与 hermes bot_desktop 的关系（已退役）

hermes 2026-11-08 停用。它的 `bot_desktop`（Xvnc+Xfce，RFB unix socket，display
20–89，Python API 管理）归档在 `/data/ds-bot/archive/hermes/`，完整包在
`/data/ds-bot/bot-desktop/pkg/bot_desktop/`（launcher.sh 路线无 Python 依赖，可作
无 noVNC 需求时的备选）。本脚本是它的替代：桌面走 xdesktop，驱动走 cua-driver daemon。
