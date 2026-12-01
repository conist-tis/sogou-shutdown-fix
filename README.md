# sogou-shutdown-fix
ubuntu下搜狗输入法导致关机缓慢的解决方案

## 中文介绍

当 Linux 搜狗输入法后台进程在注销或关机时未能退出，systemd 可能等待约 90 秒才强制结束它们。本脚本为当前桌面用户安装一个退出清理服务，减少这类等待。它是绕过措施，不修改搜狗程序，也不代表已经修复其内部缺陷；磁盘、驱动或其他服务造成的慢关机不在处理范围内。

### 一键安装

将 `sogou-shutdown-fix.sh` 复制到目标电脑，在**当前桌面用户的终端中**执行：

```bash
bash sogou-shutdown-fix.sh
```

也可明确指定安装动作：

```bash
bash sogou-shutdown-fix.sh install
```

**不要加 `sudo`。** 安装不需要管理员权限，不下载软件，不重启、不注销，也不会立即结束输入法。可重复执行；脚本会更新自己安装的文件。遇到不认识的同名文件会停止，不覆盖。也支持迁移本工具之前那一版手动安装的服务（通过精确文件哈希识别）。

### 工作方式与资源占用

- 登录桌面时只执行一次 `/usr/bin/true`；服务保持 `active (exited)`，没有常驻进程，通常显示 `MainPID=0`。
- 已有的 systemd 用户管理器保存少量状态和依赖信息，没有额外后台轮询，日常额外开销可以忽略。
- 桌面会话的 `graphical-session.target` 停止时触发，例如正常注销、关机或重启。普通锁屏不会触发。手动停止这个服务也会触发。
- 清理脚本只匹配**当前用户**、可执行文件路径完全相同的 `sogoupinyin-watchdog` 和 `sogoupinyin-service`，不按模糊进程名匹配。
- 先发送 `SIGTERM`，等待最多约 5 秒；仍有残留才发送 `SIGKILL`。每个目标使用 pidfd 发送信号，降低 PID 重用导致误操作的风险。
- 不结束 fcitx 本身，不清除词库，不修改全局退出超时，不禁用温控服务。不过强制结束搜狗可能使尚未保存的输入法状态或词库更新来不及写入。

### 适用环境

- Linux，使用 systemd 用户管理器，且当前桌面激活了 `graphical-session.target`。
- `/usr/bin/python3` 为 Python 3.9 或以上，支持 `os.pidfd_open` 和 `signal.pidfd_send_signal`；内核及安全策略允许 pidfd 操作，通常需要 Linux 5.3 或以上。
- 安装了 `systemctl` 和 `systemd-analyze`。
- 搜狗使用以下标准安装路径：

```text
/opt/sogoupinyin/files/bin/sogoupinyin-service
/opt/sogoupinyin/files/bin/sogoupinyin-watchdog
```

方案来源环境是 Ubuntu 22.04、GNOME/X11、搜狗 4.2.1.145。安装与配置检查不等于已经验证每种桌面、发行版或搜狗版本的实际关机行为；不满足检查条件时脚本会停止，不自动修改桌面或安装依赖。每个桌面用户需单独安装。同一用户同时运行多个图形会话时，不建议使用：一个会话退出可能清理该用户其他会话的搜狗进程。

### 检查状态与查看日志

```bash
bash sogou-shutdown-fix.sh status
journalctl --user -u sogou-shutdown-cleanup.service -b --no-pager
journalctl --user -u sogou-shutdown-cleanup.service -b -1 --no-pager
```

`status` 也会预览当前匹配的进程，**不发送信号**。首次安装后还没有退出桌面时，没有清理日志是正常现象；上一轮启动的日志只有在系统保留它们时才能读取。实际效果请在保存工作后，下一次正常关机时观察。

验证记录（2026-12-01，Ubuntu 22.04）：已实际通过本脚本卸载旧版并重新安装，查询确认 `loaded`、`enabled`、`active (exited)` 和 `MainPID=0`，桌面目标依赖及脚本路径正确。还用真实 systemd 的临时目标与专用测试进程验证了相同服务配置和清理逻辑：停止目标后自动清理，普通进程收到 SIGTERM 后退出，忽略 SIGTERM 的进程约 5 秒后被 SIGKILL 结束，服务结果为 `success`。临时单元已删除。该测试未关闭桌面，也未结束实际搜狗进程；完整关机效果仍待正常关机验证。

### 完整卸载

```bash
bash sogou-shutdown-fix.sh uninstall
```

脚本先移除 `ExecStop` 清理动作并刷新配置，再停用服务、删除文件。因此使用此卸载命令不会结束正在运行的输入法。**不要用 `systemctl --user disable --now ...` 替代上述卸载命令**，因为直接停止服务会执行清理动作。

默认安装两个文件及一个由 systemd 管理的启用链接：

```text
~/.config/systemd/user/sogou-shutdown-cleanup.service
~/.config/systemd/user/sogou-shutdown-cleanup.py
~/.config/systemd/user/graphical-session.target.wants/sogou-shutdown-cleanup.service
```

设置了 `XDG_CONFIG_HOME` 时使用该配置目录。卸载删除上述文件和启用链接，已有 journal 日志会按系统原有保留策略处理。

---

## English introduction

When Sogou Input Method's background processes fail to exit during logout or shutdown, systemd may wait roughly 90 seconds before killing them. This script installs a per-user logout cleanup service to reduce that delay. It is a workaround, not a fix for Sogou's internal defect. It does not address delays caused by disks, drivers, or other services.

### One-command installation

Copy `sogou-shutdown-fix.sh` to the other computer and run it **from your desktop terminal as your normal user**:

```bash
bash sogou-shutdown-fix.sh
```

The explicit equivalent is:

```bash
bash sogou-shutdown-fix.sh install
```

**Do not use `sudo`.** No administrator privileges or downloads are required. Installation does not reboot, log you out, or stop the input method. Repeated installation updates files managed by this script. Unrecognized existing files are left untouched. The earlier manually installed version of this tool is also recognized through exact file hashes.

### Behavior and overhead

- At desktop login the unit runs `/usr/bin/true` once, then remains `active (exited)` with no resident process, normally reporting `MainPID=0`.
- The existing systemd user manager retains a small amount of unit metadata. There is no additional polling process; everyday overhead is negligible.
- Cleanup runs when `graphical-session.target` stops, including normal logout, shutdown, and reboot. Ordinary screen locking does not trigger it. Manually stopping this unit also triggers cleanup.
- Only the current user's executables matching the exact standard paths for `sogoupinyin-watchdog` and `sogoupinyin-service` are selected.
- Cleanup sends `SIGTERM`, waits up to approximately five seconds, then sends `SIGKILL` to remaining matching processes. Signals use pidfds to reduce PID-reuse risks.
- It leaves fcitx itself, dictionary files, global stop timeouts, and thermal services unchanged. Forced termination can nevertheless prevent pending input-method state or dictionary updates from being saved.

### Requirements and scope

- Linux with a reachable systemd user manager and an active desktop `graphical-session.target`.
- `/usr/bin/python3` version 3.9+ with `os.pidfd_open` and `signal.pidfd_send_signal`; kernel/security support for pidfd operations, normally Linux 5.3+.
- `systemctl` and `systemd-analyze` installed.
- Sogou installed at `/opt/sogoupinyin/files/bin/sogoupinyin-service` and `/opt/sogoupinyin/files/bin/sogoupinyin-watchdog`.

The original environment was Ubuntu 22.04, GNOME/X11, and Sogou 4.2.1.145. Installation and configuration checks do not establish shutdown behavior on every desktop, distribution, or Sogou version. Unsupported configurations fail preflight; the script does not install dependencies or reconfigure the desktop. Install separately for each desktop user. Avoid using it with multiple simultaneous graphical sessions under the same user: ending one session can stop that user's Sogou processes in another session.

### Status and logs

```bash
bash sogou-shutdown-fix.sh status
journalctl --user -u sogou-shutdown-cleanup.service -b --no-pager
journalctl --user -u sogou-shutdown-cleanup.service -b -1 --no-pager
```

Status also previews matching processes without sending signals. No cleanup log is expected until the desktop session ends. Previous-boot logs are available only if the system retained them. Save your work and observe the next normal shutdown to verify the effect.

Validation record (2026-12-01, Ubuntu 22.04): the script successfully removed the earlier unit and installed the packaged version. Real systemd queries confirmed `loaded`, `enabled`, `active (exited)`, `MainPID=0`, the desktop-target relationship, and the helper path. A temporary target and dedicated test processes exercised the same service configuration and cleanup logic under real systemd: stopping the target triggered cleanup; the normal process exited on SIGTERM, while the process ignoring SIGTERM was killed approximately five seconds later. The service reported `success`; temporary units were removed. The test did not end the desktop session or stop actual Sogou processes. Full shutdown behavior still requires verification during a normal shutdown.

### Safe removal

```bash
bash sogou-shutdown-fix.sh uninstall
```

Uninstall clears `ExecStop` and reloads the configuration before disabling and removing the service, so running input-method processes are not stopped. Do not substitute `systemctl --user disable --now ...`: stopping the original unit directly executes cleanup.

The default installation adds:

```text
~/.config/systemd/user/sogou-shutdown-cleanup.service
~/.config/systemd/user/sogou-shutdown-cleanup.py
~/.config/systemd/user/graphical-session.target.wants/sogou-shutdown-cleanup.service
```

`XDG_CONFIG_HOME` is respected when set. Uninstall removes these files and the enablement link. Existing journal entries follow the system's normal retention policy.
