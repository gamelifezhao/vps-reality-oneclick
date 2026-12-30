# vps-reality-oneclick

一套面向 **1C / 1G / 10G 轻量 VPS**（Debian 12+ / Ubuntu 22.04+，支持 `amd64` / `arm64`）的一键部署脚本：

- **基础加固与调优**：`1G Swap` + `TCP BBR` + `journald 100M` 日志上限 + `UFW` 防火墙（自动保留当前 SSH 端口，防锁死）+ `Fail2ban` + `vnstat` + 自动安全更新
- **极简代理核心**：官方 **Xray-core**（`VLESS + XTLS-Vision + REALITY`），无需域名、无需重型面板，默认锁定兼容 **Clash Verge / Mihomo `v1.19.x`** 的 **`v26.3.27`**
- **Clash Verge 实时流量订阅**：纯 Python 标准库轻量 HTTP 订阅服务（仅占 ~20 MB 内存），64 位随机密钥路径保护（其余路径全返 `404`），自动读取 `vnstat` 当月流量并在 Clash Verge 订阅卡片直接显示 **`已用流量 / 配额` 进度条** 和 **到期日**
- **AI 固定出口分流**：内置 `🤖 AI 服务` 策略组（OpenAI / ChatGPT / Claude / Gemini / Cursor 等固定走单节点防跨 ASN 跳动风控），国内域名与大陆 IP 自动直连省流量
- **运维小工具**：自带 `vps-ctl`（查看链接、服务状态、流量统计、轮换密钥、一键卸载）

---

## 推荐服务器

本脚本在 **[丽萨主机（LisaHost）](https://lisahost.com/aff.php?aff=6078)** 的 **美国洛杉矶 9929 精品网 / 原生 IP（1C / 1G / 10G）** Debian 12 VPS 上实测通过，特别适合联通宽带直连或需要美区原生 IP 的场景。

**按本地宽带选线建议：**
- **联通宽带**：直接选 **美国洛杉矶 AS9929 精品网**（本网直连，单机即可稳定直出，实测 `0%` 丢包、极低抖动）
- **电信宽带**：优先选 **CN2 GIA / 三网优化** 线路；如需原生 IP 且晚高峰跨网丢包，建议采用「CN2 GIA 前置入口 + 原生 IP 落地」双机架构
- **移动宽带**：优先选 **CMIN2**（移动精品网）或三网优化线路，其次 **AS9929**

> *注：以上链接包含作者推荐码（aff），不会增加你的购买费用，感谢支持！*

---

## 一键部署

SSH 登录到你的 **Debian 12+ / Ubuntu 22.04+** 服务器（`root` 用户），直接执行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/gamelifezhao/vps-reality-oneclick/main/install.sh)
```

按照提示一路回车即可（会自动生成随机订阅端口、密钥路径、UUID 和 X25519 密钥对）。

### 非交互式示例（适合脚本批量部署）

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/gamelifezhao/vps-reality-oneclick/main/install.sh) \
  -y \
  --node-name "US-LAX" \
  --port 443 \
  --sni addons.mozilla.org \
  --quota-gb 400 \
  --expire 2027-12-31
```

### 全部参数

| 参数 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `--node-name NAME` | `VPS-REALITY` | Clash Verge 中显示的节点名称 |
| `--port PORT` | `443` | Xray VLESS-REALITY 监听端口 |
| `--sni DOMAIN` | `addons.mozilla.org` | REALITY 伪装目标（会自动校验 TLS 1.3 + H2） |
| `--xray-version VER` | `v26.3.27` | 指定 Xray-core 版本，可填 `latest` 或任意 `vX.Y.Z` |
| `--swap SIZE` | `1G` | Swap 大小，填 `0` 跳过创建 |
| `--quota-gb GB` | `400` | Clash Verge 订阅卡片显示的月流量上限（GB） |
| `--expire YYYY-MM-DD` | 空（不显示） | 可选到期日期 |
| `--sub-port PORT` | 随机 `20000-30000` | 订阅服务端口 |
| `--no-sub` | 关闭 | 不启动 HTTP 订阅服务（仍生成本地 YAML 和 `vless://`） |
| `--harden-ssh` | 关闭 | 可选：仅当 `/root/.ssh/authorized_keys` 非空时禁用 SSH 密码登录 |
| `--ssh-port PORT` | 空 | 可选：在保留当前 SSH 端口的同时新增一个新端口（防锁死过渡） |
| `-y, --yes` | 关闭 | 非交互模式 |

---

## 导入 Clash Verge

部署完成后，终端会打印一个 **Remote 订阅链接**：

```text
http://<VPS_IP>:<SUB_PORT>/sub/<64位随机密钥>
```

1. 打开 Clash Verge → 左侧 **「订阅」** → 右上角 **「新建」**
2. **类型** 保持 **`Remote`**
3. 填入名称与上面打印的订阅链接，**「保存」** 并选中启用
4. 卡片会直接显示 **`已用流量 / 配额`** 进度条与到期日（每 6 小时自动刷新，点刷新图标可即时同步 `vnstat` 数据）

手机端（Shadowrocket / v2rayNG / Clash Meta for Android）可直接复制终端输出里的 **`vless://`** 链接导入。

---

## 常用管理命令（`vps-ctl`）

```bash
vps-ctl info          # 重新查看订阅链接、VLESS 链接和配置摘要
vps-ctl status        # 查看 xray / clash-sub / fail2ban / vnstat 状态、内存、磁盘、BBR
vps-ctl traffic       # 查看 vnstat 当月与每日流量
vps-ctl rotate-token  # 一键重置订阅密钥 URL（旧链接立即失效）
vps-ctl uninstall     # 一键卸载 Xray 与订阅服务（保留 UFW / Swap / BBR / vnstat）
```

---

## 架构与资源占用

实测在 **1 Core / 1 GB RAM / 10 GB Disk** 的 Debian 12 VPS 上：

| 组件 | 运行用户 | 监听端口 | 作用 |
| :--- | :--- | :--- | :--- |
| `xray` | `xray`（无登录权限） | `443/tcp`（可自定义） | `VLESS + Vision + REALITY` 代理核心 |
| `clash-sub` | `clashsub`（无登录权限） | 随机端口（可自定义） | 提供 Clash YAML + `vnstat` 实时流量响应头 |
| `vnstat` | 系统服务 | 无 | 轻量级网卡流量统计（每 5 分钟落盘） |
| `fail2ban` + `ufw` | 系统服务 | 无 | 防暴力破解 + 默认拒绝入站防火墙 |

总计常驻内存约 **300 MiB**，硬盘占用约 **3.0 GB**（含 `1 GB` Swap），无 Web 面板、无数据库、无访问日志堆积风险。

---

## 常见问题（FAQ）

### 1. 为什么默认安装 `Xray v26.3.27` 而不是 `latest`？
`Xray 26.7+` 引入了新的 REALITY 客户端握手校验，与目前大量用户仍在使用的 **Clash Verge / Mihomo `v1.19.x`** 存在兼容问题（会报错 `REALITY authentication failed` / `timeout`）。默认固定在稳定兼容的 `v26.3.27` 可保证开箱即用；如果你的客户端已全部升级到最新版内核，可以通过 `--xray-version latest` 自行切换。

### 2. 为什么默认伪装域名选 `addons.mozilla.org` 而不是 `www.apple.com`？
新版 Xray 自身已提示 `www.apple.com` 作为 REALITY 目标会增加 IP 被封风险。默认使用支持 TLS 1.3 + H2 且无告警的 `addons.mozilla.org`（脚本也会自动探测，如当前机房不可达则自动回退到其他可用目标）。

### 3. 为什么 Clash 卡片显示的已用流量可能比商家后台高？
`vnstat` 统计的是网卡当月**双向流量（上传 + 下载）**。如果商家按单向计费，卡片进度条相当于更保守的安全上限，可以帮你提前避免跑超限额。

### 4. 运行脚本会不会把我锁在 SSH 外面？
不会。脚本会在启用 `UFW` 前自动通过 `sshd -T` 检测并放行当前所有 SSH 端口；只有显式传入 `--harden-ssh` 且确认 `/root/.ssh/authorized_keys` 非空时，才会禁用密码登录。

### 5. 订阅链接使用 HTTP 是否安全？
订阅服务采用 64 位随机十六进制密钥路径并使用 `hmac.compare_digest` 校验，任何其他路径一律返回空 `404`，且不记录访问日志。如怀疑链接泄露，在服务器上执行 `vps-ctl rotate-token` 即可秒级作废旧链接。

---

## License

[MIT](./LICENSE)
