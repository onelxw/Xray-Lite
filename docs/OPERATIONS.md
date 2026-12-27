# 运维、安全与发布

## 管理边界

| 位置 | 内容及权限 |
|---|---|
| `/usr/local/bin/xray` | 官方核心，仍可直接运行 `xray version`、`xray uuid`、`xray x25519`、`xray api` 和 `xray run` |
| `/etc/systemd/system/xray.service` | 受管单元。专用 xray 账户，能力限制为低端口绑定，禁用提权，系统目录只读 |
| `/usr/local/etc/xray/config.json` | 由管理数据生成。root:xray 0640，上级目录 0750。服务账户可读，不可写 |
| `/etc/xray-lite/state.json` | 唯一管理数据源，root:root 0600。schema 1，包含 stats、nodes 和 users |
| `/etc/xray-lite/` | 0700。含归属标记、服务账户 UID、受管文件摘要、上一核心版本、待迁移方案与事务恢复目录 |
| `/etc/xray-lite/backups/` | 手动和自动备份，目录 0700、文件 0600 |
| `/usr/local/share/xray-lite/` | 本地执行的版本化脚本，`current` 原子切换。旧模块保留到卸载，不含业务凭据 |
| `/usr/local/bin/xl`、`/usr/local/bin/xray-lite` | 指向当前管理入口的软链接，不替换官方命令 |

受管文件的 SHA-256 用于检测与上次提交不一致的外部写入。它无法防范拥有 root 权限的攻击者。操作系统、安装源码、配置与备份来源、本地 root 环境均需可信。SSH 会话录制、终端回滚缓冲和手动重定向仍可能保留你主动查看的链接。

## 提交与故障处理

1. 在管理目录上使用 `flock`。写操作互斥，菜单停留时不持锁。实时查看会在采样间隙释放读锁。
2. 只修改 0700 临时目录中的副本。jq 拒绝额外字段、异常类型、重复用户、UUID、端口及不允许的协议。独立检查密钥、地址和路径。
3. 从明确的白名单字段渲染运行配置，调用官方 `xray run -test -config`。错误详情可能包含私钥，因此管理器只显示验证结果。运行配置相同时不重启。管理数据也相同时不重复备份。
4. 写入前保留旧状态和事务快照。同一目标目录内原子替换每个文件。运行配置变化时重启已经运行的核心，检查 systemd 主 PID、可执行文件、入站端口、回环统计端口和查询响应。没有假定热重载有效。
5. 失败或中断触发恢复。回滚后再次验证运行状态。核心切换期间保留原二进制用于故障恢复，普通配置备份不含核心。硬断电时多个文件并非单次原子写入，若发现 `recovery`，下次写命令优先恢复再退出。检查结果以后再重新运行原操作。

遇到中断时可以执行 `sudo xl install`。如果安装只进行到一半，尚无受管命令，则用原始可信目录中的 `sudo bash install.sh`。如果恢复材料异常、磁盘已满或文件被外部改动，先检查文件、磁盘和服务归属，保留恢复目录，切勿盲目删除锁、摘要或私钥。

```bash
sudo xl check
sudo systemctl status xray.service --no-pager
sudo journalctl -u xray.service -n 80 --no-pager
sudo ss -Hltnp
```

这些信息可能包含 IP。公开前先脱敏。管理器不记录私钥、UUID 和分享链接，关闭访问日志，使用 journal 接收核心告警。脚本不在每次启动时访问网络。下载、显式公网 IP 查询、添加或验证目标以及第一次安装依赖需要相应联网条件。

## 官方核心的获取

依次获取 [稳定标签及资产元数据](https://api.github.com/repos/XTLS/Xray-core/releases/latest)、官方发布 ZIP 和 [固定提交的 Xray-install](https://github.com/XTLS/Xray-install/tree/9d3ad49a3294d4c1d042f1fb6a16360b4d1befd1)。使用 HTTPS 校验证书，限制重定向协议。资产优先使用 GitHub 元数据中的 SHA-256，缺失时尝试发布包的 `.dgst`。安装器另有内置 SHA-256。摘要与发布文件同一信任来源，无法替代独立的签名核验。

先从 ZIP 取出候选核心，校验其版本、参数和配置。然后执行未修改的官方安装器，使用本地已验证的 ZIP，关闭地理数据、文件日志和服务单元更新。首次安装前已创建带 `ConditionPathExists` 的专用单元，避免安装器在运行配置准备好之前启动监听。升级时控制实际重启时机。主机必须允许从管理目录执行候选二进制，若 `/etc` 挂载为 `noexec` 将无法通过该步。下载失败时检查网络、GitHub 限流、CA 和主机时间，不要跳过证书检查。

在受管部署中使用 `xl update`、`xl rollback`。自行从外部重装核心可能改变单元、二进制摘要和权限，管理器将停止操作，避免覆盖他人数据。版本回退并不保证跨版本配置兼容，候选版本必须通过官方配置测试。

## 仓库维护

1. 管理仓库独立于官方核心。在 `release.sh` 中维护 `XL_REPO` 和 `XL_VERSION`。发布前对照上游复核安装器提交与 LF 字节内容 SHA-256，两者应同时更新。最终定稿后在仓库根目录运行 `bash tools/build-get.sh`，将生成的 `get.sh` 一并提交，更新 README 中的版本化命令。不要改动已经发布的标签。
2. 在隔离环境运行 [测试](TESTING.md)，重点复测 `x25519` 输出、配置格式、统计 JSON、用户计数、服务权限和故障回滚。旧版模板与当前稳定版字段可能不同。
3. 只提交本目录中的源码和文档。不要上传测试密钥、真实 JSON、日志、缓存或配置备份。保留 LF 换行。制作 `v主.次.补丁` 标签，为 GitHub 标签归档另行提供可信校验值。
4. 在 VPS 上可执行 `xl update-script /root/新版本`。仓库已配置后可执行 `xl update-script v1.0.1 可信SHA256`。远端按标签下载，校验后仅提取白名单内的文件。脚本升级会执行所选代码，请先审核来源。出现兼容问题可从可信的上一个源码目录重新执行本地更新。
5. 普通更新不改变数据模式，不自动迁移未知 schema。未来发生破坏性模式变化时需要单独编写、测试转换程序并先备份。

## 参考范围

核对了 [Xray-core 稳定版](https://github.com/XTLS/Xray-core/tree/v26.12.22)、[安装器](https://github.com/XTLS/Xray-install)、[示例](https://github.com/XTLS/Xray-examples)、[中文文档](https://xtls.github.io/) 和 [分享规范](https://github.com/XTLS/Xray-core/discussions/716)。本次读取的各仓库 HEAD 短哈希依次为 `c2a7926`、`9d3ad49`、`167cded`、`143d64f`。实际字段以稳定版源码及官方二进制验证为准。例如入站使用 `settings.users`，验收客户端使用扁平的 `settings`。

交互流程参考 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent/tree/a32c6fc) 的账号与协议选择、[无域名流程](https://www.v2ray-agent.com/archives/1708584312877)、[REALITY 教程](https://www.v2ray-agent.com/archives/1680104902581) 和 [233boy/Xray](https://github.com/233boy/Xray/tree/66e0422) 的快捷入口。项目代码独立编写，未分发参考项目脚本、官方核心或第三方数据文件。上游各自的许可证继续适用。
