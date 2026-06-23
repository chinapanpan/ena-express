#!/usr/bin/env bash
# =============================================================================
# 03-prepare-instances.sh — 在两台实例上安装测试工具并采集基线信息
# 通过 SSM 远程执行（无需 SSH）：
#   - 安装 iperf3、sockperf、ethtool、git
#   - 下载并运行官方 ENA Express 设置检查脚本
#   - 记录 ENA 驱动版本
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
load_state

[ -z "${SERVER_ID:-}" ] && die "未找到实例状态，请先运行 02-launch-instances.sh"

INSTALL_CMD='set -e; \
sudo dnf install -y -q iperf3 ethtool git gcc gcc-c++ make automake autoconf libtool 2>/dev/null || true; \
if ! command -v sockperf >/dev/null 2>&1; then \
  cd /tmp && rm -rf sockperf && git clone -q https://github.com/Mellanox/sockperf.git && \
  cd sockperf && ./autogen.sh >/dev/null 2>&1 && ./configure >/dev/null 2>&1 && \
  make -j"$(nproc)" >/dev/null 2>&1 && sudo make install >/dev/null 2>&1 && sudo ldconfig; \
fi; \
echo "iperf3: $(iperf3 --version 2>&1 | head -1)"; \
echo "sockperf: $(sockperf --version 2>&1 | head -1 || echo missing)"; \
echo "ena_driver: $(modinfo ena 2>/dev/null | awk "/^version:/{print \$2}")"'

prepare_one() {  # prepare_one INSTANCE_ID LABEL
  local iid="$1" label="$2"
  log "[$label/$iid] 安装测试工具（iperf3 / sockperf / ethtool）..."
  ssm_run "$iid" "$INSTALL_CMD" 600
  ok "[$label] 工具安装完成"
}

prepare_one "$SERVER_ID" server
prepare_one "$CLIENT_ID" client

# 运行官方 ENA Express 设置检查脚本（仅诊断，不强制修改）
# 注意（供应链提示）：以下会从 AWS 官方仓库 amzn/amzn-ec2-ena-utilities 的 main 分支
# 下载脚本并以 sudo 运行。源为可信的 AWS 官方仓库（HTTPS）。如对供应链有更高要求，
# 可将 URL 中的 main 替换为具体 commit 并自行校验哈希。
CHECK_CMD='cd /tmp && \
curl -fsSL -o check-ena-express-settings.sh \
  https://raw.githubusercontent.com/amzn/amzn-ec2-ena-utilities/main/ena-express/check-ena-express-settings.sh && \
chmod +x check-ena-express-settings.sh && \
IFACE=$(ip -o -4 route show to default | awk "{print \$5}"); \
echo "默认网卡: $IFACE"; \
sudo ./check-ena-express-settings.sh -i "$IFACE" 2>&1 | head -60 || echo "(检查脚本返回非零，通常表示有可优化项，属正常)"'

log "在 server 上运行官方 ENA Express 设置检查脚本 ..."
ssm_run "$SERVER_ID" "$CHECK_CMD" 300 | tee "$RESULTS_DIR/ena-express-settings-check.txt" || true
ok "检查结果已保存到 results/ena-express-settings-check.txt"

ok "==== 实例准备完成 ===="
log "下一步: scripts/04-run-test.sh baseline"
