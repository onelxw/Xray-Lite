# Xray-Lite

在 Debian 或 Ubuntu VPS 上用中文菜单管理官方 Xray-core。首次安装执行 `sudo bash install.sh`，日常管理执行 `sudo xl`。本项目独立维护管理脚本，核心和安装器均来自 XTLS。没有 Web 面板、数据库、订阅服务、轮询守护进程或定时任务。

**适用范围**　Debian 12 / 13、Ubuntu 22.04 / 24.04，amd64 或 arm64，systemd。实际验收环境是 Debian 12 amd64。请先看 [实测记录和未验证事项](docs/TESTING.md)。若已有 3x-ui，先读 [迁移指南](docs/MIGRATION.md)，请勿直接覆盖现有服务。

## 一键安装 v1.0.0

在 VPS 的 Bash 终端中执行。需要 curl、CA 证书、tar 和 sha256sum。普通用户会在安装时调用 sudo，root 可以直接运行。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/onelxw/Xray-Lite/v1.0.0/get.sh)
```

**已有 3x-ui 时，请改用下方迁移命令**。它只准备并检查迁移方案。等你自行释放冲突端口后，执行 `sudo xl apply` 正式切换。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/onelxw/Xray-Lite/v1.0.0/get.sh) --import
```

入口从 [v1.0.0](https://github.com/onelxw/Xray-Lite/releases/tag/v1.0.0) 下载源码，在临时目录中逐个核对运行文件的 SHA-256。请只执行可信来源的命令。安装后输入 `sudo xl` 进入菜单。

## 本地安装

把整个目录或发布包传到 VPS。建议放在 root 独占的目录中，检查脚本来源后再运行。只下载 `install.sh` 无法单独安装。

```bash
# 已解压源码时，从源码根目录执行
sudo bash install.sh
# 或直接进入快速安装
sudo bash install.sh --quick
# 高级模式可以指定稳定标签
sudo bash install.sh --advanced --version v26.12.22
```

上面三条任选一条。安装器会检查系统、权限、服务归属和端口。缺少依赖时使用 apt 更新索引并安装缺少的包。需要 Bash、systemd、coreutils、jq、curl、ca-certificates、OpenSSL、unzip、util-linux、iproute2 和常规 Debian 命令。二维码可选用 `qrencode`。无需 Docker、Python、Node.js、域名证书或反向代理。

1. 选择快速安装，回车默认选 Vision。单协议默认 TCP 443，双协议分别使用 TCP 443 和 8443。冲突时改选空闲端口，脚本不会停止其他服务。
2. 填客户端能到达的 IP 或域名。回车接受 `auto4` 会请求 `api64.ipify.org`，失败时尝试 `icanhazip.com`，对方可见出口 IP。可改填 `auto6`，或直接手填跳过外部查询。自动结果仍需确认。
3. 选择 REALITY 目标或输入 `域名:端口`。仅连接指定目标，对每个 SNI 验证证书、TLS 1.3 和 ALPN h2。选择稳定、可达、非跳转用途的站点。检查不保证长期可用，也不会自动搜索替代目标。
4. 确认节点名和默认用户 `myself`。双协议时分别确认两组节点参数。出现服务和端口验证成功提示后，再执行下列命令。

```bash
sudo xl status
sudo xl check
sudo xl link myself
```

将对应的 `vless://` 链接复制到支持相应协议的客户端，例如新版 v2rayN 或 v2rayNG。**链接和二维码等同登录凭据**。请只在私密终端查看，不要把输出放入工单、聊天记录、安装日志或公开仓库。

自行核对入站端口在 UFW、安全组、IPv6 规则和 Realm 白名单中的可达性。脚本不会操作这些规则，不会修改 SSH、DNS、网络内核参数或系统时区。只使用中转时，保留对中转源 IP 的限制。**不要开放 Stats API 端口。**

若二次执行安装，脚本检查现有部署。增加第二协议请使用 `xl node add`。独立存在的 Xray 二进制、服务、配置目录或身份不明的系统账户会阻止正式安装。

## 协议和自动参数

| 项目 | Vision | XHTTP |
|---|---|---|
| 服务端 | VLESS、RAW、REALITY | VLESS、XHTTP、REALITY |
| 分享链接 | `type=tcp`、`flow=xtls-rprx-vision` | `type=xhttp`、编码的 `path` 和 `mode`，省略 flow |
| 默认传输参数 | Vision 流控 | 随机 `/` 加 16 位十六进制，模式 `auto` |
| 内部标签 | `xl-vision` | `xl-xhttp` |

每种协议至多一个独立入站，同一进程内可分别启停和删除。XHTTP 支持 `auto`、`packet-up`、`stream-up` 和 `stream-one`，需要客户端也支持。默认指纹 `chrome`，高级安装中可选其他预设。直接使用 DNS 名作为连接地址无需为它申请证书。

| 配置 | 用途 |
|---|---|
| Address | 客户端实际连接地址，仅进链接。IPv6 在链接中加方括号 |
| Listen | 服务端监听 `[::]`，依赖 Linux 双栈能力，实测可接收 IPv4 和 IPv6 |
| Target | REALITY 握手目标，省略端口时补 443 |
| Server Names | 服务端允许的域名列表，高级模式以英文逗号分隔 |
| SNI | 分享给客户端的域名，必须在允许列表中，默认取目标主机名 |

每个新入站独立调用 `xray x25519`。兼容 `PrivateKey`、`PublicKey` 与 `Password (PublicKey)` 等输出，使用 OpenSSL 的标准 X25519 接口经管道推导并核验对应公钥。客户端使用 `pbk`。Short ID 来自 `openssl rand -hex 8`，同一入站的用户共用。每名用户调用 `xray uuid` 生成身份。只在新建或明确要求轮换时生成凭据。更改端口、地址、SNI、Path、Mode、UUID、密钥或 Short ID 时注意同步客户端。

## 管理命令

以下命令按 root 登录书写，其他账户在前面加 `sudo`。不带参数进入中文菜单。`0` 返回，Ctrl+C 终止，设置 `NO_COLOR=1` 关闭着色。主菜单不检查远端版本。

| 操作 | 命令 |
|---|---|
| 帮助、版本与状态 | `xl help` · `xl version` · `xl status` |
| 安装或迁移 | `xl install` · `xl install --import` · `xl apply` |
| 节点 | `xl node list` · `xl node add xhttp` · `xl node edit vision` · `xl node remove xhttp` |
| 启停单个入站 | `xl node enable vision` · `xl node disable xhttp` |
| 目标、密钥、Short ID | `xl reality check` · `xl reality rotate-key vision` · `xl reality rotate-sid xhttp` |
| 用户 | `xl user list` · `xl user show myself` · `xl user add friend` · `xl user edit friend` · `xl user remove friend` |
| 暂停与恢复 | `xl user disable friend` · `xl user enable friend` |
| 链接 | `xl link` · `xl link myself` · `xl link --protocol xhttp` · `xl link friend --qr` |
| 服务 | `xl start` · `xl stop` · `xl restart` · `xl autostart enable` · `xl autostart disable` |
| 检查、日志 | `xl check` · `xl log`，日志来自 journalctl 最近 80 条 |
| 备份 | `xl backup` · `xl backup list` · `xl restore` |
| 核心 | `xl latest` · `xl update` · `xl update v26.12.22` · `xl rollback` · `xl rollback v26.11.9` |
| 脚本 | `xl update-script /root/新版源码目录` |
| 卸载 | `xl uninstall` |

### 两人共用一个入站

```bash
xl user add friend                      # UUID 提示直接回车即可自动生成
xl user edit friend access xhttp        # 选 2，仅关闭此人的 XHTTP
xl user edit friend separate vision     # 可选，为 Vision 设置独立 UUID
xl user edit friend shared vision       # 可选，恢复跟随共享 UUID
xl user edit friend uuid                # 只修改共享 UUID，不覆盖独立 UUID
xl user edit friend name                # 改名，不换身份
```

每名用户默认获准使用两种协议，追加新入站时会沿用已保存的授权。不同用户不能重复使用 UUID，包括已禁用用户。用户内部标识在改名后保持不变。禁用保留凭据，删除后若无备份，需要重新给用户分发链接。改名等只涉及管理信息的操作不会重启 Xray。运行配置改变时，在线服务会重启并短暂断开，原本已停止的服务维持停止。

### 原生流量统计

```bash
xl traffic
xl traffic myself
xl traffic --protocol vision
xl traffic --user live          # 名称与保留命令冲突时
xl traffic live                 # Ctrl+C 退出
xl traffic reset myself         # 确认后仅重置指定用户
xl traffic reset                # 确认后重置全部当前用户
xl traffic disable
xl traffic enable
```

仅打开 `127.0.0.1` 上的 `StatsService`。启用 `stats` 和级别 0 的上下行计数。每条授权使用 `内部标识-协议` 作为 email。取 `user>>>标识>>>traffic>>>uplink` 和 `downlink`，普通查看只读，按用户或协议汇总。未注册的计数器在有效响应中按零显示，接口失败会报错。重置先取完整名称，再逐项调用 `api stats -reset`，并发传输期间多项清零不具备原子性。实时速率按单调时间差计算，检测到计数下降或进程切换时舍弃该轮。两次采样之间清零后又超过原值的情况无法凭这两个样本辨识。

**统计只覆盖核心当前运行周期。手动重置后从零开始，重启 Xray、需要重启的配置修改、升级核心、重启服务器都可能清零。** 不持久化历史流量，结果与 VPS 提供商的计费流量口径不同。回环 API 没有用户级鉴权，本机其他进程可能读取或重置计数。不要在多租户主机上假定回环端口是私密的。

## 本地备份和恢复

```bash
xl backup
xl backup list
xl restore                            # 按编号选择
xl restore /root/transfer.json        # 恢复已安全传入的备份
```

`/etc/xray-lite/backups/` 中每份 JSON 都包含恢复节点所需的全部管理数据，包括私钥，未加密。目录权限 0700，文件归 root 且权限 0600。修改和恢复前自动留存旧数据。没有自动清理、定时任务或外部上传。请自行管理留存和加密离机副本。备份不含程序、内存统计、日志和系统设置。

在新主机上，先通过可信渠道传入完整项目和备份，再运行以下命令。脚本会安装核心、校验并启动。若连接地址有变，更新 DNS 或通过节点编辑修改 Address。

```bash
sudo install -m 600 -o root -g root ./transfer.json /root/xl-restore.json
sudo bash install.sh restore /root/xl-restore.json
sudo xl check
```

## 升级、维护与卸载

核心更新和版本回退需要能访问 GitHub。回退默认使用上一个版本号并重新下载对应发布包。更新前先让候选核心测试现有运行配置，再用官方安装器切换。保留配置和凭据。管理器单独升级，选择可信本地源码目录或已配置的仓库标签及校验值。请勿在本项目外手工替换受管二进制、单元或运行配置，检测到内容变化会拒绝继续管理。

`xl uninstall` 有三个选项。① 仅移除管理器，Xray 和配置继续工作。② 同时移除核心、受管服务及可重新生成的运行配置，保留管理数据、账户与备份。③ 再清除管理数据、待迁移方案、备份及符合归属检查的专用账户，须确认并输入 `DELETE`。前两种均可用完整源码再执行 `sudo bash install.sh` 恢复。系统软件包、防火墙及系统日志不属于清理范围。

## 源码和更多说明

- `get.sh` 是在线安装入口，由 `tools/build-get.sh` 从发布配置和运行文件生成。`install.sh`、`xray-lite.sh`、`release.sh` 分别是本地安装入口、命令入口、版本和官方安装器校验常量。
- `lib/` 中的 Bash 模块负责安装、服务、配置事务、密钥、入站、用户、分享、流量、备份、更新和菜单。四个 jq 文件负责数据校验、渲染、分享与统计。
- `tests/` 包含离线数据测试、虚拟机集成测试、客户端、迁移验收和资源采样。
- [运维与安全边界](docs/OPERATIONS.md) · [3x-ui 迁移](docs/MIGRATION.md) · [实测与复现](docs/TESTING.md) · [变更记录](CHANGELOG.md) · [许可证](LICENSE)

配置依据为 [官方入站文档](https://xtls.github.io/config/inbounds/vless.html)、[REALITY 说明](https://github.com/XTLS/REALITY)、[分享链接规范](https://github.com/XTLS/Xray-core/discussions/716) 和 [稳定版源码](https://github.com/XTLS/Xray-core/tree/v26.12.22)。统计依据为 [Stats](https://xtls.github.io/config/stats.html)、[Policy](https://xtls.github.io/config/policy.html) 与 [API](https://xtls.github.io/config/api.html)。
