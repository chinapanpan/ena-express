# 给 Agent 的执行指南

本手册的脚本经过专门设计，便于 AI Agent 自动编排执行。

## 设计契约

- **非交互**：所有脚本已设置 `AWS_PAGER=""`，不会弹出分页器阻塞。
- **幂等**：重复运行 `01`（建网/IAM）会复用已存在资源，不报错。
- **失败即停**：脚本使用 `set -euo pipefail`，任何步骤失败都以非零退出码终止，便于 Agent 检测。
- **状态传递**：脚本间通过 `state/resources.env` 共享资源 ID（VPC、子网、安全组、实例、网卡等），无需 Agent 在步骤间手动传参。
- **结果落盘**：测试结果写入 `results/`，对比汇总为 `results/comparison.md`，Agent 可直接读取判断成败。

## 推荐执行序列

```bash
cp config.env.example config.env       # 可选：先按需修改 REGION/INSTANCE_TYPE
./scripts/00-check-prereqs.sh           # 失败则停止：机型不支持或凭证无效
./scripts/01-setup-network.sh
./scripts/02-launch-instances.sh        # 耗时较长（等待 running + SSM 上线）
./scripts/03-prepare-instances.sh       # 耗时较长（编译 sockperf）
./scripts/05-toggle-ena-express.sh off
./scripts/04-run-test.sh baseline
./scripts/05-toggle-ena-express.sh on
./scripts/04-run-test.sh ena-express
./scripts/06-compare.sh                 # 产出 results/comparison.md
# Agent 在此读取 comparison.md 做判断
./scripts/99-cleanup.sh                 # 务必执行，避免持续计费
```

或直接 `AUTO_CLEANUP=1 ./scripts/run-all.sh` 一键完成。

## 超时与时长预估

| 步骤 | 预估时长 | 建议 timeout |
|------|----------|--------------|
| 00 检查 | <30s | 60s |
| 01 建网/IAM | <30s | 120s |
| 02 启动实例 | 3–7 min（含 SSM 上线）| 600s |
| 03 装工具 | 3–6 min（编译 sockperf）| 900s |
| 04 单轮测试 | 2–3 min | 300s |
| 06 对比 | <10s | 60s |
| 99 清理 | 2–4 min（等待终止+ENI 释放）| 600s |

> 建议 Agent 为每个步骤设置上表的 timeout，避免无限卡住。

## 判定成功的信号

- `00` 输出 `前置检查通过`。
- `02` 输出两台实例 `已在 SSM 上线`。
- `04` 在 `results/<label>.txt` 写入 4 段结果（单流/多流/延迟/SRD 计数器）。
- `06` 生成 `results/comparison.md` 且单流带宽列非 `N/A`。
- 开启 ENA Express 后，`ena_srd` 计数器应非零（证明 SRD 生效）。

## 失败处理建议

- `00` 失败：机型不支持或配额/凭证问题——修改 `config.env` 的 `INSTANCE_TYPE`/`REGION` 后重试，不要重复相同失败动作。
- `02`/`03` SSM 相关失败：检查子网出站连通性（私有子网需 NAT 或 SSM VPC Endpoint）。
- 任意阶段异常中断：直接运行 `99-cleanup.sh` 清理已创建资源后再排查。
