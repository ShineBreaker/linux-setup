# justfile — Distrobox 容器管理与系统任务入口

- 源码：`justfile`（仓库根，`just --list` 列出全部 recipe）
- 调用方：用户手动 `just <recipe>`；各 recipe 由 `[group()]` 分入 distrobox / flatpak / system 三组

## 全局变量

| 变量 | 值 | 用途 |
| ---- | -- | ---- |
| `arch_image` / `fedora_image` / `davinci_image` | 三个容器镜像 | `create-*`/`init-*` 分发 |
| `env_dir` | `justfile_directory() / "files"` | `setup-env` 读取 env 模板 |
| `common_volumes` | `/data:/data` | 所有容器共享 `/data` |
| `container_home_base` | `/var/lib/distrobox-homes` | 容器独立 home 根 |
| `data_folders` | 九个非隐藏目录名 | `link-data` 软链清单 |

## distrobox 组

### 创建与初始化

`_create name image [devices]`（内部）：建 `/var/lib/distrobox-homes/<name>` → `distrobox create` 带 `--init-hooks`，在容器初始化时 `umount -l $HOME` 掉 distrobox 强挂的宿主 home、再 bind mount 独立目录——**容器内完全无法访问宿主 home**，这是本仓库的隔离模型核心。

`create-arch` / `create-fedora` / `create-davinci`：换镜像的薄封装。`create-ai`：Fedora 镜像 + `--device=/dev/dri --device=/dev/accel` 透传，设备缺失仅警告不阻止。

`_init` / `init-arch` / `init-fedora` / `init-davinci` / `init-ai`：`_create` → `setup-env` → `patch-xdg-open` → `link-data` → `register-scheme-handlers` 五步链；init-ai 用 `create-ai` 换 `_create`。

### setup-env name env

读 `files/<env>`（`KEY=VALUE` 导出、`KEY=` 空值 unset、`#` 注释），生成两份注入脚本经 `distrobox-enter ... -- sudo tee` 写入容器 `/etc/profile.d/distrobox-env.sh` 与 `/etc/fish/conf.d/distrobox-env.fish`。

**fish 侧 PATH 陷阱**：env 文件把 PATH 重写为容器标准 FHS（清 Guix 泄漏），但 `set -gx PATH` 会覆盖 fish 从 `fish_user_paths` 前置的成果，所以生成脚本在 PATH 之后调用 `__fish_reconstruct_path` 重建。

**GCC 15 `#include_next <stdlib.h>` 坑**：env 文件把 `CPLUS_INCLUDE_PATH`/`C_INCLUDE_PATH`/`CXXFLAGS` 清为空值，但 distrobox 只保证 login shell 走 profile.d——non-login shell 仍有泄漏风险（AGENTS.md 注意事项同源）。

### patch-xdg-open name

调 `scripts/patch-xdg-open.sh`；容器重建/镜像更新会重写 xdg-open 冲掉补丁，需重跑。

### register-scheme-handlers name [force]

把容器内带 `x-scheme-handler/*` 的 desktop entry 同步到宿主（浏览器跳 `zcode://callback` 回容器内 ZCode 即靠此）：

1. 写 `<container>-<basename>.desktop`，Exec 加 `distrobox-enter` 前缀（先 `rm -f` 再重写，防陈旧）。
2. 修补宿主同名孤儿 `.desktop`：其 Exec 在宿主不存在时替换为上一步生成的 Exec（已是 distrobox-enter 形式的保留）。
3. 重写 `~/.local/share/applications/defaults.list` 的 `x-scheme-handler/` 行（glib fallback，避开 home-manager 只读 `mimeapps.list`）；mimeapps.list 可写且非软链时同步一份。
4. `update-desktop-database` 刷新缓存。

边界：仅当容器内 Exec 路径实际存在时注册（防覆盖宿主可用 handler）。**注意：`force` 参数当前未被实现引用**——重复运行本来就是幂等覆盖语义，参数保留仅为签名兼容。

### wrap-appimage path [name] [force]

给裸 AppImage 生成 `~/.local/share/applications/<Name>.desktop`（Exec 加 `distrobox-enter` 前缀）：已存在则备份 `.bak` 后原地改 Exec；已是 distrobox-enter 且非 force 则跳过；宿主有大小写不敏感同名 entry 时复用文件名。Name 推断：去 `-linux-x86_64`/`-x86_64` 架构 → 去 `-1.2.3` 版本号 → 兜底取第一个 `-` 前段。会尝试从容器内同路径 entry 继承 `MimeType`（保住 scheme 注册）。

与 `register-scheme-handlers` 互补：后者从容器同步 scheme 注册，本 recipe 只建启动入口。

### enter / enter-root / rm / stop / upgrade / verify-ai / link-data / list

薄封装。`upgrade` 按 `which pacman`/`which dnf` 探测分发包管理器。

## flatpak 组

`backup-flatpak [dir]` / `restore-flatpak [file] [dir]`：经环境变量 `BACKUP_DIR` 转发到 `scripts/` 下对应脚本（各自有文档）。

## system 组

- `link-data-host`：跑 `scripts/link-data-folders.sh`（改 `/etc/fstab` + `sudo mount --bind`，系统级）。
- `subvol-setup distro [path]`：必须 `cd scripts` 再执行——脚本内用 `../` 相对路径（`../../../source/information.scm`、输出 `../mount-all.sh`）。
- `mount-all device`：`sudo bash mount-all.sh <device>`（脚本由 subvol-setup 生成）。

## 架构与设计决策

### 容器隔离模型

容器不共享宿主 `$HOME`：`init-hooks` 先 umount distrobox 强制挂载的宿主 home，再 bind mount `/var/lib/distrobox-homes/<name>` 作容器 home。`/data` 经 `--volume` 共享给所有容器，`link-data` 在容器内建 `/data/*` → `$HOME/*` 软链；`setup-env` 给每个容器注入 bash `/etc/profile.d/` + fish `/etc/fish/conf.d/` 双版本环境修正。

### 环境变量文件（files/env-*）

宿主（Guix）的 PATH 等变量会污染容器环境，env 文件把路径重写为容器内标准 FHS 路径并清空 Guix/Nix 特有变量。格式：`KEY=VALUE` 为 export，`KEY=`（空值）为 unset，`#` 为注释。Arch/Fedora 差异：lib 路径前缀分别为 `/usr/lib` 和 `/usr/lib64`；Arch 的 perl/git 另有额外路径。

### just --list 的 doc 面

recipe 上方连续注释块的**最后一行**就是 `just --list` 显示的描述行——改注释块时注意保留这一行的语义。

## 变更记录

- 2026-09-29：注释压缩外移到本文件（行为不变）；`register-scheme-handlers`、`wrap-appimage` 的 `--list` 描述行从残留的用法示例改为正式一句话描述。
