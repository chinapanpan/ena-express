#!/usr/bin/env bash
# =============================================================================
# 04-run-test.sh — 运行性能测试（带宽 + 延迟 + SRD 计数器）
# 用法: scripts/04-run-test.sh <label>
#   <label> 用于命名结果文件，例如 baseline 或 ena-express。
# 测试内容:
#   1) iperf3 单流 TCP 带宽（最能体现 5→25 Gbps 单流提升）
#   2) iperf3 多流 TCP 带宽（对照，普通 ENA 靠多流也能打满聚合带宽）
#   3) sockperf TCP ping-pong under-load 延迟（p50/p99/p99.9 尾延迟）
#   4) ethtool -S 读取 ena_srd_* 计数器，验证 SRD 是否真正生效
# 注意: 测试前需确保已用 05-toggle 设好对应的 ENA Express 状态。
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
load_state

LABEL="${1:-unlabeled}"
[ -z "${SERVER_ID:-}" ] && die "未找到实例状态，请先运行 02 步骤"
OUT="$RESULTS_DIR/${LABEL}.txt"
: > "$OUT"

SRV_IP="$SERVER_IP"
log "==== 性能测试: label=$LABEL  server=$SRV_IP ===="
{
  echo "# ENA Express Demo 测试结果"
  echo "# label: $LABEL"
  echo "# instance_type: $INSTANCE_TYPE  region: $REGION  az: $AZ"
  echo "# ena_mode(state): ${ENA_MODE:-unknown}"
  echo "# duration: ${TEST_DURATION}s  parallel_streams: ${PARALLEL_STREAMS}"
  echo "========================================================"
} >> "$OUT"

# 网卡名（用于 ethtool）
get_iface_cmd='ip -o -4 route show to default | awk "{print \$5}" | head -1'

# 1) 启动 server 端 iperf3（常驻，本轮测试结束后在收尾处统一杀掉）
log "在 server 启动 iperf3 服务端 ..."
ssm_run "$SERVER_ID" 'pkill -f "iperf3 -s" 2>/dev/null || true; \
  nohup iperf3 -s >/tmp/iperf3_server.log 2>&1 & sleep 2; echo "iperf3 server up"' 60 >/dev/null

# --- 1) 单流 TCP ---
log "[1/4] iperf3 单流 TCP (${TEST_DURATION}s) ..."
SINGLE="$(ssm_run "$CLIENT_ID" "iperf3 -c $SRV_IP -t ${TEST_DURATION} -P 1 -f g 2>&1 | tail -20" 120)"
{ echo; echo "## [1] iperf3 单流 TCP"; echo "$SINGLE"; } >> "$OUT"
echo "$SINGLE" | grep -Ei "receiver|sender" | sed 's/^/    /' || true

# --- 2) 多流 TCP ---
log "[2/4] iperf3 多流 TCP (-P ${PARALLEL_STREAMS}, ${TEST_DURATION}s) ..."
MULTI="$(ssm_run "$CLIENT_ID" "iperf3 -c $SRV_IP -t ${TEST_DURATION} -P ${PARALLEL_STREAMS} -f g 2>&1 | tail -25" 120)"
{ echo; echo "## [2] iperf3 多流 TCP (-P ${PARALLEL_STREAMS})"; echo "$MULTI"; } >> "$OUT"
echo "$MULTI" | grep -Ei "SUM.*receiver|SUM.*sender" | sed 's/^/    /' || true

# --- 3) sockperf 延迟 (under-load ping-pong) ---
log "[3/4] sockperf TCP ping-pong 延迟 ..."
# server 端起 sockperf 服务
ssm_run "$SERVER_ID" 'pkill -f "sockperf sr" 2>/dev/null || true; \
  nohup sockperf sr --tcp >/tmp/sockperf_server.log 2>&1 & sleep 2; echo "sockperf server up"' 60 >/dev/null || true
LAT="$(ssm_run "$CLIENT_ID" "sockperf ping-pong --tcp -i $SRV_IP -t 20 --full-rtt 2>&1 | grep -Ei 'percentile|observations|avg-rtt|Summary' | head -20" 90 || echo 'sockperf 测试跳过/失败')"
{ echo; echo "## [3] sockperf TCP ping-pong 延迟 (RTT)"; echo "$LAT"; } >> "$OUT"
echo "$LAT" | sed 's/^/    /' || true

# --- 4) ENA SRD 计数器 ---
log "[4/4] 读取 ena_srd_* 计数器（验证 SRD 是否生效）..."
for pair in "server:$SERVER_ID" "client:$CLIENT_ID"; do
  role="${pair%%:*}"; iid="${pair##*:}"
  SRD="$(ssm_run "$iid" "IFACE=\$($get_iface_cmd); sudo ethtool -S \$IFACE 2>/dev/null | grep -i ena_srd || echo 'no ena_srd counters (驱动 <2.8 或未启用)'" 60)"
  { echo; echo "## [4] $role ena_srd 计数器"; echo "$SRD"; } >> "$OUT"
  echo "  [$role] ena_srd:"; echo "$SRD" | sed 's/^/      /'
done

# 收尾：停掉 server 端守护进程
ssm_run "$SERVER_ID" 'pkill -f "iperf3 -s" 2>/dev/null; pkill -f "sockperf sr" 2>/dev/null; echo cleaned' 30 >/dev/null || true

ok "==== 测试完成，结果保存到: $OUT ===="
