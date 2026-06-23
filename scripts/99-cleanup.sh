#!/usr/bin/env bash
# =============================================================================
# 99-cleanup.sh — 清理本 Demo 创建的所有资源（按 Project 标签 / state 文件）
# 删除顺序: 实例 -> 等待终止 -> 安全组 -> 实例配置文件 -> IAM 角色
# 幂等: 资源不存在时跳过，不报错。
# =============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
load_state

log "==== 清理 ENA Express Demo 资源 (Project=$PROJECT_TAG) ===="

# 1) 终止实例（优先用标签查找，兜底用 state 文件）
IIDS="$(aws ec2 describe-instances \
  --filters "Name=tag:Project,Values=$PROJECT_TAG" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text 2>/dev/null || true)"
[ -z "$IIDS" ] && IIDS="${SERVER_ID:-} ${CLIENT_ID:-}"
IIDS="$(echo "$IIDS" | tr -s ' ' '\n' | grep -E '^i-' | sort -u | tr '\n' ' ' || true)"
if [ -n "${IIDS// /}" ]; then
  log "终止实例: $IIDS"
  aws ec2 terminate-instances --instance-ids $IIDS >/dev/null
  log "等待实例完全终止 ..."
  aws ec2 wait instance-terminated --instance-ids $IIDS
  ok "实例已终止"
else
  log "无运行中的实例需要终止"
fi

# 2) 删除安全组（实例终止后 ENI 释放才可删，重试几次）
SG_TO_DEL="${SG_ID:-}"
[ -z "$SG_TO_DEL" ] && SG_TO_DEL="$(aws ec2 describe-security-groups \
  --filters "Name=tag:Project,Values=$PROJECT_TAG" \
  --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || echo None)"
if [ -n "$SG_TO_DEL" ] && [ "$SG_TO_DEL" != "None" ]; then
  for i in 1 2 3 4 5 6; do
    if aws ec2 delete-security-group --group-id "$SG_TO_DEL" >/dev/null 2>&1; then
      ok "安全组已删除: $SG_TO_DEL"; break
    fi
    log "安全组仍被占用，等待 ENI 释放 (重试 $i/6) ..."; sleep 15
  done
fi

# 3) 删除实例配置文件与 IAM 角色
PROF="${PROFILE_NAME:-${PROJECT_TAG}-ssm-profile}"
ROLE="${ROLE_NAME:-${PROJECT_TAG}-ssm-role}"
if aws iam get-instance-profile --instance-profile-name "$PROF" >/dev/null 2>&1; then
  aws iam remove-role-from-instance-profile --instance-profile-name "$PROF" --role-name "$ROLE" >/dev/null 2>&1 || true
  aws iam delete-instance-profile --instance-profile-name "$PROF" >/dev/null 2>&1 || true
  ok "实例配置文件已删除: $PROF"
fi
if aws iam get-role --role-name "$ROLE" >/dev/null 2>&1; then
  aws iam detach-role-policy --role-name "$ROLE" \
    --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore >/dev/null 2>&1 || true
  aws iam delete-role --role-name "$ROLE" >/dev/null 2>&1 || true
  ok "IAM 角色已删除: $ROLE"
fi

# 4) 清空本地 state
if [ -f "$STATE_FILE" ]; then
  rm -f "$STATE_FILE"
  ok "本地状态文件已清空: $STATE_FILE"
fi

ok "==== 清理完成 ===="
log "提示: results/ 下的测试结果已保留，如需删除请手动 rm -rf results/"
