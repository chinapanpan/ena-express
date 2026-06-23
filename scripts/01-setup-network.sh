#!/usr/bin/env bash
# =============================================================================
# 01-setup-network.sh — 准备网络与 IAM
# 创建：
#   - 安全组（自引用，允许两台实例之间全部流量；无任何对公网开放的入站规则）
#   - IAM 角色 + 实例配置文件（附 AmazonSSMManagedInstanceCore，用于 SSM 免密管理）
# 设计：不使用 SSH 密钥、不开放公网入站端口，全部通过 SSM Session Manager 管理。
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
load_state

log "==== 准备网络与 IAM ===="

# ---- 解析 VPC / AZ / Subnet ----
VPC_ID="$(resolve_vpc)";   [ "$VPC_ID" = "None" ] && die "未找到可用 VPC"
AZ="$(resolve_az)";        [ "$AZ" = "None" ] && die "未找到支持 $INSTANCE_TYPE 的 AZ"
SUBNET_ID="$(resolve_subnet "$VPC_ID" "$AZ")"; [ "$SUBNET_ID" = "None" ] && die "在 VPC=$VPC_ID AZ=$AZ 未找到子网"
ok "VPC=$VPC_ID  AZ=$AZ  Subnet=$SUBNET_ID"
save_state VPC_ID "$VPC_ID"
save_state AZ "$AZ"
save_state SUBNET_ID "$SUBNET_ID"

# ---- 安全组 ----
SG_NAME="${PROJECT_TAG}-sg"
SG_ID="$(aws ec2 describe-security-groups \
  --filters "Name=group-name,Values=$SG_NAME" "Name=vpc-id,Values=$VPC_ID" \
  --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || echo None)"
if [ "$SG_ID" = "None" ] || [ -z "$SG_ID" ]; then
  log "创建安全组 $SG_NAME ..."
  SG_ID="$(aws ec2 create-security-group \
    --group-name "$SG_NAME" --vpc-id "$VPC_ID" \
    --description "ENA Express demo - intra-SG traffic only, no public ingress" \
    --tag-specifications "ResourceType=security-group,Tags=[{Key=Project,Value=$PROJECT_TAG}]" \
    --query 'GroupId' --output text)"
  # 自引用规则：仅允许同一安全组成员之间互访（性能测试与 SRD 需要）
  aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
    --protocol -1 --source-group "$SG_ID" >/dev/null
  ok "安全组已创建: $SG_ID（仅允许组内互访，无公网入站）"
else
  ok "复用已存在安全组: $SG_ID"
fi
save_state SG_ID "$SG_ID"

# ---- IAM 角色 + 实例配置文件（用于 SSM）----
ROLE_NAME="${PROJECT_TAG}-ssm-role"
PROFILE_NAME="${PROJECT_TAG}-ssm-profile"
if ! aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  log "创建 IAM 角色 $ROLE_NAME ..."
  TRUST='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
  aws iam create-role --role-name "$ROLE_NAME" \
    --assume-role-policy-document "$TRUST" \
    --tags "Key=Project,Value=$PROJECT_TAG" >/dev/null
  aws iam attach-role-policy --role-name "$ROLE_NAME" \
    --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore >/dev/null
  ok "IAM 角色已创建并附加 AmazonSSMManagedInstanceCore"
else
  ok "复用已存在 IAM 角色: $ROLE_NAME"
fi
if ! aws iam get-instance-profile --instance-profile-name "$PROFILE_NAME" >/dev/null 2>&1; then
  aws iam create-instance-profile --instance-profile-name "$PROFILE_NAME" \
    --tags "Key=Project,Value=$PROJECT_TAG" >/dev/null
  aws iam add-role-to-instance-profile --instance-profile-name "$PROFILE_NAME" \
    --role-name "$ROLE_NAME" >/dev/null
  ok "实例配置文件已创建: $PROFILE_NAME"
  log "等待实例配置文件在 IAM 中生效 (10s) ..."
  sleep 10
else
  ok "复用已存在实例配置文件: $PROFILE_NAME"
fi
save_state ROLE_NAME "$ROLE_NAME"
save_state PROFILE_NAME "$PROFILE_NAME"

ok "==== 网络与 IAM 准备完成 ===="
