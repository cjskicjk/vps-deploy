#!/bin/bash
# VPS 版抢容量脚本：反复 Apply stack，直到成功（限流自动等待）
# 前置：~/.oci/config 已配好，oci 在 ~/.oci-venv/bin/oci
OCI=~/.oci-venv/bin/oci
STACK_NAME="instance-20261129-1914"
TENANCY=$(grep -i '^tenancy' ~/.oci/config | cut -d= -f2 | tr -d ' ')

STACK_ID=$($OCI resource-manager stack list --compartment-id "$TENANCY" \
  --display-name "$STACK_NAME" --query 'data[0].id' --raw-output)
echo "[$(date '+%F %T')] stack: $STACK_ID"

while true; do
  JOB=$($OCI resource-manager job create-apply-job --stack-id "$STACK_ID" \
    --execution-plan-strategy AUTO_APPROVED --query 'data.id' --raw-output 2>/dev/null)
  if [ -z "$JOB" ]; then echo "[$(date '+%T')] 被限流，60 秒后重试"; sleep 60; continue; fi
  echo "[$(date '+%T')] apply job: $JOB"
  while true; do
    STATUS=$($OCI resource-manager job get --job-id "$JOB" \
      --query 'data."lifecycle-state"' --raw-output 2>/dev/null)
    echo "  status: $STATUS"
    if [ "$STATUS" = "SUCCEEDED" ]; then echo "抢到了！实例已创建"; exit 0; fi
    if [ "$STATUS" = "FAILED" ] || [ "$STATUS" = "CANCELED" ]; then break; fi
    sleep 30
  done
  echo "  没容量，60 秒后重试"
  sleep 60
done
