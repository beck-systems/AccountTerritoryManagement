# Handoff: Account Territory Management v2 — post-deploy setup

**Date:** 2026-11-30
**From:** Claude Code (cloud session, no access to the user's Salesforce CLI)
**To:** Claude Code in a local terminal, inside the user's clone of `beck-systems/AccountTerritoryManagement`

## Goal

Turn the Account Territory Management Salesforce project into a portfolio piece aimed at **Salesforce admin / consultant** roles. v2 is built and deployed; what remains is configuring it in the dev org, giving it demo data and screenshots, and tidying loose ends.

## Key decisions & constraints

- **Rebuilt the core (v2)** rather than patching v1. Rules stay as **custom object records** (`Territory_Rule__c`), not Custom Metadata, so sales ops can edit them without deploys.
- **Segments** come from one Global Value Set `Territory_Segment` (Commercial, Small Business, Partners), used by `Account.Segment__c`, rules and pools. Nothing hardcodes segments.
- **Round robin** = `Assignment_Pool__c` + `Pool_Member__c` (weight, optional Max Accounts, active flag). A **Default** pool per segment catches Accounts that match no rule.
- Owner is set in the **before** trigger. Engine classes run `without sharing`; the console uses `WITH USER_MODE` + LDS record forms.
- **Deploys go through GitHub Actions** (`.github/workflows/salesforce.yml`): PR → check-only validate with the 5 Apex test classes; merge to `main` → deploy; manual run with `cleanup_v1` → phase-2 deletion. Auth is the repo secret `SFDX_AUTH_URL`. CI must use **Node 22**, because the Salesforce CLI crashes on Node 20.
- **Deleted from the org (user-approved, permanent):** legacy triggers `DedupeReminder`, `dupeCase`, `comparableOpportunity`. They broke every Account/Opportunity insert (inactive Case owner, DML in a loop, NPE). They're listed in `manifest/legacy-org-triggers/destructiveChanges.xml`, applied as pre-destructive on every deploy.
- The user prefers that Claude **just merge** green PRs rather than wait for them.
- Commits use author `Claude <noreply@anthropic.com>` (repo hook requirement in the cloud session; not needed locally).

## Current state

- **Done & deployed to the dev org** (`herewegrow-dev-ed`): 182 components, 32/32 Apex tests passing, coverage 86–100% per class. PRs #1–#3 merged into `main`.
- **Data migration ran** (Actions → _Migrate v1 data_). Result: the org never had the repo's v1 fields (`Territory_Rule__c.Business_Line__c`, `Assigned_User_Id__c`, `Account.Account_Segment__c` absent; `Round_Robin_State__c` exists as an empty shell). **Nothing was migrated and nothing needed to be.**
- **Not done:** permission set assignment, pool/rule configuration, Account segments, demo data, screenshots, optional v1 cleanup, one cosmetic fix.

## Artifacts

| Artifact                                                                       | Lives in                                                  | Notes                                                                                        |
| ------------------------------------------------------------------------------ | --------------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| All source (Apex, LWC, metadata)                                               | GitHub `main` → local clone after `git pull`              | `force-app/territory-rule/default/`                                                          |
| `README.md`                                                                    | repo                                                      | Portfolio write-up: problem, why not ETM, diagrams, design decisions, deploy & upgrade guide |
| `.github/workflows/salesforce.yml`                                             | repo                                                      | Validate on PR, deploy on `main`, `cleanup_v1` manual input                                  |
| `.github/workflows/migrate-v1-data.yml` + `scripts/migration/run-migration.sh` | repo                                                      | Manual migration workflow (already run; not needed again)                                    |
| `scripts/migration/migrate-v1-data.apex`                                       | repo                                                      | Schema-adaptive v1→v2 migration                                                              |
| `manifest/`                                                                    | repo                                                      | `legacy-org-triggers` (pre-destructive), `phase1-replace-v1-ui`, `phase2-remove-v1-data`     |
| `images/territory-management-console.png`                                      | repo                                                      | **v1 screenshot, outdated** — replace                                                        |
| This handoff file                                                              | Branch `claude/sharp-meitner-dhx1t8` only (not on `main`) | `git show origin/claude/sharp-meitner-dhx1t8:handoff-territory-v2-2026-11-30.md`             |

## Open questions / blockers

- How should existing Accounts get `Segment__c`? (Bulk edit, Data Loader, Flow, or demo data only?)
- Run `cleanup_v1`? It only deletes the empty `Round_Robin_State__c`. Optional, and permanent.

## Next steps

1. `git checkout main && git pull` (stash local changes first if any), then `npm install`.
2. `sf org assign permset --name Territory_Manager --target-org <alias>`. Admins need it too, because the new fields have no profile FLS.
3. In the **Territory Management** tab: create a **Default** pool per segment with members, then a few rules (e.g. NY → user, TX → pool). Test in **Simulator**.
4. Set `Segment__c` on existing Accounts, then **Realignment → Preview → Apply** to route them.
5. Optional for the portfolio: write `scripts/apex/seed-demo-data.apex` (pools, rules, ~50 Accounts across states) so reviewers see a populated console.
6. Take v2 screenshots of each tab → `images/`, update the README image reference.
7. Small fix: `scripts/migration/run-migration.sh` also picks up the Apex source line (`' + line);`) in the report. Filter on `USER_DEBUG` lines before `grep -o 'MIGRATION .*'`.
8. Optional: Actions → _Salesforce CI/CD_ → Run workflow with `cleanup_v1` ticked.
