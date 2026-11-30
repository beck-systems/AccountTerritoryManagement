import { LightningElement, api, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { deleteRecord, updateRecord } from "lightning/uiRecordApi";
import LightningConfirm from "lightning/confirm";
import getPools from "@salesforce/apex/TerritoryAdminController.getPools";
import TerritoryRecordModal from "c/territoryRecordModal";
import { toast, toastError } from "c/territoryUtils";

const POOL_FIELDS = [
  { fieldName: "Name", size: 6 },
  { fieldName: "Segment__c", size: 6 },
  { fieldName: "Is_Default__c", size: 6 },
  { fieldName: "Is_Active__c", size: 6 },
  { fieldName: "Description__c", size: 12 }
];

const MEMBER_FIELDS = [
  { fieldName: "User__c", size: 12 },
  { fieldName: "Weight__c", size: 6 },
  { fieldName: "Max_Accounts__c", size: 6 },
  { fieldName: "Is_Active__c", size: 6 }
];

const MEMBER_COLUMNS = [
  { label: "Rep", fieldName: "userName" },
  {
    label: "Status",
    fieldName: "status",
    initialWidth: 130,
    cellAttributes: { iconName: { fieldName: "statusIcon" } }
  },
  {
    label: "Weight",
    fieldName: "weight",
    type: "number",
    initialWidth: 90,
    cellAttributes: { alignment: "left" }
  },
  {
    label: "Share of new",
    fieldName: "share",
    type: "percent",
    initialWidth: 120,
    cellAttributes: { alignment: "left" }
  },
  { label: "Owns / cap", fieldName: "capacity", initialWidth: 120 },
  {
    label: "Received",
    fieldName: "assignmentsReceived",
    type: "number",
    initialWidth: 100,
    cellAttributes: { alignment: "left" }
  },
  {
    label: "Last assigned",
    fieldName: "lastAssignedAt",
    type: "date",
    typeAttributes: {
      month: "short",
      day: "numeric",
      hour: "2-digit",
      minute: "2-digit"
    }
  },
  { type: "action", typeAttributes: { rowActions: { fieldName: "actions" } } }
];

const STATUS_ICONS = {
  Receiving: "utility:success",
  Paused: "utility:pause",
  "User inactive": "utility:block_visitor",
  "At capacity": "utility:warning"
};

/**
 * Pools tab: teams that share Accounts by weighted round robin, with per-rep weight,
 * capacity and live status (who is receiving, paused, inactive or full).
 */
export default class TerritoryPools extends LightningElement {
  @api segmentOptions = [];

  memberColumns = MEMBER_COLUMNS;
  pools = [];
  error;
  wiredResult;

  @wire(getPools)
  wiredPools(result) {
    this.wiredResult = result;
    if (result.data) {
      this.pools = result.data;
      this.error = undefined;
    } else if (result.error) {
      this.error = result.error;
    }
  }

  get poolCards() {
    const defaultsBySegment = {};
    this.pools
      .filter((p) => p.isDefault && p.isActive)
      .forEach((p) => {
        defaultsBySegment[p.segment] = (defaultsBySegment[p.segment] || 0) + 1;
      });
    return this.pools.map((pool) => {
      const warnings = [];
      if (pool.isActive && pool.eligibleCount === 0) {
        warnings.push("Nobody in this pool can receive Accounts right now.");
      }
      if (pool.isDefault && defaultsBySegment[pool.segment] > 1) {
        warnings.push(
          `More than one default pool for ${pool.segment}; the oldest one is used.`
        );
      }
      if (!pool.isDefault && pool.ruleCount === 0) {
        warnings.push(
          "Not used by any rule and not a default pool, so it never receives Accounts."
        );
      }
      return {
        ...pool,
        title: pool.name,
        usage: pool.isDefault
          ? `Default for ${pool.segment}` +
            (pool.ruleCount ? ` · used by ${pool.ruleCount} rule(s)` : "")
          : `Used by ${pool.ruleCount} rule(s)`,
        hasMembers: pool.members.length > 0,
        warning: warnings.join(" "),
        members: pool.members.map((m) => ({
          ...m,
          share: (m.sharePercent || 0) / 100,
          capacity: m.maxAccounts
            ? `${m.ownedAccounts} / ${m.maxAccounts}`
            : `${m.ownedAccounts} / no cap`,
          statusIcon: STATUS_ICONS[m.status],
          actions: [
            { label: "Edit", name: "edit", iconName: "utility:edit" },
            {
              label: m.isActive ? "Pause" : "Resume",
              name: "toggle",
              iconName: m.isActive ? "utility:pause" : "utility:play"
            },
            {
              label: "Remove from pool",
              name: "remove",
              iconName: "utility:delete"
            }
          ]
        }))
      };
    });
  }

  get hasPools() {
    return this.pools.length > 0;
  }

  get segmentsWithoutDefault() {
    const covered = new Set(
      this.pools.filter((p) => p.isDefault && p.isActive).map((p) => p.segment)
    );
    return (this.segmentOptions || [])
      .filter((s) => !covered.has(s.value))
      .map((s) => s.label)
      .join(", ");
  }

  async handleNewPool() {
    await this.openModal(
      "New assignment pool",
      "Assignment_Pool__c",
      undefined,
      POOL_FIELDS,
      { Is_Active__c: true }
    );
  }

  async handleEditPool(event) {
    const pool = this.pools.find((p) => p.id === event.target.dataset.id);
    await this.openModal(
      `Edit ${pool.name}`,
      "Assignment_Pool__c",
      pool.id,
      POOL_FIELDS
    );
  }

  async handleAddMember(event) {
    const poolId = event.target.dataset.id;
    await this.openModal(
      "Add rep to pool",
      "Pool_Member__c",
      undefined,
      MEMBER_FIELDS,
      { Weight__c: 1, Is_Active__c: true },
      {
        Assignment_Pool__c: poolId
      }
    );
  }

  async handleMemberAction(event) {
    const { action, row } = event.detail;
    try {
      if (action.name === "edit") {
        await this.openModal(
          `Edit ${row.userName}`,
          "Pool_Member__c",
          row.id,
          MEMBER_FIELDS
        );
      } else if (action.name === "toggle") {
        await updateRecord({
          fields: { Id: row.id, Is_Active__c: !row.isActive }
        });
        toast(
          this,
          row.isActive ? "Rep paused" : "Rep resumed",
          `${row.userName} updated.`
        );
        await refreshApex(this.wiredResult);
      } else if (action.name === "remove") {
        const confirmed = await LightningConfirm.open({
          label: `Remove ${row.userName}?`,
          message:
            "They keep the Accounts they already own. Pause them instead if they will be back.",
          theme: "warning"
        });
        if (confirmed) {
          await deleteRecord(row.id);
          toast(
            this,
            "Rep removed",
            `${row.userName} no longer receives Accounts from this pool.`
          );
          await refreshApex(this.wiredResult);
        }
      }
    } catch (error) {
      toastError(this, error);
    }
  }

  async openModal(
    label,
    objectApiName,
    recordId,
    fields,
    defaults,
    hiddenFields
  ) {
    const result = await TerritoryRecordModal.open({
      size: "small",
      label,
      objectApiName,
      recordId,
      fields,
      defaults,
      hiddenFields
    });
    if (result?.id) {
      toast(this, "Saved", `${label} complete.`);
      await refreshApex(this.wiredResult);
    }
  }
}
