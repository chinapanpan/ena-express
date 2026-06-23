#!/usr/bin/env bash
# =============================================================================
# 02-launch-instances.sh — 启动两台 EC2 实例（server + client）
# 两台实例放在同一子网/同一 AZ，同一安全组，使用 SSM 角色（无 SSH 密钥）。
# 启动时 ENA Express 默认关闭（baseline）；后续用 05-toggle 脚本开启做对照。
# 这样同一对硬件即可完成"普通 EC2"与"带 ENA Express"的 A/B 对比，更科学也更省钱。
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
load_state

[ -z "${SUBNET_ID:-}" ] && die "未找到网络状态，请先运行 01-setup-network.sh"
[ -z "${SG_ID:-}" ]     && die "未找到安全组，请先运行 01-setup-network.sh"

log "==== 启动 2 台实例 ($INSTANCE_TYPE @ $AZ) ===="
AMI="$(resolve_ami)"
ok "AMI=$AMI  Subnet=$SUBNET_ID  SG=$SG_ID  Profile=$PROFILE_NAME"

launch_one() {  # launch_one ROLE_NAME(server|client)
  local role="$1"
  local name="${PROJECT_TAG}-${role}"
  local iid
  iid="$(aws ec2 run-instances \
    --image-id "$AMI" \
    --instance-type "$INSTANCE_TYPE" \
    --subnet-id "$SUBNET_ID" \
    --security-group-ids "$SG_ID" \
    --iam-instance-profile "Name=$PROFILE_NAME" \
    --metadata-options 'HttpTokens=required,HttpEndpoint=enabled' \
    --tag-specifications \
      "ResourceType=instance,Tags=[{Key=Name,Value=$name},{Key=Project,Value=$PROJECT_TAG},{Key=Role,Value=$role}]" \
    --query 'Instances[0].InstanceId' --output text)"
  echo "$iid"
}

SERVER_ID="$(launch_one server)"; ok "Server 实例: $SERVER_ID"
CLIENT_ID="$(launch_one client)"; ok "Client 实例: $CLIENT_ID"
save_state SERVER_ID "$SERVER_ID"
save_state CLIENT_ID "$CLIENT_ID"

log "等待实例进入 running ..."
aws ec2 wait instance-running --instance-ids "$SERVER_ID" "$CLIENT_ID"
ok "两台实例均 running"

SERVER_IP="$(instance_private_ip "$SERVER_ID")"
CLIENT_IP="$(instance_private_ip "$CLIENT_ID")"
SERVER_ENI="$(instance_primary_eni "$SERVER_ID")"
CLIENT_ENI="$(instance_primary_eni "$CLIENT_ID")"
save_state SERVER_IP "$SERVER_IP"
save_state CLIENT_IP "$CLIENT_IP"
save_state SERVER_ENI "$SERVER_ENI"
save_state CLIENT_ENI "$CLIENT_ENI"
ok "Server: $SERVER_ID ($SERVER_IP, $SERVER_ENI)"
ok "Client: $CLIENT_ID ($CLIENT_IP, $CLIENT_ENI)"

log "等待两台实例在 SSM 上线（用于免密管理）..."
wait_ssm_online "$SERVER_ID" 360
wait_ssm_online "$CLIENT_ID" 360

ok "==== 实例启动完成。当前 ENA Express 状态为 baseline（关闭）。 ===="
log "下一步: scripts/03-prepare-instances.sh 安装测试工具"
