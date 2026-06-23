#!/usr/bin/env bash
# =============================================================================
# run-all.sh — 端到端一键执行整个 Demo（适合 Agent 或快速演示）
# 顺序: 前置检查 -> 建网/IAM -> 启动实例 -> 装工具 ->
#       baseline 测试 -> 开启 ENA Express -> ena-express 测试 -> 对比
# 默认【不】自动清理，结束后请自行检查结果并运行 99-cleanup.sh。
# 设置环境变量 AUTO_CLEANUP=1 可在结束后自动清理。
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
HERE="$(dirname "${BASH_SOURCE[0]}")"

log "########## ENA Express Demo 端到端执行开始 ##########"
"$HERE/00-check-prereqs.sh"
"$HERE/01-setup-network.sh"
"$HERE/02-launch-instances.sh"
"$HERE/03-prepare-instances.sh"

log "########## 第 1 轮: baseline（普通 ENA，ENA Express 关闭）##########"
"$HERE/05-toggle-ena-express.sh" off
"$HERE/04-run-test.sh" baseline

log "########## 第 2 轮: 开启 ENA Express ##########"
"$HERE/05-toggle-ena-express.sh" on
# SRD 生效需要新建连接；测试脚本本身会新建连接，这里稍等链路稳定
sleep 5
"$HERE/04-run-test.sh" ena-express

log "########## 汇总对比 ##########"
"$HERE/06-compare.sh"

if [ "${AUTO_CLEANUP:-0}" = "1" ]; then
  log "########## AUTO_CLEANUP=1，开始清理 ##########"
  "$HERE/99-cleanup.sh"
else
  warn "Demo 资源仍在运行（会持续计费）。确认结果后请运行: scripts/99-cleanup.sh"
fi
log "########## 完成 ##########"
