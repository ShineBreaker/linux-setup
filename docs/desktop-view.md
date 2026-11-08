# desktop-view.sh — 一键打开容器桌面

给「查看容器内桌面」做一个真正双击可用的入口：桌面没起会先拉起，再选查看器打开。
桌面本身由 [xdesktop.sh](xdesktop.md) 管，本脚本只做**入口**。

## 用法

```bash
just desktop-view-install   # 装 .desktop 入口（应用菜单搜「容器桌面」）
just desktop-view           # 命令行直接打开
```

`desktop-view-install` 写两个文件：

| 文件 | 作用 |
| ---- | ---- |
| `~/.local/bin/container-desktop` | 包装脚本（.desktop 只认绝对路径，包装里再解析仓库位置，仓库搬家不断入口） |
| `~/.local/share/applications/container-desktop.desktop` | 桌面项，Name=容器桌面，Icon=computer |

## 查看器选择（按序）

1. **原生 `vncviewer`** → `127.0.0.1:5977`（`-SecurityTypes None`，回环免密）
2. 没有则 **浏览器开 noVNC** → `http://127.0.0.1:6080/vnc.html?autoconnect=1&resize=scale`
3. 都没有则报错，把手动地址打出来

### vncviewer 在 Guix 宿主上的解析

系统 profile 装了 `tigervnc-client` 但通常**不链接到 PATH**，所以解析顺序是：
`command -v vncviewer` → glob `/gnu/store/*tigervnc-client*/bin/vncviewer`。
store 路径随升级变化，但 glob 每次现算；哪天 store 里没有了（包被删/GC）会自动
退化到浏览器。容器内视角的前缀 `/run/host/gnu/store` 也试，便于在容器里调试同一脚本。

## 与其它任务的关系

```
desktop-view-open ──┬─> xdesktop.sh start（桌面没起时）
                    └─> vncviewer / xdg-open
agent-desktop-start ──> xdesktop.sh start + cua-driver daemon（给 agent 驱动用）
```

人要「看」用 desktop-view，agent 要「驱动」用 agent-desktop，桌面是同一块 `:90`。

## 已知状态（2026-11-08 实测）

- 宿主 store 有 `tigervnc-client-1.15.0`，`vncviewer` 二进制可用
- 容器内 `podman` 不可用（宿主侧工具），`open` 子命令要在宿主执行；
  `install` 子命令写的路径（`~/.local/bin`、`~/.local/share/applications`）宿主容器共享，
  在容器内执行也可完成安装
