# 容器内 X 桌面（xdesktop.sh）

在 Distrobox 容器里跑一套精简 XFCE，通过 TigerVNC 的 `Xvnc` 提供 X 显示，再用 noVNC 让浏览器直接访问。桌面同时服务两个使用方：你自己，以及容器内的 Hermes（`computer_use` / Bot Screen）。

## 为什么是容器

宿主是 Guix System + niri（Wayland）。把 XFCE 塞进宿主声明式配置既污染系统，又要为 VNC 额外开洞；虚拟机则要付 guest 内核 + QEMU 的常数开销。容器共享内核，实测空载只有约 2 MB。

| 方案 | 桌面常驻内存 | 额外常数开销 |
| ---- | ------------ | ------------ |
| 本方案：容器 + Xvnc + 精简 XFCE | **PSS 约 153 MB** | 容器本身约 2 MB |
| KVM 虚拟机 + XFCE | 同上 | guest 内核 + init + QEMU 约 300–400 MB |

Hermes 官方用的也是同一套组合（`tigervnc-standalone-server` + 5 个 XFCE 组件），说明这不是野路子。

## 为什么不用 `xfce4-session`

Hermes 官方启动器刻意分组件启动（`xfsettingsd → xfwm4 → xfdesktop → xfce4-panel`）：

- `xfce4-session` 期待一个 logind session scope，容器里没有；
- 完整 `xfce4` 元包会拉进 screensaver / power-manager / polkit agent，在没有密码的 headless 桌面里会锁屏或弹空对话框。

本脚本沿用同样的拆分方式。

## 架构

```
宿主 Guix + niri
└── my-distrobox（Arch；host network/pid/ipc，/tmp 与 /run/user/1000 共享）
    ├── Xvnc :90
    │   ├── unix socket /tmp/xdesktop/rfb.sock
    │   └── TCP 127.0.0.1:5977
    ├── websockify 127.0.0.1:6080  →  bridge 到 5977，静态页来自 /opt/novnc
    ├── dbus-run-session
    │   └── xfsettingsd / xfwm4 / xfdesktop / xfce4-panel
    └── ~/.hermes/hermes-agent（可选，Hermes 本体）
```

display 号默认 `:90`，避开 Hermes `bot_desktop` 自用的 `:20`–`:89` 段。

## 前置条件

用 `just create-arch <name>` 创建的 Distrobox 容器。需要保持 `network=host`、`pid=host`，X socket 才能被宿主直接访问。

## 使用

```bash
just xdesktop-setup my-distrobox    # 装显示栈 + noVNC + websockify（幂等）
just xdesktop-start my-distrobox    # 启动，约 3 秒
just xdesktop-status my-distrobox
just xdesktop-stop my-distrobox
```

`setup` 会做一次 `pacman -Syu`（Arch 滚动发行不支持部分更新），然后装：

- `tigervnc`、`xfce4-panel`、`xfwm4`、`xfdesktop`、`xfce4-settings`、`xfce4-terminal`、`dbus`、xorg 工具
- `websockify`（Arch 没有包，用 `uv tool install`）
- `noVNC` 静态发行包到 `/opt/novnc`

## 访问桌面

### 浏览器（noVNC，推荐，不用装客户端）

```
http://127.0.0.1:6080/vnc.html?autoconnect=1&resize=scale
```

### 原生 VNC 客户端

宿主没装客户端时：

```bash
guix install tigervnc-client   # 提供 vncviewer
vncviewer 127.0.0.1:5977
```

### 从其它机器

不要直接暴露端口，走 SSH 隧道：

```bash
ssh -L 6080:127.0.0.1:6080 <user>@<host>
# 然后浏览器打开 http://127.0.0.1:6080/vnc.html
```

两个端口都只绑 `127.0.0.1`，无密码。`just xdesktop-vnc my-distrobox` 会打印当前连接信息。

## 在容器内安装 Hermes

```bash
just xdesktop-hermes my-distrobox
```

做两件事：克隆 `hermes-agent` 到容器内 `~/.hermes/hermes-agent`，然后跑 `setup-hermes.sh --runtime-only`（走 `pm.cli install`，按 `uv.lock` 哈希校验装 Python、工具与依赖，包括 pm 管理的 `cua-driver`）。

安装后：

```bash
distrobox-enter my-distrobox -- bash -lc \
  'cd ~/.hermes/hermes-agent && source ./activate && hermes --help'
```

### 让 Hermes 用这个桌面

关键点：**预置 `DISPLAY` 后 Hermes 就不会另起一套 Xvnc**。`bot_desktop/runtime.py` 的 `_should_auto_start()` 明确在 `env["DISPLAY"]` 非空时返回 False，而 `placement.resolve()` 在 `terminal.backend: local` 时把屏幕定位到 gateway 宿主——在这个场景里就是容器自己。于是只有一份桌面，你和 Hermes 共用，接管时你在 noVNC 里直接看到它在做什么。

```bash
distrobox-enter my-distrobox -- bash -lc '
  export DISPLAY=:90 XAUTHORITY=/tmp/xdesktop/Xauthority
  export DBUS_SESSION_BUS_ADDRESS="$(cat /tmp/xdesktop/dbus-address)"
  cd ~/.hermes/hermes-agent && source ./activate && hermes gateway run'
```

**`DBUS_SESSION_BUS_ADDRESS` 不能省。** 桌面跑在 `dbus-run-session` 的私有会话里，外部进程拿不到那个总线地址，而 AT-SPI 总线（`org.a11y.Bus`）是通过会话总线激活的。缺了它，`cua-driver doctor` 会报 `AT-SPI: accessibility bus not reachable`，`computer_use` 只能做像素级操作，`get_window_state` 拿不到窗口元素树。脚本启动时把地址写到 `/tmp/xdesktop/dbus-address`。

对应地，启动器刻意**不设** `NO_AT_BRIDGE=1` / `GTK_A11Y=none`（Hermes 官方 launcher 会设，那会让 a11y 桥整体关闭），而是设 `GTK_MODULES=gail:atk-bridge` 与 `QT_ACCESSIBILITY=1`。

如果反而想要「Hermes 自己独占一块屏幕」，别预置 `DISPLAY`，改设 `bot_desktop.auto_start: true`，它会自己在 `:20`–`:89` 起一套。代价是多一份约 220 MB。

## 资源实测

在 `my-distrobox`（Arch，XFCE 4.20）上实测：

| 指标 | 数值 |
| ---- | ---- |
| 桌面栈 PSS 合计 | **152.7 MB** |
| 容器 cgroup anon | 104.7 MB |
| 稳态 CPU | ≈ 0（两次采样 tick 无增长） |
| 启动耗时 | 约 5 秒（含约 2 秒等首帧壁纸） |
| Xvnc RSS | 约 85 MB |
| websockify | 约 37 MB |

`podman stats` 显示约 290 MB，其中包含 distrobox 自身常驻进程与 page cache；真实新增占用以上表 PSS 为准。

## 已知问题

- **容器内缺 system dbus**：`xfdesktop` 会报 `Failed to get system bus`。不影响桌面与窗口管理。
- **`Thunar` 注册警告**：`Unable to acquire bus name 'org.xfce.Thunar'`，无影响。
- **容器重启后桌面不会自动恢复**：本方案不注册 shepherd 服务，重启后需再跑一次 `just xdesktop-start`。
- **`NO_AT_BRIDGE` 陷阱**：见上文。设了它 cua-driver 只能拿像素，Hermes 的语义化窗口操作全部失效。
- **仓库里遗留的 `venv/` 会让 `hermes pm doctor` 报 Python 版本不符**：上游 `scripts/_activation.sh` 的 `hermes_bootstrap_python()` 按 `.venv/bin/python` → `venv/bin/python` → `pm store` 的顺序取解释器。遗留一个用旧 Python 建的 `venv/` 会抢在 pm 锁定的 3.14 之前被选中，pm 于是跑在 3.11 上，而 pm 自身要求 `>=3.14,<3.15`，`uv sync` 直接失败：
  ```
  requested interpreter resolved to Python 3.11.15, which is incompatible
  with the project's Python requirement: `==3.14.*`
  ```
  `xdesktop-hermes` 在安装前会检查 `venv/` 与 `.venv/` 的 Python 版本是否与 `.python-version` 一致，不一致就挪到 `/tmp/xdesktop/<dir>.stale.<版本>`，让引导回退到 pm store 里的正确解释器。手动修复等价于：把 `venv/` 移走再跑 `bash setup-hermes.sh --runtime-only`。
  注意 `hermes` 命令本身就在那个环境里——直接 `rm -rf venv` 会让 `hermes` 暂时不可用，必须用 `setup-hermes.sh` 重建。
- **`websockify` 必须用绝对路径启动**：它装在 `~/.local/share/uv/tools/websockify/bin/`，而启动脚本走 `#!/bin/sh`，PATH 里没有那个目录。脚本在启动时用 `readlink -f "$(command -v websockify)"` 固化路径。
- **headless Chromium 截 noVNC 页面是黑的**：canvas 在 headless 下不绘制，但 RFB 帧缓冲本身正常。验证桌面内容请用 RFB 客户端直取帧缓冲，不要用网页截图。
- **启动后有约 2 秒黑屏**：`xfdesktop` 先映射窗口再画壁纸，X 侧没有可靠的「已绘制」信号（`_XROOTPMAP_ID` 恒为 `0x0`），`start` 里用固定 2 秒等待兜住。
- **`/tmp` 共享**：运行态全在 `/tmp/xdesktop/`，宿主重启后自动清空，属预期。

## 排障

```bash
just xdesktop-status my-distrobox

podman exec my-distrobox cat /tmp/xdesktop/xvnc.log
podman exec my-distrobox cat /tmp/xdesktop/session.log
podman exec my-distrobox cat /tmp/xdesktop/novnc.log

# 手动验证 display
podman exec -u 1000 my-distrobox \
  env DISPLAY=:90 XAUTHORITY=/tmp/xdesktop/Xauthority xdpyinfo | head
```
