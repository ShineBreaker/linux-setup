# Hermes 容器桌面（hermes-desktop.sh）

在 Distrobox 容器里跑一套精简 XFCE，通过 TigerVNC 的 `Xvnc` 同时提供给 Hermes（Bot Screen / `computer_use`）和普通 VNC 客户端。

## 背景

Hermes 的 Bot Screen 与 `computer_use` 在 Linux 上要求一个 X11 桌面，官方推荐 XFCE。宿主是 Guix System + niri（Wayland），把 XFCE 塞进宿主声明式配置既污染系统、又得为 VNC 额外开洞，所以桌面放在已有的 Distrobox 容器里。

选容器而不是虚拟机的理由（官方与实测数据）：

| 方案 | 桌面常驻内存 | 额外常数开销 | 备注 |
| ---- | ------------ | ------------ | ---- |
| 本方案：容器 + Xvnc + 精简 XFCE | **PSS 约 153 MB** | 容器本身约 2 MB | 共享内核，无虚拟化开销 |
| KVM 虚拟机 + XFCE | 同上 | guest 内核 + init + QEMU 约 300–400 MB | 还需 `/dev/kvm` 与显示链路 |

Hermes 官方用的也是同一套：`tigervnc-standalone-server` + 5 个 XFCE 组件，直接用 `Xvnc` 的独立 display，不跑完整桌面会话。

## 为什么不用 `xfce4-session`

Hermes 官方启动器刻意分组件启动（`xfsettingsd → xfwm4 → xfdesktop → xfce4-panel`），原因：

- `xfce4-session` 期待一个 logind session scope，容器里没有；
- 完整 `xfce4` 元包会拉进 screensaver / power-manager / polkit agent，在没有密码的 headless 桌面里会锁屏或弹空对话框。

本脚本沿用同样的拆分方式。

## 架构

```
宿主 Guix + niri
└── my-distrobox（Arch；host network/pid/ipc，/tmp 与 /run/user/1000 共享）
    ├── Xvnc :90
    │   ├── unix socket /tmp/hermes-desktop/rfb.sock  ← Hermes
    │   └── TCP 127.0.0.1:5977                        ← VNC 客户端
    └── dbus-run-session
        ├── xfsettingsd
        ├── xfwm4
        ├── xfdesktop
        └── xfce4-panel
```

display 号默认 `:90`，避开 Hermes `bot_desktop` 自用的 `:20`–`:89` 段。

## 前置条件

- 用 `just create-arch <name>` 创建的 Distrobox 容器（`_create` 默认带独立 home 与 host 网络相关的 distrobox 参数）
- 容器需保持 `network=host`、`pid=host`，这样 X socket 与 dbus 才能被宿主直接访问

## 使用

```bash
# 1. 安装显示栈（首次或容器重建后，幂等）
just hermes-desktop-setup my-distrobox

# 2. 启动桌面
just hermes-desktop-start my-distrobox

# 3. 查看状态
just hermes-desktop-status my-distrobox

# 4. 停止
just hermes-desktop-stop my-distrobox
```

启动约 3 秒。停止会杀掉整套 Xvnc + XFCE 进程组；容器本身保持运行。

## 直接连接桌面（VNC）

桌面启动后监听 `127.0.0.1:5977`，无密码（仅绑定回环地址）。

宿主还没有 VNC 客户端时先装一个：

```bash
guix install tigervnc-client   # 提供 vncviewer，轻量
# 或
guix install remmina           # 完整 GUI 客户端
```

连接：

```bash
vncviewer 127.0.0.1:5977
# 或
remmina -c vnc://127.0.0.1:5977
```

`just hermes-desktop-vnc my-distrobox` 会打印当前连接信息。

从其它机器访问时不要直接暴露端口，走 SSH 隧道：

```bash
ssh -L 5977:127.0.0.1:5977 <user>@<host>
```

## 接入 Hermes

### 方式一：ssh backend（推荐，Bot Screen 面板完整可用）

Hermes 的屏幕位置跟随 `terminal.backend`：`local` 时屏幕在 gateway 宿主，`ssh` 时屏幕在 SSH 主机。把容器当 SSH 主机即可复用本桌面环境。

```bash
just hermes-desktop-ssh my-distrobox   # 容器内起 sshd（端口 2222），并打印后续步骤
```

脚本会处理 sshd 配置；**SSH 密钥必须你手动配**（脚本不碰 `~/.ssh`）：

```bash
ssh-copy-id -p 2222 -i ~/.ssh/<你的公钥>.pub brokenshine@127.0.0.1
```

然后在 `~/.local/share/hermes/config.yaml` 写：

```yaml
terminal:
  backend: ssh
  cwd: /home/brokenshine
  ssh_host: 127.0.0.1
  ssh_port: 2222
  ssh_user: brokenshine
  ssh_key: ~/.ssh/<你的私钥>
```

验证：

```bash
ssh -p 2222 brokenshine@127.0.0.1 'echo ok; command -v Xvnc'
```

`computer_use` 还需要容器内有 `cua-driver`：

```bash
just hermes-desktop-cua my-distrobox
```

### 方式二：DISPLAY 注入（只给宿主 Hermes 用，无 Screen 面板）

不配置 ssh backend 时，也可以让 gateway 进程直接使用本桌面：

```bash
DISPLAY=:90 XAUTHORITY=/tmp/hermes-desktop/Xauthority hermes gateway run
```

仅适用于 `computer_use` 的像素级操作；Bot Screen 面板不可用，且 AT-SPI 跨容器有不确定性。

## 资源实测

在 `my-distrobox`（Arch，XFCE 4.20）上实测：

| 指标 | 数值 |
| ---- | ---- |
| 桌面栈 PSS 合计 | **152.7 MB** |
| 容器 cgroup anon | 104.7 MB |
| 稳态 CPU | ≈ 0（两次采样 tick 无增长） |
| 启动耗时 | 约 3 秒 |
| Xvnc RSS | 约 85 MB |
| xfwm4 / panel / desktop / settings | 约 72 / 74 / 85 / 58 MB（RSS，含共享库重复计数） |

`podman stats` 显示约 290 MB，其中包含 distrobox 自身常驻进程与 page cache；真实新增占用以上表 PSS 为准。

## 已知问题

- **容器内缺 system dbus**：`xfdesktop` 启动时会报 `Failed to get system bus`。不影响桌面与窗口管理，只是部分系统级集成（如挂载通知）不可用。需要时可在容器内起 `dbus-daemon --system`。
- **Thunar 注册警告**：`Unable to acquire bus name 'org.xfce.Thunar'`，无影响。
- **容器重启后桌面不会自动恢复**：本脚本不注册 shepherd 服务，重启后需再跑一次 `just hermes-desktop-start`。
- **SSH 密钥**：脚本刻意不读取 `~/.ssh`，`ssh-copy-id` 那一步留给用户。
- **`/tmp` 共享**：运行态全在 `/tmp/hermes-desktop/`，宿主重启后自动清空，属预期。

## 排障

```bash
# 桌面进程与 WM 是否正常
just hermes-desktop-status my-distrobox

# Xvnc 日志
podman exec my-distrobox cat /tmp/hermes-desktop/xvnc.log

# 桌面会话日志
podman exec my-distrobox cat /tmp/hermes-desktop/session.log

# 手动验证 display
podman exec -u 1000 my-distrobox \
  env DISPLAY=:90 XAUTHORITY=/tmp/hermes-desktop/Xauthority xdpyinfo | head
```
