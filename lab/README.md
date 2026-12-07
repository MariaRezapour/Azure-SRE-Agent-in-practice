# The lab

A small, cheap lab for the scenarios in this repo, deployed with Bicep.

![Lab architecture](lab-architecture.png)

## What it deploys

Everything both sessions need: **Azure Monitoring from Zero to Automated** and
**KQL Without Fear**.

| Resource | Used for |
|----------|----------|
| Log Analytics workspace `law-monitor-lab` | Everything lands here |
| Data collection rule `dcr-monitor-lab` | Per-drive disk, CPU (total and per process), memory, Windows errors, shutdown events (1074, 6006, 6008), scheduled-task events, new processes with their command line (4688) |
| Windows VM `vm-win` (Standard_D2s_v5) with the Azure Monitor Agent | Heartbeats, counters and events. A one-time Run Command turns on the Task Scheduler log and process auditing, so the agent can find the cause from the logs instead of running commands inside a busy VM |
| A small C: drive (30 GB) and an empty 128 GB data disk (E:) | Makes the `_Total` trap visible |
| VNet `vnet-lab` with an NSG, no public IP | Connect with Run Command, not RDP |
| Daily shutdown at 19:00 | So a forgotten lab doesn't cost money all night |
| Activity Log → the lab workspace (optional) | `AzureActivity` queries |
| Alerts: disk below 10% on any drive, CPU above 85% (optional) | From log to alert, and the SRE Agent scenario |
| Azure Policy initiative on the resource group (optional) | New Windows VMs get the agent and the DCR automatically |

The Policy uses the built-in initiative *Configure Windows machines to run Azure Monitor
Agent and associate them to a Data Collection Rule*. Assigning it needs **Owner** or
**User Access Administrator** on the subscription. Add `deployPolicy=false` if you don't
have that.

## Deploy

In Cloud Shell (Bash), from this `lab` folder:

```bash
az deployment sub create --name monitor-lab --location swedencentral \
  --template-file main.bicep \
  --parameters adminPassword='<a strong password>' alertEmail='<your email>'
```

If your subscription already sends its Activity Log to a workspace, add
`connectActivityLog=false` and query `AzureActivity` there instead.

Data starts arriving about 10–15 minutes after the deployment finishes.

### If the deployment fails

| Error | Fix |
|-------|-----|
| `SkuNotAvailable` or `AllocationFailed` | No capacity for that VM size, or your subscription can't use it. Add `vmSize='<another size>'`. List the sizes you can use: `az vm list-skus -l <region> --size Standard_D2 --all --query "[?restrictions[0]==null].name" -o tsv` |
| `Disk vm-win-data already exists` | A failed VM left its disks behind. Delete unattached disks: `az disk list -g rg-monitor-lab --query "[?diskState=='Unattached'].id" -o tsv \| xargs -r az disk delete --yes --ids` |
| Activity Log setting: `ResourceNotFound` | An old subscription setting points to a deleted workspace. `az monitor diagnostic-settings subscription delete --name activity-log-to-lab-workspace --yes`, then deploy again |
| DCR: `InvalidOutputTable` (`Microsoft-Perf` / `Microsoft-Event` not available) | The template now waits for these tables, so this should be rare. If you still see it, the workspace was just restored after a delete: wait 5 minutes and run the same deploy command again |
| `InvalidDeploymentLocation`: the deployment already exists in another location | A deployment name can only be used in one region. Delete the old record (`az deployment sub delete --name monitor-lab`, no resources are deleted) or use a new name |
| Moving to another region | Delete the resource group first (`az group delete -n rg-monitor-lab --yes`) and use a new deployment name |

## Show the Policy at work

Create a second VM in the same resource group, with a system-assigned identity
(the policy only acts on VMs that have one), and don't touch it:

```bash
az vm create -g rg-monitor-lab -n vm-policy-demo --image Win2022Datacenter \
  --size Standard_B2s --admin-username labadmin --admin-password '<a strong password>' \
  --vnet-name vnet-lab --subnet snet-vms --public-ip-address "" --nsg "" \
  --assign-identity [system]
```

After about 15–30 minutes, check: **vm-policy-demo → Extensions + applications** shows
`AzureMonitorWindowsAgent`, and `Heartbeat` has rows from `vm-policy-demo`.

## Scenario: the Friday-evening change (Azure SRE Agent)

A colleague "troubleshoots" `vm-win` on a Friday evening and forgets two things: a
diagnostics script that keeps the CPU busy, and a temporary NSG rule that allows RDP
from anywhere. At night the CPU alert fires. The SRE Agent has to find **which process**,
**when it started**, **who started it** (Run Command in the Activity Log), and notice the
risky NSG rule on the way. Then it proposes the fixes, and a human approves them.

Create the problem (the agent does the rest):

```bash
bash break.sh
```

Then ask the agent: *"Why is the CPU on vm-win so high, and what changed?"*

Clues the agent can use:

| Clue | Where |
|------|-------|
| CPU near 100% | Platform metric *Percentage CPU*, `Perf` |
| Which process | `Perf`, counter `% Processor Time` of object `Process` |
| When and who | `AzureActivity`: `runCommand/action` and `securityRules/write` |

Notes:
- The VM has no public IP, so the RDP rule is not a real exposure in this lab.
- If you switch to a B-series size, it runs on CPU credits: when they run out, the CPU
  is capped and the alert may stop firing. Check the metric *CPU Credits Remaining*.
- The VM shuts down at 19:00 (see `shutdownTime`), which also stops the scenario.

## Cost

Roughly a few euros a day while the VM runs (a D2s_v5 VM, two small disks, and a
workspace with little data). The VM shuts down every evening. Stop it yourself after practising: `az vm deallocate -g rg-monitor-lab -n vm-win` (a deallocated VM costs nothing for compute, only for its disks). Check
**Cost Management** after the first day.

## Clean up

```bash
az monitor log-analytics workspace delete -g rg-monitor-lab -n law-monitor-lab --force --yes
az group delete --name rg-monitor-lab --yes
az monitor diagnostic-settings subscription delete --name activity-log-to-lab-workspace --yes
```

The first command deletes the workspace for good. Without `--force` it is kept for
14 days, and your next deployment brings the old one back. The last command removes
the Activity Log setting, which lives on the subscription, not in the resource group.
