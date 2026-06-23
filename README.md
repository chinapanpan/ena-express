# AWS ENA Express 学习演练 Demo 实验手册

> 一份面向 AWS 用户的中文动手实验手册，帮助你快速理解并亲手验证 **ENA Express** 的特性、优点与代价。
>
> 本手册**既可由人工逐步执行**（复制粘贴命令），**也可交给 Agent 自动执行**（提供端到端脚本）。

---

## 目录

1. [ENA Express 是什么](#1-ena-express-是什么)
2. [本 Demo 会做什么](#2-本-demo-会做什么)
3. [前置条件](#3-前置条件)
4. [快速开始（两种执行方式）](#4-快速开始两种执行方式)
5. [分步详解](#5-分步详解)
6. [如何设置 ENA Express](#6-如何设置-ena-express)
7. [性能对比与结果解读](#7-性能对比与结果解读)
8. [清理资源](#8-清理资源)
9. [安全与复用说明](#9-安全与复用说明)
10. [常见问题与排错](#10-常见问题与排错)

---

## 1. ENA Express 是什么

**ENA Express** 是 Amazon EC2 增强网络的一项能力，底层由 **AWS SRD（Scalable Reliable Datagram，可扩展可靠数据报）** 传输协议驱动。它在不改动应用代码、无需安装额外软件的前提下，为支持的实例提供更高的单流带宽和更稳定的尾延迟。

### 核心收益（优点）

| 维度 | 普通 ENA | ENA Express (SRD) |
|------|----------|-------------------|
| 单流（single flow）带宽 | 最高 5 Gbps | 最高 **25 Gbps**（受实例聚合带宽上限约束）|
| 高负载下尾延迟（tail latency）| 抖动较大 | 更低、更平滑 |
| 拥塞路径 | 无感知 | 动态多路径，自动规避拥塞 |
| 乱序/重传处理 | 应用/内核承担 | 由网络层处理，释放应用层 |

### 代价与限制（缺点）

- **空闲期中位延迟可能略增**：网络轻载时，单包中位延迟可能增加几十微秒级。若应用是**高 PPS 且追求空闲期极低延迟**，普通增强网络可能更合适。
- **仅支持较大实例**：t 系列、小型实例不支持（详见[支持的实例类型](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ena-express.html)）。
- **双方都必须开启**：发送端和接收端都启用 ENA Express，SRD 才会生效；否则自动回退普通 ENA。
- **同 Region**：通信双方必须在同一 Region（可同 AZ 或跨 AZ）；不支持 Local Zone；跨 AZ 在圣保罗/巴林/阿联酋暂不可用。
- **路径限制**：网络路径中不能有 middleware box。
- **MTU**：SRD 头有额外开销，需要更低的 MTU；TCP 新连接会自动 clamp MSS，UDP 仍需手动降低 MTU。

> TCP 流量在双方启用后自动使用 SRD；**UDP 需要额外显式开启**（`EnaSrdUdpEnabled=true`）。

---

## 2. 本 Demo 会做什么

1. 在同一 AZ、同一子网启动 **2 台支持 ENA Express 的 EC2 实例**（server + client）。
2. 先在 **ENA Express 关闭（baseline，普通 ENA）** 状态下测一轮性能。
3. 再 **开启 ENA Express**，用同一对实例测第二轮（同硬件 A/B 对照，更科学）。
4. 对比 **单流带宽、多流带宽、ping-pong 尾延迟**，并读取 `ena_srd_*` 计数器验证 SRD 真正生效。
5. 输出对比汇总表，体现 ENA Express 的优点与代价。
6. 一键清理所有资源。

**默认实例类型**：`c6gn.4xlarge`（arm64 / 16 vCPU / 25 Gbps 网络）——最经济且能完整演示「单流 5→25 Gbps」提升的机型。可在 `config.env` 中改用任意受支持机型。

**管理方式**：全程使用 **AWS Systems Manager (SSM) Session Manager** 远程执行命令，**不使用 SSH 密钥、不开放任何公网入站端口**。

---

## 3. 前置条件

- 一台已配置 AWS 凭证的机器（或具备相应 IAM 权限的环境），安装 **AWS CLI v2**。
- IAM 权限需覆盖：EC2（运行/描述/终止实例、网卡属性、安全组）、IAM（创建角色与实例配置文件）、SSM（send-command、describe-instance-information）、SSM 公共参数读取。
- 目标 Region 中有可用的 VPC 与子网（默认使用该 Region 的默认 VPC）。
- 对应实例族有足够的 On-Demand vCPU 配额（2 台 `c6gn.4xlarge` = 32 vCPU）。

> 本 Demo 会产生 EC2 等真实费用。2 台 `c6gn.4xlarge` 按需价格合计约 $1.7/小时（us-west-2，价格随时间/Region 变化，仅供参考）。**用完务必清理。**

---

## 4. 快速开始（两种执行方式）

```bash
# 0) 准备配置（所有环境参数都在 config.env，脚本不含任何硬编码 ID）
cp config.env.example config.env
# 按需编辑 config.env：REGION / INSTANCE_TYPE / ARCH 等
```

### 方式 A：人工逐步执行（推荐学习时用）

按 [第 5 节](#5-分步详解) 一步步运行 `scripts/00` ~ `scripts/06`，每步都能看到输出、理解原理。

### 方式 B：交给 Agent / 一键执行

```bash
./scripts/run-all.sh
# 结束后查看 results/comparison.md，确认无误后清理：
./scripts/99-cleanup.sh

# 若希望跑完自动清理：
AUTO_CLEANUP=1 ./scripts/run-all.sh
```

> **给 Agent 的提示**：每个脚本都是幂等、非交互（已禁用分页器）、失败即非零退出，便于自动化编排。脚本间通过 `state/resources.env` 传递资源 ID。建议 Agent 按 `00 → 01 → 02 → 03 → (05 off → 04 baseline) → (05 on → 04 ena-express) → 06 → 99` 顺序执行，并在 `06` 后、`99` 前检查 `results/comparison.md`。

---

## 5. 分步详解

| 步骤 | 脚本 | 作用 |
|------|------|------|
| 0 | `scripts/00-check-prereqs.sh` | 检查 CLI/凭证、机型是否支持 ENA Express、AZ 可用性、AMI 解析 |
| 1 | `scripts/01-setup-network.sh` | 创建安全组（仅组内互访）+ SSM IAM 角色 |
| 2 | `scripts/02-launch-instances.sh` | 启动 2 台实例（ENA Express 默认关闭）|
| 3 | `scripts/03-prepare-instances.sh` | 通过 SSM 安装 iperf3/sockperf，运行官方设置检查脚本 |
| 4 | `scripts/04-run-test.sh <label>` | 跑带宽+延迟+SRD 计数器测试 |
| 5 | `scripts/05-toggle-ena-express.sh {on\|on-udp\|off}` | 开启/关闭 ENA Express |
| 6 | `scripts/06-compare.sh` | 汇总两轮结果，输出对比表 |
| 9 | `scripts/99-cleanup.sh` | 清理全部资源 |

典型人工流程：

```bash
./scripts/00-check-prereqs.sh
./scripts/01-setup-network.sh
./scripts/02-launch-instances.sh
./scripts/03-prepare-instances.sh

# 第一轮：baseline（普通 ENA）
./scripts/05-toggle-ena-express.sh off
./scripts/04-run-test.sh baseline

# 第二轮：开启 ENA Express
./scripts/05-toggle-ena-express.sh on
./scripts/04-run-test.sh ena-express

# 对比
./scripts/06-compare.sh

# 清理
./scripts/99-cleanup.sh
```

---

## 6. 如何设置 ENA Express

ENA Express 的设置作用于 **「实例 + 网卡」的 attachment**。三种常见配置方式：

### (1) 对已运行实例的网卡修改（本 Demo 采用，最适合 A/B 对照）

```bash
# 开启（仅 TCP 走 SRD）
aws ec2 modify-network-interface-attribute \
  --network-interface-id <eni-id> \
  --ena-srd-specification 'EnaSrdEnabled=true'

# 同时开启 UDP
aws ec2 modify-network-interface-attribute \
  --network-interface-id <eni-id> \
  --ena-srd-specification 'EnaSrdEnabled=true,EnaSrdUdpSpecification={EnaSrdUdpEnabled=true}'

# 关闭
aws ec2 modify-network-interface-attribute \
  --network-interface-id <eni-id> \
  --ena-srd-specification 'EnaSrdEnabled=false'
```

### (2) 在 attach 网卡时配置

```bash
aws ec2 attach-network-interface \
  --network-interface-id <eni-id> --instance-id <i-id> --device-index 1 \
  --ena-srd-specification 'EnaSrdEnabled=true,EnaSrdUdpSpecification={EnaSrdUdpEnabled=true}'
```

### (3) 启动时配置

- 启动实例向导 → 高级网络配置；或
- 启动模板（Launch Template）→ 网络接口 → 高级网络配置中设置 `EnaSrdSpecification`。

### 验证设置是否生效

```bash
# 查看 API 层设置
aws ec2 describe-network-interfaces --network-interface-ids <eni-id> \
  --query 'NetworkInterfaces[0].Attachment.EnaSrdSpecification'

# 在实例内查看 SRD 是否真正传输（需 ENA 驱动 >=2.8）
sudo ethtool -S <iface> | grep ena_srd
```

> `ena_srd_tx_pkts`、`ena_srd_eligible_tx_pkts` 等计数器随流量增长，说明 SRD 已生效。`check-ena-express-settings.sh`（官方脚本，本 Demo 第 3 步自动运行）会进一步检查 MTU、队列、socket buffer 等调优项。

---

## 7. 性能对比与结果解读

`scripts/06-compare.sh` 会生成 `results/comparison.md`，包含三类指标：

- **单流 TCP 带宽**：ENA Express 最能体现优势的场景——普通 ENA 单流上限约 5 Gbps，ENA Express 可达 25 Gbps（受实例聚合带宽约束，如 `c6gn.4xlarge` 上限 25 Gbps）。
- **多流 TCP 带宽**：作为对照。多流下普通 ENA 也能用多条流叠加打满聚合带宽，所以两者差异较小——这恰好说明 ENA Express 的价值主要在**单流**场景。
- **ping-pong 尾延迟（p99/p99.9）**：高负载下 ENA Express 尾延迟通常更低、更稳定。

> **重要**：实际数值随实例规格、AZ、当时网络负载波动。请以你自己环境的实测为准，并理解趋势而非追求固定数字。空闲期可能观察到 ENA Express 中位延迟略高——这正是手册要体现的「代价」。

---

## 8. 清理资源

```bash
./scripts/99-cleanup.sh
```

按 `Project` 标签删除实例、安全组、IAM 角色与实例配置文件，并清空本地 `state/`。`results/` 测试结果默认保留。

---

## 9. 安全与复用说明

- **无敏感信息**：仓库不含任何账号 ID、密钥、私有 IP、AMI ID。所有环境相关参数集中在 `config.env`（已 `.gitignore`）。运行时生成的 `state/`、`results/`、`logs/` 也都被忽略。
- **无 SSH 密钥**：全程使用 SSM Session Manager 管理实例，安全组**不开放任何公网入站端口**，仅允许组内实例互访。
- **跨账号 / 跨 Region 复用**：脚本通过 SSM 动态解析最新 AMI、自动选择支持目标机型的 AZ、默认使用默认 VPC。改 `config.env` 的 `REGION` 即可在新环境复用。
- **最小权限**：实例仅附加 `AmazonSSMManagedInstanceCore` 托管策略。

---

## 10. 常见问题与排错

详见 [docs/troubleshooting.md](docs/troubleshooting.md)。常见问题速查：

- **实例迟迟不在 SSM 上线**：检查实例是否有出站到 SSM 端点的网络（私有子网需 NAT 或 SSM VPC Endpoint），以及 IAM 角色是否附加了 `AmazonSSMManagedInstanceCore`。
- **`ena_srd` 计数器为空**：确认双方都已 `EnaSrdEnabled=true`、ENA 驱动 ≥2.8、且确实有跨实例流量。
- **单流带宽没到 25 Gbps**：受实例聚合带宽上限约束；`c6gn.4xlarge` 上限即 25 Gbps，且需新建连接后 SRD 才接管。
- **机型不支持**：`00-check-prereqs.sh` 会用 `EnaSrdSupported` 字段提前拦截，请改用受支持机型。

---

## 参考文档

- [Improve network performance between EC2 instances with ENA Express](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ena-express.html)
- [Configure ENA Express settings for your EC2 instance](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ena-express-configure.html)
- [官方 ENA Express 设置检查脚本](https://github.com/amzn/amzn-ec2-ena-utilities/tree/main/ena-express)
- [ENA Linux Driver Best Practices](https://github.com/amzn/amzn-drivers/blob/master/kernel/linux/ena/ENA_Linux_Best_Practices.rst)

---

*本手册主语言为中文，可由人工逐步执行或交给 Agent 自动执行。如发现问题欢迎提 Issue / PR。*
