#!/usr/bin/env bash
# =============================================================================
# 05-toggle-ena-express.sh — 在两台实例的主网卡上开启/关闭 ENA Express
# 用法:
#   scripts/05-toggle-ena-express.sh on        # 开启 ENA Express (仅 TCP SRD)
#   scripts/05-toggle-ena-express.sh on-udp    # 开启 ENA Express (TCP + UDP SRD)
#   scripts/05-toggle-ena-express.sh off       # 关闭 ENA Express (回到 baseline)
# 原理: 对已 attach 的网卡用 modify-network-interface-attribute 设置 EnaSrdSpecification。
#       双方必须都开启，SRD 才会生效；否则回退普通 ENA。
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
load_state

MODE="${1:-}"
[ -z "$MODE" ] && die "用法: $0 {on|on-udp|off}"
[ -z "${SERVER_ENI:-}" ] && die "未找到网卡状态，请先运行 02-launch-instances.sh"

case "$MODE" in
  on)     SPEC='EnaSrdEnabled=true,EnaSrdUdpSpecification={EnaSrdUdpEnabled=false}'; DESC="ENA Express 开启 (TCP SRD)";;
  on-udp) SPEC='EnaSrdEnabled=true,EnaSrdUdpSpecification={EnaSrdUdpEnabled=true}';  DESC="ENA Express 开启 (TCP + UDP SRD)";;
  off)    SPEC='EnaSrdEnabled=false,EnaSrdUdpSpecification={EnaSrdUdpEnabled=false}';DESC="ENA Express 关闭 (baseline 普通 ENA)";;
  *) die "未知模式 '$MODE'，应为 on|on-udp|off";;
esac

log "==== 设置: $DESC ===="
for pair in "server:$SERVER_ENI" "client:$CLIENT_ENI"; do
  role="${pair%%:*}"; eni="${pair##*:}"
  log "[$role] 在网卡 $eni 上应用 ENA Express 设置 ..."
  aws ec2 modify-network-interface-attribute \
    --network-interface-id "$eni" \
    --ena-srd-specification "$SPEC" >/dev/null
done

# 回读确认
log "回读确认当前设置:"
for pair in "server:$SERVER_ENI" "client:$CLIENT_ENI"; do
  role="${pair%%:*}"; eni="${pair##*:}"
  printf "  [%s] %s -> %s\n" "$role" "$eni" "$(get_ena_srd "$eni" | tr -d '\n ' )"
done
save_state ENA_MODE "$MODE"
ok "==== ENA Express 设置已应用: $MODE ===="
