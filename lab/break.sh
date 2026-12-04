#!/usr/bin/env bash
# Scenario: "The Friday-evening change"
#
# Plays a colleague who "troubleshoots" vm-win and forgets two things:
#   1. A diagnostics script, started with Run Command, that keeps the CPU busy.
#   2. A temporary NSG rule that allows RDP (3389) from anywhere.
#
# This script only CREATES the problem. Finding the cause and fixing it is the
# SRE Agent's job. The lab VM has no public IP, so the RDP rule is not a real
# exposure here; in production it would be.
#
# Usage (Cloud Shell, Bash, from the lab folder):
#   bash break.sh [resource-group] [vm-name] [nsg-name]

set -euo pipefail

RG="${1:-rg-monitor-lab}"
VM="${2:-vm-win}"
NSG="${3:-nsg-vms}"

echo "Subscription: $(az account show --query name -o tsv)"
echo "Target: $VM in $RG"

# The VM must be running for Run Command to work.
STATE=$(az vm get-instance-view -g "$RG" -n "$VM" \
  --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus" -o tsv)
if [[ "$STATE" != "VM running" ]]; then
  echo "Starting $VM (state: $STATE)..."
  az vm start -g "$RG" -n "$VM"
fi

# 1. The forgotten diagnostics script.
# A scheduled task keeps it running after Run Command finishes. It starts one busy
# loop per vCPU, so the whole VM sits near 100%.
SCRIPT_FILE=$(mktemp --suffix=.ps1)
cat > "$SCRIPT_FILE" <<'PS1'
$cmd = '$n = [Environment]::ProcessorCount; 1..$n | ForEach-Object { Start-Job { while ($true) {} } } | Out-Null; while ($true) { Start-Sleep 60 }'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -Command `"$cmd`""
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Days 3)
Register-ScheduledTask -TaskName 'Friday-Diagnostics' -Action $action -Settings $settings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask -TaskName 'Friday-Diagnostics'
Write-Output "Friday-Diagnostics started"
PS1

echo "1/2 Starting the 'diagnostics' script with Run Command..."
az vm run-command invoke -g "$RG" -n "$VM" \
  --command-id RunPowerShellScript --scripts @"$SCRIPT_FILE" \
  --query "value[0].message" -o tsv
rm -f "$SCRIPT_FILE"

# 2. The forgotten "temporary" RDP rule.
echo "2/2 Opening RDP to anywhere on $NSG..."
az network nsg rule create -g "$RG" --nsg-name "$NSG" -n Allow-RDP-Temp \
  --priority 100 --direction Inbound --access Allow --protocol Tcp \
  --source-address-prefixes '*' --destination-port-ranges 3389 \
  --description "temp for troubleshooting" -o none

echo
echo "Done. The CPU alert should fire in about 10 minutes."
echo "Then ask the agent: \"Why is the CPU on $VM so high, and what changed?\""
