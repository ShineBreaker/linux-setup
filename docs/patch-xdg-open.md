# patch-xdg-open.sh — 修补 distrobox 生成的容器内 xdg-open 包装

- 源码：`scripts/patch-xdg-open.sh`
- 调用方：`just patch-xdg-open [name]`（默认 `my-distrobox`）；容器重建/镜像更新会重写 xdg-open，需重跑

## 背景（实测钉死的根因）

容器内 App 点链接 → 容器内 `xdg-open` → 经 `host-spawn` 转发到宿主 `xdg-open`。但 distrobox 的 xdg-open 包装只重映射 `XDG_RUNTIME_DIR`/`DBUS_SESSION_BUS_ADDRESS`，漏了 `DISPLAY`/`WAYLAND_DISPLAY`：

1. 容器本身无 X/Wayland server，`DISPLAY` 为空；`host-spawn` 默认只透传 `TERM`（`-env` 白名单）→ 宿主收到空 DISPLAY → `no DISPLAY`。
2. `host-spawn` 对 `WAYLAND_DISPLAY` 有硬编码的 `/run/host` 路径重写（任何值都拼成 `/run/host/<path>`），而宿主无 `/run/host` → Wayland socket 连不上。
3. 脚本前段把 `XDG_RUNTIME_DIR` 设成 `/run/host/run/user/1000`，Gecko 用它拼 wayland socket → 同样失败。

## 修复

不放 DISPLAY/WAYLAND_DISPLAY 进 `-env` 白名单，而是让转发过去的*命令本身*在宿主侧硬编码：

```bash
host-spawn ... sh -c 'WAYLAND_DISPLAY=/run/user/1000/wayland-1 DISPLAY=:0 xdg-open "$@"' sh "$@"
```

- 命令字符串内的赋值不被 host-spawn 路径重写，宿主拿到真实 `wayland-1`。
- `WAYLAND_DISPLAY` 用绝对路径，不依赖被改坏的 `XDG_RUNTIME_DIR`。
- `DISPLAY=:0` 作为 XWayland fallback。
- `-env` 白名单保留 `TERM,DBUS_SESSION_BUS_ADDRESS,XDG_RUNTIME_DIR`（这两条重映射是对的）。

实现：python heredoc 经 `distrobox-enter -nw <name> -- sudo python3 -` 在容器内对 `/usr/local/bin/xdg-open` 做整行重写（命中 `host-spawn` + `${host_command}` 的行；`--no-pty` 与 plain 两种形态各一份模板）。幂等——每次重写为标准形态，重复运行安全。

## 宿主依赖

`HOST_WAYLAND`/`HOST_DISPLAY` 硬编码为 `/run/user/1000/wayland-1` 与 `:0`；宿主显示配置变更时改脚本内这两个变量。

## 变更记录

- 2026-09-29：头部背景注释整体外移到本文件（脚本体逐字节不变）。
