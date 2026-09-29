# restore-flatpak-apps.sh — 从备份清单恢复 flatpak 应用（交互式）

- 源码：`scripts/restore-flatpak-apps.sh`
- 调用方：`just restore-flatpak [file] [dir]`；**勿在非交互环境调用**（y/N 确认）

## 用法

```bash
just restore-flatpak                 # 自动选 $BACKUP_DIR 下最新备份
just restore-flatpak path/to/backup.txt
```

## 行为

1. 无参数时 `ls -t` 取最新 `flatpak-apps-backup-*.txt`。
2. 显示备份元信息 → 提取「恢复命令」段逐行确认 → y 确认后逐条执行 `flatpak install <origin> <app> --noninteractive`。
3. 单条失败不中断，末尾汇总成功/失败数。

## 设计决策与不变量

- 恢复命令逐行按 shell 词拆分执行（`$cmd` 不加引号，有 shellcheck 豁免）。
- 备份目录不存在 / 无备份文件 / 指定文件不存在均友好报错退出 1。

## 变更记录

- 2026-09-29：补 `set -euo pipefail`；`ls -t` 管道加 `|| true`（pipefail 下无匹配时保住友好报错）；`grep` 备份信息加 `|| true`（外来备份文件缺元信息行不致误杀）。
