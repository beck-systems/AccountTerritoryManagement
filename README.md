# Account Territory Management for Salesforce

Routes every new or re-addressed Account to the right owner, automatically and explainably.
Admins define **territory rules** (segment + country / state / postal code). When no rule
matches, Accounts go to a team **pool** using weighted round robin. A Lightning console lets
admins manage rules and pools, **simulate** routing, **realign** existing Accounts with a
preview-then-apply workflow, and see the full **audit history** of every ownership change.

Built on the Salesforce platform with Apex, Lightning Web Components, Custom Metadata and a
GitHub Actions deployment pipeline.

![The simulator explaining why a Texas address goes to Dana Reyes: three rules checked and rejected with reasons, the fourth matched](images/console-simulator.png)

---

## The business problem

Sales operations teams usually face the same handful of routing problems:

| Problem                                                               | How this project handles it                                                                                 |
| --------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| "New York Accounts go to Dana, Texas to the Central team."            | **Territory rules** by segment, country, state, postal prefix or postal range, evaluated in priority order. |
| "Everything else should be shared fairly across the team."            | **Weighted round robin pools.** A rep with weight 2 receives twice as many Accounts as weight 1.            |
| "Priya is on leave" / "Sam already has 300 Accounts."                 | Pause a rep, or set a **capacity cap**. Deactivated users are skipped automatically.                        |
| "Reps type 'N.Y.', integrations send 'New York', the rule says 'NY'." | **Location aliases** (Custom Metadata) normalize countries and states before comparing.                     |
| "Why did this Account go to the wrong person?"                        | The **simulator** shows every rule checked and the exact reason each one did or did not match.              |
| "We redrew territories. Who moves?"                                   | **Realignment** previews every move, then applies exactly what was reviewed.                                |
| "Don't touch our strategic Accounts."                                 | **Owner lock.** Rules and realignments skip locked Accounts.                                                |
| "Contacts and open deals should follow the Account."                  | **Ownership cascade** moves Contacts and open Opportunities held by the previous owner (configurable).      |
| "Who changed this owner, and when?"                                   | An **append-only assignment log**. Edits are blocked; deletes need a dedicated permission.                  |

### Why not Enterprise Territory Management?

Salesforce's Enterprise Territory Management (ETM) is the right tool for **territory-based
sharing, hierarchies and forecasting**. It assigns Accounts _to territories_ and grants access
through them. It does not set the Account **Owner**, it has no round robin or capacity
balancing, and it does not explain why an Account landed where it did.

Many orgs, especially those with a single-owner model, need ownership routing instead. This
project is that routing layer, and it can run alongside ETM.

---

## How routing works

```mermaid
flowchart TD
    A[Account inserted, or segment / address changed] --> B{Owner locked or<br/>segment blank?}
    B -- yes --> Z[Leave owner as is]
    B -- no --> C[Normalize country, state, postal code<br/>via Location Alias metadata]
    C --> D{First active rule that matches,<br/>lowest priority number first}
    D -- rule assigns a user --> U[Owner = that user]
    D -- rule assigns a pool --> P[Weighted round robin<br/>in that pool]
    D -- no rule matched --> DP[Segment's default pool]
    P -- nobody eligible --> DP
    DP -- someone eligible --> R[Owner = next rep in rotation]
    DP -- nobody eligible / no default pool --> N[Owner unchanged,<br/>logged as Unassigned with the reason]
    U --> L[Audit log + move Contacts and open Opportunities]
    R --> L
```

**Weighted round robin.** Each pool member has a _load_ = assignments received ÷ weight. The
next Account goes to the eligible member with the lowest load. Ties go to whoever has waited
longest. Rotation state lives on each member record, so adding, pausing or removing one rep
never reshuffles the others. A rep who joins later starts level with the team, so they don't
get a burst of Accounts while "catching up".

**Eligible** means the member is active, the Salesforce user is active, and (if a cap is set)
the user owns fewer Accounts than the cap.

---

## The console

The **Territory Management** tab has five areas.

| Tab                    | What admins do there                                                                                                                                                                                                                                                                                               |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Rules**              | Create, edit, activate and delete rules with standard record forms, so validation rules and field security apply. Search and filter by segment. The tab flags rules that are skipped (inactive user or pool) and rules that **can never fire** because an earlier rule already catches everything they would.      |
| **Pools**              | One card per pool showing each rep's status (_Receiving_, _Paused_, _User inactive_, _At capacity_), weight, share of new Accounts, owned vs cap, and last assignment. Warns about segments with no default pool, pools nobody can receive from, and pools nothing routes to.                                      |
| **Simulator**          | Pick a real Account or type a hypothetical address. See the predicted owner, the route (rule → pool → rep), the normalized address, and a line-by-line trace of every rule checked. Uses the same engine as the trigger and saves nothing.                                                                         |
| **Realignment**        | After changing territories: **Preview** runs a batch job that records who _would_ move, with totals per new owner. Accounts already owned by an eligible member of the pool they route to stay put. **Apply** moves exactly those Accounts and skips any that were edited, locked or reassigned since the preview. |
| **Reassign & History** | Look up an Account, see how it got its owner, reassign it (with optional owner lock), and read its full assignment history.                                                                                                                                                                                        |

### A walk through the console

The screenshots below come from a Developer Edition org loaded with the [demo data](#demo-data),
followed by two territory changes: Commercial Illinois and Texas moved to Dana Reyes, and Priya
Natarajan went on leave.

**Rules.** Filtered to Commercial: a state rule, a postal range and the two new Illinois and
Texas rules, evaluated in priority order.

![Rules tab filtered to the Commercial segment](images/console-rules.png)

**Pools.** Weighted shares per rep. Priya is paused, so her share of new Small Business
Accounts drops to 0% and the remaining reps absorb it. Sam has a cap of 8 Accounts.

![Pools tab with four pools, weights, shares, ownership caps and a paused rep](images/console-pools.png)

**Realignment.** With Priya paused, the preview moves only her four pool Accounts and shows who
receives them. Accounts already owned by a rep who is still receiving stay where they are.
Nothing changes until **Apply**.

![Realignment preview: 4 Accounts move from Priya Natarajan to Marcus Chen and Sam Okafor](images/console-realignment.png)

**Reassign & History.** Grand Hotels moved to Dana when the Illinois rule was added. The
history shows the preview and the applied realignment, with the rule that caused it.

![Reassign and History tab for Grand Hotels & Resorts showing its realignment history](images/console-reassign-history.png)

---

## Architecture

```mermaid
flowchart LR
    subgraph Trigger path
        T[AccountTerritoryTrigger] --> H[TerritoryTriggerHandler]
    end
    subgraph Engine
        S[TerritoryAssignmentService]
        M[TerritoryRuleMatcher]
        N[TerritoryLocationNormalizer]
        PA[TerritoryPoolAllocator]
        SEL[TerritorySelector]
        CAS[TerritoryOwnershipCascade]
    end
    subgraph Console
        LWC[territoryConsole + 5 tab components] --> C[TerritoryAdminController]
        LWC -. LDS record forms .-> DB[(Rules, Pools, Members)]
    end
    subgraph Realignment
        PB[TerritoryRealignmentPreviewBatch]
        AB[TerritoryRealignmentApplyBatch]
    end
    H --> S
    C --> S
    PB --> S
    AB --> S
    S --> M --> N
    S --> PA
    S --> SEL
    PA --> SEL
    S --> CAS
```

| Class                                             | Responsibility                                                                                                                   |
| ------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| `TerritoryTriggerHandler`                         | Before save: decides owners and sets `OwnerId` on the records being saved. After save: writes logs and starts the cascade.       |
| `TerritoryAssignmentService`                      | Applies the precedence (rule user → rule pool → default pool → unassigned), manual reassignment, and the realignment apply step. |
| `TerritoryRuleMatcher`                            | Pure logic (no SOQL or DML): first matching rule, plus a plain-English trace for the simulator.                                  |
| `TerritoryLocationNormalizer`                     | Cleans and aliases country, state and postal values using `Location_Alias__mdt`.                                                 |
| `TerritoryPoolAllocator`                          | Weighted round robin with capacity limits and row locking. Seeds new members fairly.                                             |
| `TerritorySelector`                               | All configuration queries for the engine.                                                                                        |
| `TerritoryOwnershipCascade`                       | Queueable that moves Contacts and open Opportunities still held by the previous owner.                                           |
| `TerritoryRealignmentPreviewBatch` / `ApplyBatch` | The two realignment steps.                                                                                                       |
| `TerritoryAdminController`                        | Read endpoints and actions for the console.                                                                                      |

### Data model

| Object                                 | Purpose                                                                                                                                                                         |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `Territory_Rule__c`                    | Segment + Country / State / Postal start–end + Address type (Billing, Shipping, Either) → **Assigned User** _or_ **Assignment Pool**. Priority sets the order.                  |
| `Assignment_Pool__c`                   | A team for a segment. **Default for Segment** catches Accounts that match no rule.                                                                                              |
| `Pool_Member__c`                       | A rep in a pool: weight, optional max Accounts, active flag, rotation counters.                                                                                                 |
| `Territory_Assignment_Log__c`          | Append-only audit trail: previous owner, new owner, method, rule, pool, source (Insert, Update, Manual, Realignment Preview, Realignment) and reason.                           |
| `Account` fields                       | `Segment__c`, `Owner_Locked__c`, `Matched_Territory_Rule__c` (for reporting "Accounts by rule").                                                                                |
| `Territory_Segment` (Global Value Set) | One list of segments shared by Accounts, rules and pools.                                                                                                                       |
| `Location_Alias__mdt`                  | Alias → canonical code, for example "United States of America" → US and "Ontario" → ON. Ships with US states, Canadian provinces and common country names. Admins can add more. |
| `Territory_Setting__mdt`               | Org switches: cascade Contacts, cascade open Opportunities.                                                                                                                     |

---

## Design decisions and trade-offs

**Owner set in the _before_ trigger.** v1 updated Accounts again from an _after_ trigger, which
cost an extra DML statement and needed a static recursion flag. Setting `OwnerId` before save
removes both. Logs are written after save, when Ids exist.

**Re-fire guard by field fingerprint, not a "first run" flag.** Workflow and flow re-fires must
not advance the rotation twice. A real second change in the same transaction (an integration
that inserts and then updates the address) must still route. The handler remembers the routing
field values each Account was routed with, and skips only when they are identical.

**Rules are records, not Custom Metadata.** Territory owners change often, and sales ops should
change them in the app without a deployment. Records also give field history and reports.
Custom Metadata is used where values are configuration that rarely changes and should move
between environments (aliases, settings).

**Concurrency.** Pool member rows are locked with `SELECT … FOR UPDATE` while a pick is made.
Two Accounts saved at the same moment therefore cannot both go to the same "next" rep. v1 read
its rotation without a lock and silently ignored failed updates.

**Engine runs without sharing; the console runs in user mode.** Routing must work when an
ordinary rep saves an Account, even though reps can't read the rule tables. Everything an admin
_reads_ in the console uses `WITH USER_MODE`. Everything they _edit_ goes through Lightning Data
Service record forms. Owner changes check `UserRecordAccess.HasTransferAccess`.

**Preview, then apply exactly what was previewed.** A realignment can move thousands of
Accounts. Recomputing at apply time would give different round robin results than the person
approved. Apply re-checks each row and skips any Account that changed after the preview.

**Failures never block a save.** A misconfigured rule (inactive user, empty pool) is skipped
and logged with the reason. The rep's Account save always succeeds.

**Known trade-offs.**

- Capacity caps count owned Accounts with an aggregate query. That is accurate, but it counts
  toward query-row limits in very large orgs. A maintained counter field is the next step at
  scale.
- Rules are evaluated in memory per transaction. That suits hundreds of rules. Many thousands
  would call for indexing rules by country first.
- Postal ranges compare the leading characters of the code, so a range needs a start and end
  of equal length (enforced by a validation rule).

---

## Security and permissions

| Permission set                  | For                           | Grants                                                                                                                                                |
| ------------------------------- | ----------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Territory Manager**           | Sales ops / admins            | The console, full edit access to rules and pools, read access to the log, and the Account routing fields.                                             |
| **Territory Assignment Bypass** | Integration users, data loads | Account saves by this user skip routing. (In v1, the manager permission set also granted bypass, so territory managers' own saves were never routed.) |
| **Territory Log Administrator** | Data retention clean-up       | Deleting assignment log records.                                                                                                                      |

Rules, pools and logs are **Public Read Only**. Logs can't be edited by anyone (validation rule)
and can be deleted only with the purge permission (trigger).

---

## Deployment

### Continuous deployment with GitHub Actions

`.github/workflows/salesforce.yml` runs:

| Event                                                    | What happens                                                                                                     |
| -------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Pull request into `main`                                 | Lint and format checks, then a **check-only** deploy to the org with the Apex tests. Nothing in the org changes. |
| Push / merge to `main`                                   | Lint, then a real deploy with the Apex tests.                                                                    |
| Manual run (_Actions → Salesforce CI/CD → Run workflow_) | Deploy. Tick **cleanup_v1** once, after the data migration, to delete the v1 data model.                         |

**One-time setup:**

1. Log in to the org with the Salesforce CLI and print its auth URL:
   ```bash
   sf org login web --alias territory-dev
   ```
   ```bash
   sf org display --target-org territory-dev --verbose --json
   ```
   Copy the `sfdxAuthUrl` value (it starts with `force://`).
2. In GitHub go to _Settings → Secrets and variables → Actions → New repository secret_. Name
   it `SFDX_AUTH_URL` and paste the value.
3. Optional: under _Settings → Environments → salesforce-dev_, add required reviewers so every
   deploy waits for approval.

### Manual deploy

```bash
sf project deploy start --source-dir force-app --target-org territory-dev --test-level RunLocalTests
```

Then assign **Territory Manager** to yourself and open the **Territory Management** tab.

### Demo data

Two anonymous Apex scripts build a working demo in a fresh org. Both are safe to re-run.

```bash
sf apex run --file scripts/apex/seed-demo-users.apex --target-org territory-dev
sf apex run --file scripts/apex/seed-demo-data.apex --target-org territory-dev
```

The first script creates four demo reps without sending welcome emails. Users are setup
objects, so they need their own transaction. The second script creates a default pool for each
segment plus a Texas team pool, adds five rules (New York → a rep, Texas → a pool, a Southern
California postal range, a Boston postal prefix, and Canada) and inserts 50 Accounts. The real
trigger routes the Accounts as they are inserted. The spellings vary on purpose ("USA",
"United States", "Texas", "Ontario") to show alias normalization.

---

## Upgrading an org from v1

v1 stored users as text IDs, kept the rotation as a newline-separated list on
`Round_Robin_State__c`, and hardcoded segments in four places. The upgrade migrates the data
before anything is deleted:

1. **Deploy v2** (merge to `main`). The new objects and fields are added next to the old ones.
   The old console and controller are removed (`manifest/phase1-replace-v1-ui`), along with
   three legacy triggers already in the org (`DedupeReminder`, `dupeCase`,
   `comparableOpportunity`) that broke Account and Opportunity inserts.
   No data is deleted.
2. **Migrate data.** Either run it from GitHub (_Actions → Migrate v1 data → Run workflow_), which
   repeats the script until no Accounts are left and shows the report on the run's summary page,
   or run it locally until it reports `Accounts left: 0`:
   ```bash
   sf apex run --file scripts/migration/migrate-v1-data.apex --target-org territory-dev
   ```
   It copies rule segments and users, turns each round-robin rotation into a default pool (the
   rotation continues where it left off), and copies `Account_Segment__c` to `Segment__c`.
   Routing is bypassed while it runs, so no owners change. Rules it can't migrate (for example,
   a rule pointing at a user that no longer exists) are listed for you to fix in the console.
3. **Clean up v1.** Run the workflow manually with **cleanup_v1** ticked. This deletes
   `Round_Robin_State__c`, `Account.Account_Segment__c` and the old rule fields
   (`manifest/phase2-remove-v1-data`). First remove any Flows, reports or formulas that still
   reference `Account_Segment__c`.

---

## Tests

Five Apex test classes cover the engine end to end. Each runs as part of every validation and
deploy.

| Test class                       | Covers                                                                                                                                                                                                                        |
| -------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `AccountTerritoryTriggerTest`    | Rule match, rule → pool, default pool fallback, unassigned logging, address change vs unrelated edit, owner lock, both bypass paths, and 200-record bulk insert (even spread, query budget).                                  |
| `TerritoryRuleMatcherTest`       | Alias normalization, priority order, billing-only rules, postal prefix and range, inactive assignee.                                                                                                                          |
| `TerritoryPoolAllocatorTest`     | Weight shares (2:1 gives exactly 20/10 over 30 picks), inactive users, capacity, counter persistence, fair seeding of new reps.                                                                                               |
| `TerritoryAssignmentServiceTest` | Manual reassign with lock and cascade, cascade settings, inactive target, realignment preview → apply with stale-row skipping, realignment keeping Accounts already owned by a pool member, pool crediting, append-only logs. |
| `TerritoryAdminControllerTest`   | Every console endpoint, run as a user holding only the Territory Manager permission set (which also proves that permission set is complete).                                                                                  |

Run locally:

```bash
sf apex run test --class-names AccountTerritoryTriggerTest TerritoryRuleMatcherTest TerritoryPoolAllocatorTest TerritoryAssignmentServiceTest TerritoryAdminControllerTest --target-org territory-dev --result-format human --code-coverage
```

---

## Project layout

```
force-app/territory-rule/default/
├── classes/            Apex engine, controller, batches and tests
├── triggers/           Account routing, pool member seeding, log delete guard
├── lwc/                territoryConsole + Rules, Pools, Simulator, Realignment, Reassign tabs
├── objects/            Rules, pools, members, log, Account fields, Custom Metadata types
├── customMetadata/     Location aliases and default settings
├── globalValueSets/    Territory_Segment
└── permissionsets/     Territory Manager, Assignment Bypass, Log Administrator
manifest/               Destructive changes for the v1 → v2 upgrade
scripts/migration/      v1 → v2 data migration
.github/workflows/      Validate on PR, deploy on main
```
