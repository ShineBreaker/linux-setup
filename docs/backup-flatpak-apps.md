# backup-flatpak-apps.sh — 备份已安装 flatpak 应用/运行时清单

- 源码：`scripts/backup-flatpak-apps.sh`
- 调用方：`just backup-flatpak [dir]`（经 `BACKUP_DIR` 环境变量传目录）

## 用法

```bash
just backup-flatpak            # 备份到 ./backup/
just backup-flatpak /path/dir  # 自定义目录
BACKUP_DIR=./backup BACKUP_FILE=my.txt bash scripts/backup-flatpak-apps.sh
```

## 行为

写出 `$BACKUP_DIR/flatpak-apps-backup-<时间戳>.txt`，内容四段：备份元信息（时间/系统/flatpak 版本）、`flatpak list --app`、`flatpak list --runtime`、可由 restore 脚本消费的「恢复命令」段（`flatpak install <origin> <app>` 每行一条）。

flatpak 不存在时报错退出。时间戳文件名保证多次备份互不覆盖。

## 变更记录

- 2026-09-29：补 `set -euo pipefail`（原本无任何 set 选项）；文件写入合并为单块重定向（内容逐字节不变）。
