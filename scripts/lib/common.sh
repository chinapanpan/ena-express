#!/usr/bin/env bash
# =============================================================================
# common.sh — ENA Express Demo 公共函数库
# 被所有 scripts/*.sh 通过 `source` 引入。不直接执行。
# =============================================================================
set -euo pipefail

# ---- 路径解析（无论从哪里调用都能定位项目根目录） --------------------------
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(dirname "$LIB_DIR")"
PROJECT_ROOT="$(dirname "$SCRIPTS_DIR")"
STATE_DIR="$PROJECT_ROOT/state"
RESULTS_DIR="$PROJECT_ROOT/results"
STATE_FILE="$STATE_DIR/resources.env"

mkdir -p "$STATE_DIR" "$RESULTS_DIR"

# ---- 颜色与日志 -------------------------------------------------------------
if [ -t 1 ]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'; C_BLU=$'\033[34m'; C_RST=$'\033[0m'
else
  C_RED=""; C_GRN=""; C_YEL=""; C_BLU=""; C_RST=""
fi
log()  { echo "${C_BLU}[INFO]${C_RST} $*"; }
ok()   { echo "${C_GRN}[ OK ]${C_RST} $*"; }
warn() { echo "${C_YEL}[WARN]${C_RST} $*" >&2; }
err()  { echo "${C_RED}[FAIL]${C_RST} $*" >&2; }
die()  { err "$*"; exit 1; }

# ---- 加载配置 ---------------------------------------------------------------
load_config() {
  if [ -f "$PROJECT_ROOT/config.env" ]; then
    # shellcheck disable=SC1091
    source "$PROJECT_ROOT/config.env"
  else
    warn "未找到 config.env，使用 config.env.example 的默认值。"
    warn "建议执行: cp config.env.example config.env"
    # shellcheck disable=SC1091
    source "$PROJECT_ROOT/config.env.example"
  fi
  # REGION 兜底：用 CLI 当前默认 Region
  if [ -z "${REGION:-}" ]; then
    REGION="$(aws configure get region 2>/dev/null || true)"
    [ -z "$REGION" ] && REGION="${AWS_DEFAULT_REGION:-}"
    [ -z "$REGION" ] && die "未设置 REGION，且 AWS CLI 无默认 Region。请在 config.env 中设置 REGION。"
  fi
  export AWS_DEFAULT_REGION="$REGION"
  export AWS_PAGER=""   # 禁用交互式分页，Agent 友好
}

# ---- 状态文件读写（保存创建的资源 ID，供后续脚本与清理使用） ---------------
save_state() {  # save_state KEY VALUE
  local key="$1" val="$2"
  touch "$STATE_FILE"
  grep -v "^export ${key}=" "$STATE_FILE" > "${STATE_FILE}.tmp" 2>/dev/null || true
  mv "${STATE_FILE}.tmp" "$STATE_FILE"
  echo "export ${key}=\"${val}\"" >> "$STATE_FILE"
}
load_state() {
  [ -f "$STATE_FILE" ] && { source "$STATE_FILE"; } || true
}

# ---- AWS 通用封装 -----------------------------------------------------------
account_id() { aws sts get-caller-identity --query Account --output text; }

# 动态解析最新 Amazon Linux 2023 AMI（不硬编码 AMI ID）
resolve_ami() {
  if [ -n "${AMI_ID:-}" ]; then echo "$AMI_ID"; return; fi
  local param
  case "${ARCH:-arm64}" in
    arm64)  param="/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64" ;;
    x86_64) param="/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64" ;;
    *) die "未知 ARCH=$ARCH（应为 arm64 或 x86_64）" ;;
  esac
  aws ssm get-parameter --name "$param" --query 'Parameter.Value' --output text
}

# 选择支持目标实例类型的 AZ（若 config 未指定）
resolve_az() {
  if [ -n "${AZ:-}" ]; then echo "$AZ"; return; fi
  aws ec2 describe-instance-type-offerings \
    --location-type availability-zone \
    --filters "Name=instance-type,Values=${INSTANCE_TYPE}" \
    --query 'InstanceTypeOfferings[0].Location' --output text
}

# 解析 VPC（默认 VPC 兜底）
resolve_vpc() {
  if [ -n "${VPC_ID:-}" ]; then echo "$VPC_ID"; return; fi
  aws ec2 describe-vpcs --filters "Name=isDefault,Values=true" \
    --query 'Vpcs[0].VpcId' --output text
}

# 解析子网（在指定 VPC + AZ 内选一个）
resolve_subnet() {  # resolve_subnet VPC_ID AZ
  if [ -n "${SUBNET_ID:-}" ]; then echo "$SUBNET_ID"; return; fi
  aws ec2 describe-subnets \
    --filters "Name=vpc-id,Values=$1" "Name=availability-zone,Values=$2" \
    --query 'Subnets[0].SubnetId' --output text
}

# 等待 SSM 受管实例上线
wait_ssm_online() {  # wait_ssm_online INSTANCE_ID [timeout_sec]
  local iid="$1" timeout="${2:-300}" elapsed=0
  log "等待实例 $iid 在 SSM 上线 (最多 ${timeout}s)..."
  while [ "$elapsed" -lt "$timeout" ]; do
    local status
    status="$(aws ssm describe-instance-information \
      --filters "Key=InstanceIds,Values=$iid" \
      --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null || echo None)"
    if [ "$status" = "Online" ]; then ok "实例 $iid 已在 SSM 上线"; return 0; fi
    sleep 10; elapsed=$((elapsed+10))
  done
  die "实例 $iid 在 ${timeout}s 内未在 SSM 上线"
}

# 通过 SSM 在实例上执行命令并等待结果，回显输出
ssm_run() {  # ssm_run INSTANCE_ID "command" [timeout_sec]
  local iid="$1" cmd="$2" timeout="${3:-300}"
  local cmd_id
  # 用 JSON 文件传参，避免 shorthand 解析器被 $()/[]/逗号/引号 等字符破坏
  local pfile
  pfile="$(mktemp)"
  CMD="$cmd" python3 - "$pfile" <<'PYEOF'
import json, os, sys
with open(sys.argv[1], "w") as f:
    json.dump({"commands": [os.environ["CMD"]]}, f)
PYEOF
  cmd_id="$(aws ssm send-command \
    --instance-ids "$iid" \
    --document-name "AWS-RunShellScript" \
    --comment "ena-express-demo" \
    --timeout-seconds "$timeout" \
    --parameters "file://$pfile" \
    --query 'Command.CommandId' --output text)"
  rm -f "$pfile"
  # 轮询完成
  local status elapsed=0
  while :; do
    status="$(aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$iid" \
      --query 'Status' --output text 2>/dev/null || echo Pending)"
    case "$status" in
      Success) break ;;
      Failed|Cancelled|TimedOut)
        aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$iid" \
          --query 'StandardErrorContent' --output text >&2 || true
        die "SSM 命令在 $iid 上执行失败 (status=$status)" ;;
    esac
    sleep 5; elapsed=$((elapsed+5))
    [ "$elapsed" -gt "$timeout" ] && die "SSM 命令超时 ($iid)"
  done
  aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$iid" \
    --query 'StandardOutputContent' --output text
}

# 获取实例主私有 IP
instance_private_ip() {  # instance_private_ip INSTANCE_ID
  aws ec2 describe-instances --instance-ids "$1" \
    --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text
}

# 获取实例主网卡 ENI ID
instance_primary_eni() {  # instance_primary_eni INSTANCE_ID
  aws ec2 describe-instances --instance-ids "$1" \
    --query 'Reservations[0].Instances[0].NetworkInterfaces[?Attachment.DeviceIndex==`0`].NetworkInterfaceId | [0]' \
    --output text
}

# 读取某网卡的 ENA Express (SRD) 设置
get_ena_srd() {  # get_ena_srd ENI_ID
  aws ec2 describe-network-interfaces --network-interface-ids "$1" \
    --query 'NetworkInterfaces[0].Attachment.EnaSrdSpecification' --output json
}
