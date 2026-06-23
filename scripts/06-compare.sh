#!/usr/bin/env bash
# =============================================================================
# 06-compare.sh — 汇总 baseline 与 ena-express 两轮测试结果，输出对比表
# 前提: 已分别运行
#   scripts/05-toggle-ena-express.sh off && scripts/04-run-test.sh baseline
#   scripts/05-toggle-ena-express.sh on  && scripts/04-run-test.sh ena-express
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
load_state

BASE="$RESULTS_DIR/baseline.txt"
ENAX="$RESULTS_DIR/ena-express.txt"
[ -f "$BASE" ] || die "缺少 results/baseline.txt，请先跑 baseline 测试"
[ -f "$ENAX" ] || die "缺少 results/ena-express.txt，请先跑 ena-express 测试"

# 提取单流接收带宽 (Gbits/sec)
extract_single() {  # extract_single FILE
  awk '/## \[1\]/{f=1} /## \[2\]/{f=0} f' "$1" \
    | grep -Ei "receiver" | grep -oE "[0-9]+(\.[0-9]+)? Gbits/sec" | head -1 | awk '{print $1}'
}
extract_multi() {  # extract_multi FILE
  awk '/## \[2\]/{f=1} /## \[3\]/{f=0} f' "$1" \
    | grep -Ei "SUM.*receiver" | grep -oE "[0-9]+(\.[0-9]+)? Gbits/sec" | head -1 | awk '{print $1}'
}
extract_p99() {  # extract_p99 FILE
  # 取 sockperf "percentile 99.000 = <RTT>" 行，提取等号后的 RTT 值（usec）
  awk '/## \[3\]/{f=1} /## \[4\]/{f=0} f' "$1" \
    | grep -E "percentile 99\.000" | grep -oE "=[[:space:]]*[0-9]+\.[0-9]+" \
    | grep -oE "[0-9]+\.[0-9]+" | head -1
}

B_SINGLE="$(extract_single "$BASE")"; E_SINGLE="$(extract_single "$ENAX")"
B_MULTI="$(extract_multi "$BASE")";   E_MULTI="$(extract_multi "$ENAX")"
B_P99="$(extract_p99 "$BASE")";       E_P99="$(extract_p99 "$ENAX")"

SUMMARY="$RESULTS_DIR/comparison.md"
{
  echo "# ENA Express 性能对比汇总"
  echo
  echo "- 实例类型: \`$INSTANCE_TYPE\`  Region: \`$REGION\`  AZ: \`$AZ\`"
  echo "- 测试时长: ${TEST_DURATION}s，多流并发: ${PARALLEL_STREAMS}"
  echo
  echo "| 指标 | Baseline (普通 ENA) | ENA Express (SRD) | 说明 |"
  echo "|------|---------------------|-------------------|------|"
  echo "| 单流 TCP 带宽 (Gbps) | ${B_SINGLE:-N/A} | ${E_SINGLE:-N/A} | ENA Express 单流上限可达 25Gbps（受实例聚合带宽约束）|"
  echo "| 多流 TCP 带宽 (Gbps) | ${B_MULTI:-N/A} | ${E_MULTI:-N/A} | 多流下两者都可接近聚合带宽，差异较小 |"
  echo "| ping-pong RTT p99 (us) | ${B_P99:-N/A} | ${E_P99:-N/A} | 高负载/拥塞场景下 ENA Express 尾延迟更优；空闲 ping-pong 下中位/尾延迟可能略增 |"
  echo
  echo "## 结论要点"
  echo "- **优点**: 单流带宽显著提升（5Gbps → 最高 25Gbps）；高负载下尾延迟更低、抖动更小。"
  echo "- **代价**: 空闲期中位延迟可能略增（几十微秒级）；仅支持较大实例；需双方都开启。"
  echo
  echo "> 原始数据见 results/baseline.txt 与 results/ena-express.txt。"
  echo "> 注：实际数值随实例规格、AZ、当时网络负载而变化，请以你自己环境的实测为准。"
} > "$SUMMARY"

cat "$SUMMARY"
ok "==== 对比汇总已保存: $SUMMARY ===="
