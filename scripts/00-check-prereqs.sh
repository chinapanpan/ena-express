#!/usr/bin/env bash
# =============================================================================
# 00-check-prereqs.sh — 前置检查
# 验证 AWS CLI、凭证、目标实例类型在所选 Region 的可用性，以及关键配额。
# 不创建任何资源，零成本。
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config

log "==== ENA Express Demo 前置检查 ===="

# 1) AWS CLI 是否存在
command -v aws >/dev/null 2>&1 || die "未找到 aws CLI，请先安装 AWS CLI v2。"
ok "AWS CLI: $(aws --version 2>&1 | awk '{print $1}')"

# 2) 凭证是否有效
ACCT="$(account_id)" || die "无法获取调用者身份，请检查 AWS 凭证。"
ok "账号: $ACCT  Region: $REGION"

# 3) 目标实例类型是否支持 ENA Express（必须是受支持的较大机型）
log "检查实例类型 $INSTANCE_TYPE 是否支持 ENA Express ..."
SRD_SUPPORT="$(aws ec2 describe-instance-types --instance-types "$INSTANCE_TYPE" \
  --query 'InstanceTypes[0].NetworkInfo.EnaSrdSupported' --output text 2>/dev/null || echo False)"
if [ "$SRD_SUPPORT" = "True" ]; then
  ok "$INSTANCE_TYPE 支持 ENA Express (SRD)"
else
  warn "$INSTANCE_TYPE 的 EnaSrdSupported=$SRD_SUPPORT。"
  warn "请在 config.env 中改用受支持的机型（如 c6gn.4xlarge / m6i.8xlarge）。"
  die "实例类型不支持 ENA Express，已中止。"
fi

# 4) 该实例类型在本 Region 的哪些 AZ 可用
log "检查 $INSTANCE_TYPE 在 $REGION 的可用区 ..."
AZS="$(aws ec2 describe-instance-type-offerings --location-type availability-zone \
  --filters "Name=instance-type,Values=$INSTANCE_TYPE" \
  --query 'InstanceTypeOfferings[].Location' --output text)"
[ -z "$AZS" ] && die "$INSTANCE_TYPE 在 $REGION 无任何可用区提供，请更换 Region 或机型。"
ok "可用区: $AZS"

# 5) vCPU 配额提示（不强制阻断）
VCPU_PER=$(aws ec2 describe-instance-types --instance-types "$INSTANCE_TYPE" \
  --query 'InstanceTypes[0].VCpuInfo.DefaultVCpus' --output text)
log "单实例 vCPU=$VCPU_PER，本 Demo 启动 2 台，共需 $((VCPU_PER*2)) vCPU。"
log "（请确保对应实例族的 On-Demand vCPU 配额充足。）"

# 6) AMI 解析
AMI="$(resolve_ami)"
ok "将使用 AMI: $AMI (ARCH=$ARCH)"

ok "==== 前置检查通过 ===="
