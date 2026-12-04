# Azure SRE Agent in practice: the 2 a.m. Agent

A production VM hits 100% CPU at 2 a.m. Nobody is awake, but an AI agent is.
In this scenario you break a lab VM on purpose, let the **Azure SRE Agent** find out
why, and decide how much power it gets to fix it.

> Last tested: December 2026, Azure SRE Agent (generally available since March 2026)

![The lab, the agent and you](images/overview.svg)

**You will learn to:**

- Create an SRE Agent and choose its region, model and permission level
- Connect it to your logs and to one resource group, and nothing more
- Let it investigate a real incident and read what it finds
- Control it with **two locks**: permissions (RBAC) and approval (Review mode)
- Find every action it took in the Activity Log

## The story

![Friday's quick fix, Saturday's 2 a.m. alarm](images/timeline.svg)

**Friday, 17:30.** Users report that the app on `vm-win` is slow. A colleague wants
performance data from the whole weekend, so he uses **Run Command** to create a scheduled
task, **Friday-Diagnostics**, that runs a small data-collection script.
He also wants to check the results from home on Saturday, but RDP is blocked from outside.
So he adds a **"temporary" NSG rule** that opens RDP (port 3389) to the internet.

**Friday, 18:00.** He goes home. What he didn't notice: his script has a bug, an endless loop
that keeps every CPU core busy. And the "temporary" rule is still open.

**Saturday, 02:07.** The CPU has been at 100% for hours, and the alert fires.
Nobody is awake, but the SRE Agent is. The rest of this guide is what happens next.

> In this lab, `break.sh` does exactly what the colleague did: it creates the
> Friday-Diagnostics task with the buggy loop and adds the RDP rule. The lab VM has no
> public IP, so the open port is not a real risk here.

## What you need

| | |
|---|---|
| Subscription | A test subscription where you are **Owner** (a Visual Studio / MCT subscription works) |
| Shell | Azure Cloud Shell (Bash), nothing to install |
| Agent region | Check that you can create an agent in a supported region at [sre.azure.com](https://sre.azure.com). This guide uses **Sweden Central** |
| Cost | The lab VM costs a few euros a day while it runs. The agent has an always-on charge per agent plus model usage; new customers get the always-on charge waived for 30 days. **Delete everything when you finish** (see Clean up) |

## Step 1 · Deploy the lab

In Cloud Shell:

```bash
git clone https://github.com/MariaRezapour/Azure-SRE-Agent-in-practice.git
cd Azure-SRE-Agent-in-practice/lab

az account set --subscription "<your subscription ID>"
az account show -o table
```

Preview what will be created (this changes nothing):

```bash
az deployment sub what-if --location swedencentral --template-file main.bicep \
  --parameters adminPassword='<a strong password>' alertEmail='<your email>'
```

Deploy (about 10 minutes):

```bash
az deployment sub create --name monitor-lab --location swedencentral \
  --template-file main.bicep \
  --parameters adminPassword='<a strong password>' alertEmail='<your email>'
```

It creates `rg-monitor-lab` with `vm-win` (Standard_D2s_v5), `nsg-vms`, the workspace
`law-monitor-lab`, a data collection rule (including **CPU per process**), the CPU and
disk alerts, and the Activity Log connection. Details: [lab/README.md](lab/README.md).

**Two things right after the deployment:**

1. **Verify your email.** Azure Monitor sends a one-time code to the alert email.
   Enter it within 30 minutes: **Monitor › Alerts › Action groups › ag-monitor-lab**.
   Without it, no alert emails arrive.
2. **Wait about 15 minutes**, then check that data arrives. In `law-monitor-lab` › **Logs**:

```kusto
Heartbeat
| summarize LastSeen = max(TimeGenerated) by Computer
```

`vm-win` should appear. If the deployment failed, see the troubleshooting table in
[lab/README.md](lab/README.md#if-the-deployment-fails): VM size not available,
a workspace that came back after a delete, tables not ready yet.

## Step 2 · Create the agent

Go to [sre.azure.com](https://sre.azure.com) (or search **Azure SRE Agent** in the
portal) and select **Create agent**.

| Field | Choose | Why |
|---|---|---|
| Subscription | Your test subscription | |
| Resource group | New: `rg-sre-agent` | Separate from the lab, so deleting the lab keeps the agent |
| Name | `sre-agent-demo` | |
| Region | **Sweden Central** | Where the agent lives. It **can't be moved** later, but it can manage resources in any region |
| Model provider | The one labelled **EU Data Boundary** (Azure OpenAI in this guide) | Your data stays in the EU |
| Managed identity | Create new | The agent's own identity: every action it takes is audited under it |
| Application Insights | Create new | The agent's own telemetry, not your VM's data |
| **Permission level** | **Reader** for this guide | **Fixed at creation.** Reader investigates and proposes; Privileged can also act. Later you add roles in IAM instead |

> Want your own names for the workspace and Application Insights? Create them first
> and pick **existing** in the wizard. The ones the wizard creates can't be renamed.

When it shows **Succeeded**, select **Done and go to agent**: that opens the chat.
Check **Settings › Basics**: the agent mode should be **Review**.

## Step 3 · Connect it to the lab, and nothing more

**Logs.** **Build + setup › Extensions › Connectors › Add connector › Log Analytics
Workspace**. Name it `lab-logs-connector` and pick `law-monitor-lab` in `rg-monitor-lab`.
The agent assigns itself **Log Analytics Reader** on the workspace.

**Resources.** **Build + setup › Context › Managed resources › Add resource group** ›
`rg-monitor-lab`. It gets read access to everything in the group.

Test it in a new chat:

```text
List the resources in rg-monitor-lab and tell me if vm-win is healthy.
```

> Every connector sends more of your data to the model. Connect only what the
> agent needs. Here: one workspace, one resource group.

## Step 4 · Break it

Back in Cloud Shell, in the `lab` folder:

```bash
bash break.sh
```

It only **creates** the problem, like the careless colleague:

1. Through **Run Command** it creates a scheduled task, **Friday-Diagnostics**, that
   keeps both CPU cores busy.
2. It adds the NSG rule **Allow-RDP-Temp**: port 3389 from anywhere. The lab VM has
   no public IP, so this is not a real exposure here. In production it would be.

About 10 minutes later the **CPU alert** fires and you get an email.

## Step 5 · Ask the agent

In a new chat:

```text
Why is the CPU on vm-win so high, and what changed?
```

In our run it found, on its own:

| Finding | Where it came from |
|---|---|
| CPU from about 0.5% to 100% within one minute | Platform metric Percentage CPU |
| PowerShell using both vCPUs; Defender and the monitoring agent not involved | `Perf`, the per-process counter in the DCR |
| A Run Command by an admin one minute before the spike | `AzureActivity` |

And it said: *"The first command is the leading trigger, not a confirmed cause."*
It reports what the evidence shows and what it doesn't.

Now ask it to look closer, for example *"What did that Run Command start?"*. To look
inside the VM it needs Run Command, so it asks you: **Approve** or **Deny**. You approve,
and it still can't act: it is on **Reader**. It hands you the command, or asks for more
access. That's the wall.

## Step 6 · Open the second lock

![Two locks, both yours](images/two-locks.svg)

**Approval is not permission.** Review mode decides whether it asks first. RBAC decides
what it may do. Give it exactly the two roles this fix needs, on the lab resource group
only.

In the portal: **rg-monitor-lab › Access control (IAM) › Add role assignment** ›
**Virtual Machine Contributor** › Members: **Managed identity** › the agent's identity
(`sre-agent-demo-…`) › **Review + assign**. Repeat for **Network Contributor**.

Or in Cloud Shell:

```bash
AGENT_RG="rg-sre-agent"   # the agent's resource group
AGENT_MI=$(az identity list -g "$AGENT_RG" --query "[0].principalId" -o tsv)
RG_ID=$(az group show -n rg-monitor-lab --query id -o tsv)

for ROLE in "Virtual Machine Contributor" "Network Contributor"; do
  az role assignment create --assignee-object-id "$AGENT_MI" \
    --assignee-principal-type ServicePrincipal --role "$ROLE" --scope "$RG_ID"
done
```

Roles can take a few minutes to apply. Not Contributor on everything: least privilege.

## Step 7 · Let it fix, with your Approve

```text
I gave you Virtual Machine Contributor and Network Contributor on rg-monitor-lab.
Please stop the high CPU on vm-win and whatever starts it.
```

Read each proposed action before you approve it. In our run it:

1. Found the scheduled task **Friday-Diagnostics** behind the busy processes
2. **Disabled the task first**, so nothing would start the loops again
3. **Checked again** that exactly the expected processes and parents were running
4. Only then stopped them, and would have stopped **nothing** if a check had failed

Check the result: **vm-win › Monitoring › Metrics › Percentage CPU** drops back near zero.

## Step 8 · Ask wide

When you ask about CPU, the agent never mentions the open RDP port: a port doesn't
use CPU. A narrow question gets a narrow answer. Ask wide:

```text
What else changed in rg-monitor-lab in the last 2 hours?
```

It finds **Allow-RDP-Temp**. Ask it to remove the rule and approve.

## Step 9 · Who did what?

In `law-monitor-lab` › **Logs**:

```kusto
AzureActivity
| where TimeGenerated > ago(1d)
| where OperationNameValue has_any ("runCommand", "securityRules")
| project TimeGenerated, Caller, OperationNameValue, ActivityStatusValue
| order by TimeGenerated asc
```

You see the "colleague's" Run Command and NSG change under your account, and every
action of the agent under **its own identity**. No identity of its own, no audit trail.

## Clean up

```bash
# the lab: the workspace first, for good (otherwise it is kept for 14 days)
az monitor log-analytics workspace delete -g rg-monitor-lab -n law-monitor-lab --force --yes
az group delete -n rg-monitor-lab --yes
az monitor diagnostic-settings subscription delete --name activity-log-to-lab-workspace --yes

# the agent: stopping it does not stop its always-on charge, deleting does
az group delete -n rg-sre-agent --yes
```

If you keep the agent and deploy the lab again later, its roles on the old resource
group are gone: add the connector, the managed resource group and the two roles again.

## Things nobody told me

| | |
|---|---|
| The permission level is set at creation | Reader or Privileged can't be switched later. Add roles in IAM |
| Run Command counts as a write | Even a read-only check inside the VM needs Approve in Review mode |
| The wizard names its own workspace | It can't be renamed. Create yours first and pick existing |
| What can it see? | Managed Identities › the agent's identity › Azure role assignments. Or ask it |
| Two workspaces | The agent's own telemetry vs your VM data. Don't mix them up |
| Autonomous mode | Response plans and scheduled tasks default to Autonomous. Set them to Review |

## Five rules before an agent touches production

1. **Its own identity.** Never a shared account.
2. **The smallest scope.** One resource group, only the roles it needs.
3. **Deny policies as hard walls.** They stop the agent too.
4. **A human approves every action.** Review mode, until you trust it.
5. **The Activity Log is your audit trail.** Check it every Monday.

And before all five: clean up your alerts. The agent amplifies what you already have.

## Try your own scenario

- Fill the C: drive and ask why the disk alert fired
- Stop a Windows service and ask why the app is down
- Add a Deny policy (**Allowed virtual machine size SKUs**) and ask the agent to resize
  the VM: watch Policy say no
- Connect the **Incidents** source so the CPU alert starts the investigation by itself

## Related

The monitoring foundations this scenario builds on (the four kinds of data, the DCR,
KQL): [Azure-Monitor-in-practice](https://github.com/MariaRezapour/Azure-Monitor-in-practice).

## References

- [Azure SRE Agent documentation](https://learn.microsoft.com/azure/sre-agent/)
- [Run modes: Review and Autonomous](https://learn.microsoft.com/azure/sre-agent/run-modes)
- [Permissions](https://learn.microsoft.com/azure/sre-agent/permissions)
- [Billing for Azure SRE Agent](https://learn.microsoft.com/azure/sre-agent/pricing-billing)
