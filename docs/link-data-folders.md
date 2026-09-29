# link-data-folders.sh — /data 目录 bind mount 到宿主 $HOME（含 fstab 持久化）

- 源码：`scripts/link-data-folders.sh`
- 调用方：`just link-data-host`；**系统级操作**：修改 `/etc/fstab` 并执行 `sudo mount --bind`

## 行为

1. 备份目录 `~/backup` 就位。
2. 遍历 `/data/*`（`shopt -s dotglob` 含点开头目录；`.local` 单独处理）：目标 `$HOME/<名>` 若已存在，挂载点先 `umount`、符号链接删除、普通目录/文件 `mv` 进 `~/backup`（重名加时间戳），然后 `sudo mount --bind` 并追加 `/etc/fstab` 条目。
3. `/data/.local/share` 的子目录逐个 bind 到 `~/.local/share`（而非整目录覆盖）。
4. 末尾列出当前挂载与备份目录。

## 设计决策与不变量

- **fstab 注入防护**：源/目标路径含空白、`#` 或换行即拒绝写入——换行可注入整行条目，`\ ` 转义对 fstab 无效（fstab 要求 `\040`）。重复添加按 `grep -qF` 字面匹配去重。
- 备份失败跳过该项不中断整体；`umount` 失败同样跳过。
- fstab 硬编码 `/etc/fstab`，无参数可指到别处；测试只能 shim `sudo`/`mount`/`mountpoint`。

## 变更记录

- 2026-09-29：`set -e` 提升为 `set -euo pipefail`；`local x=$(cmd)` 拆行避免吞退出码；删掉 dotglob 下恒死的 `.`/`..` 过滤。
