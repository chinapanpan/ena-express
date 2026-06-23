# 常见问题与排错

## 1. 实例迟迟不在 SSM 上线（`wait_ssm_online` 超时）

**原因**：实例无法访问 SSM 服务端点，或 IAM 角色缺权限。

**排查**：
- 确认实例 IAM 角色已附加 `AmazonSSMManagedInstanceCore`（`01-setup-network.sh` 自动完成）。
- 公有子网：确认有公网 IP 且路由到 IGW。
- 私有子网：需 NAT 网关，或为 VPC 配置 SSM 接口端点（`com.amazonaws.<region>.ssm`、`ssmmessages`、`ec2messages`）。
- 检查：`aws ssm describe-instance-information --filters "Key=InstanceIds,Values=<i-id>"`。

## 2. `ena_srd` 计数器全为 0 / 不存在

**原因**：
- 双方未都开启 ENA Express（SRD 需要两端都 `EnaSrdEnabled=true`，否则回退普通 ENA）。
- ENA 驱动版本 < 2.8（产出 metrics 需要 ≥2.8）。
- 测试时尚无跨实例流量，或连接是在开启前建立的（SRD 在新建连接后接管）。

**排查**：
```bash
aws ec2 describe-network-interfaces --network-interface-ids <eni> \
  --query 'NetworkInterfaces[0].Attachment.EnaSrdSpecification'
modinfo ena | grep ^version   # 在实例内
```
开启后重跑 `04-run-test.sh`（脚本每轮都新建连接）。

## 3. 单流带宽没到 25 Gbps

- 单流上限受**实例聚合带宽**约束。`c6gn.4xlarge` 聚合上限 25 Gbps；若用 12.5 Gbps 上限的机型，单流也只能到 12.5 Gbps。
- 确认 SRD 已生效（见 #2）。
- MTU/队列等调优未达标也会限速，参考 `03` 步骤运行的官方检查脚本输出 `results/ena-express-settings-check.txt`。

## 4. 机型不支持 ENA Express

`00-check-prereqs.sh` 通过 `describe-instance-types` 的 `NetworkInfo.EnaSrdSupported` 字段判断。若为 `False`，请在 `config.env` 改用受支持机型（如 `c6gn.4xlarge`、`m6i.8xlarge`、`c6i.8xlarge`）。注意 `ARCH` 要与机型匹配（Graviton 用 `arm64`）。

## 5. 安全组删除失败

实例终止后 ENI 释放有延迟。`99-cleanup.sh` 已内置重试（6 次 × 15s）。若仍失败，稍后手动：
```bash
aws ec2 delete-security-group --group-id <sg-id>
```

## 6. sockperf 编译失败 / 延迟测试被跳过

`03` 步骤从源码编译 sockperf。若编译失败，带宽测试仍可进行，仅延迟部分显示「跳过/失败」。可改用 `qperf` 或在实例内手动排查编译依赖（`gcc`、`autoconf`、`automake`、`libtool`）。

## 7. 跨账号 / 跨 Region 复用

- 只改 `config.env` 的 `REGION` 即可；AMI 通过 SSM 动态解析，AZ 自动选择。
- 新账号需确保对应实例族 vCPU 配额充足，否则 `RunInstances` 会因配额报错。
- 注意跨 AZ 的 ENA Express 在圣保罗/巴林/阿联酋暂不可用——本 Demo 默认同 AZ，不受影响。
