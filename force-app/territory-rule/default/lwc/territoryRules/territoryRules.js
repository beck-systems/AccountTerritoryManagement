import { LightningElement, api, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { deleteRecord, updateRecord } from "lightning/uiRecordApi";
import LightningConfirm from "lightning/confirm";
import getRules from "@salesforce/apex/TerritoryAdminController.getRules";
import TerritoryRecordModal from "c/territoryRecordModal";
import { toast, toastError, recordUrl } from "c/territoryUtils";

const RULE_FIELDS = [
  { fieldName: "Segment__c", size: 6 },
  { fieldName: "Priority__c", size: 6 },
  { fieldName: "Address_Type__c", size: 6 },
  { fieldName: "Is_Active__c", size: 6 },
  { fieldName: "Country__c", size: 6 },
  { fieldName: "State__c", size: 6 },
  { fieldName: "Postal_Code_Start__c", size: 6 },
  { fieldName: "Postal_Code_End__c", size: 6 },
  { fieldName: "Assigned_User__c", size: 6 },
  { fieldName: "Assignment_Pool__c", size: 6 },
  { fieldName: "Description__c", size: 12 }
];

const COLUMNS = [
  {
    label: "Priority",
    fieldName: "priority",
    type: "number",
    initialWidth: 90,
    cellAttributes: { alignment: "left" }
  },
  {
    label: "Rule",
    fieldName: "url",
    type: "url",
    initialWidth: 110,
    typeAttributes: { label: { fieldName: "name" }, target: "_blank" }
  },
  { label: "Segment", fieldName: "segment", initialWidth: 140 },
  { label: "Matches", fieldName: "criteria", wrapText: true },
  {
    label: "Assigns to",
    fieldName: "assignee",
    cellAttributes: { iconName: { fieldName: "assigneeIcon" } }
  },
  {
    label: "Status",
    fieldName: "status",
    initialWidth: 120,
    cellAttributes: { class: { fieldName: "statusClass" } }
  },
  {
    label: "Check",
    fieldName: "warning",
    wrapText: true,
    cellAttributes: { iconName: { fieldName: "warningIcon" } }
  },
  { type: "action", typeAttributes: { rowActions: { fieldName: "actions" } } }
];

/**
 * Rules tab: list, filter, create, edit, activate and delete territory rules.
 * Also flags rules that can never fire because an earlier rule already catches everything they would.
 */
export default class TerritoryRules extends LightningElement {
  @api segmentOptions = [];

  columns = COLUMNS;
  rules = [];
  error;
  segmentFilter = "";
  searchTerm = "";
  showInactive = true;
  wiredResult;

  @wire(getRules)
  wiredRules(result) {
    this.wiredResult = result;
    if (result.data) {
      this.rules = result.data;
      this.error = undefined;
    } else if (result.error) {
      this.error = result.error;
    }
  }

  get filterOptions() {
    return [
      { label: "All segments", value: "" },
      ...(this.segmentOptions || [])
    ];
  }

  get rows() {
    const shadowedBy = findShadowedRules(this.rules);
    const term = this.searchTerm.trim().toLowerCase();
    return this.rules
      .filter((r) => !this.segmentFilter || r.Segment__c === this.segmentFilter)
      .filter((r) => this.showInactive || r.Is_Active__c)
      .map((r) => toRow(r, shadowedBy.get(r.Id)))
      .filter((row) => !term || row.searchText.includes(term));
  }

  get hasRows() {
    return this.rows.length > 0;
  }

  get summary() {
    const active = this.rules.filter((r) => r.Is_Active__c).length;
    return `${active} active of ${this.rules.length} rules. Lower priority numbers are evaluated first; the first match wins.`;
  }

  handleSegmentFilter(event) {
    this.segmentFilter = event.detail.value;
  }

  handleSearch(event) {
    this.searchTerm = event.target.value || "";
  }

  handleShowInactive(event) {
    this.showInactive = event.target.checked;
  }

  async handleNew() {
    const maxPriority = Math.max(
      0,
      ...this.rules.map((r) => r.Priority__c || 0)
    );
    await this.openModal("New territory rule", undefined, {
      Priority__c: maxPriority + 10,
      Address_Type__c: "Either",
      Is_Active__c: true,
      Segment__c: this.segmentFilter || undefined
    });
  }

  handleOpenSimulator() {
    this.dispatchEvent(
      new CustomEvent("navigate", { detail: { tab: "simulator" } })
    );
  }

  async handleRowAction(event) {
    const { action, row } = event.detail;
    try {
      if (action.name === "edit") {
        await this.openModal(`Edit ${row.name}`, row.id);
      } else if (action.name === "toggle") {
        await updateRecord({
          fields: { Id: row.id, Is_Active__c: !row.isActive }
        });
        toast(
          this,
          row.isActive ? "Rule deactivated" : "Rule activated",
          `${row.name} updated.`
        );
        await refreshApex(this.wiredResult);
      } else if (action.name === "delete") {
        const confirmed = await LightningConfirm.open({
          label: `Delete ${row.name}?`,
          message:
            "Accounts already assigned by this rule keep their owner. New and changed Accounts will skip it.",
          theme: "warning"
        });
        if (confirmed) {
          await deleteRecord(row.id);
          toast(this, "Rule deleted", `${row.name} was deleted.`);
          await refreshApex(this.wiredResult);
        }
      }
    } catch (error) {
      toastError(this, error);
    }
  }

  async openModal(label, recordId, defaults) {
    const result = await TerritoryRecordModal.open({
      size: "medium",
      label,
      objectApiName: "Territory_Rule__c",
      recordId,
      fields: RULE_FIELDS,
      defaults,
      description:
        "Leave Country, State or Postal Code blank to match any value. Choose an Assigned User OR an Assignment Pool. " +
        "A postal start on its own is a prefix (100 matches 10001); with an end it is an inclusive range."
    });
    if (result?.id) {
      toast(
        this,
        "Rule saved",
        "Changes apply to Accounts created or edited from now on. Use Realignment to re-route existing Accounts."
      );
      await refreshApex(this.wiredResult);
    }
  }
}

function toRow(rule, shadow) {
  const user = rule.Assigned_User__r;
  const pool = rule.Assignment_Pool__r;
  let warning = "";
  if (rule.Is_Active__c && user && !user.IsActive) {
    warning = "Assigned user is inactive; this rule is skipped.";
  } else if (rule.Is_Active__c && pool && !pool.Is_Active__c) {
    warning = "Pool is inactive; this rule is skipped.";
  } else if (shadow) {
    warning = `Never fires: ${shadow} (earlier) already matches everything this rule would.`;
  }
  const criteria = describeCriteria(rule);
  return {
    id: rule.Id,
    name: rule.Name,
    url: recordUrl("Territory_Rule__c", rule.Id),
    priority: rule.Priority__c,
    segment: rule.Segment__c,
    criteria,
    assignee: user ? user.Name : pool ? pool.Name : "—",
    assigneeIcon: user ? "utility:user" : "utility:groups",
    isActive: rule.Is_Active__c,
    status: rule.Is_Active__c ? "Active" : "Inactive",
    statusClass: rule.Is_Active__c
      ? "slds-text-color_success"
      : "slds-text-color_weak",
    warning,
    warningIcon: warning ? "utility:warning" : "",
    searchText: [
      rule.Name,
      rule.Segment__c,
      criteria,
      user?.Name,
      pool?.Name,
      rule.Description__c
    ]
      .join(" ")
      .toLowerCase(),
    actions: [
      { label: "Edit", name: "edit", iconName: "utility:edit" },
      {
        label: rule.Is_Active__c ? "Deactivate" : "Activate",
        name: "toggle",
        iconName: rule.Is_Active__c ? "utility:pause" : "utility:play"
      },
      { label: "Delete", name: "delete", iconName: "utility:delete" }
    ]
  };
}

function describeCriteria(rule) {
  const address =
    rule.Address_Type__c === "Billing"
      ? "Billing"
      : rule.Address_Type__c === "Shipping"
        ? "Shipping"
        : "Billing or shipping";
  const parts = [];
  if (rule.Country__c) parts.push(rule.Country__c);
  if (rule.State__c) parts.push(rule.State__c);
  if (rule.Postal_Code_Start__c) {
    parts.push(
      rule.Postal_Code_End__c
        ? `postal ${rule.Postal_Code_Start__c}–${rule.Postal_Code_End__c}`
        : `postal ${rule.Postal_Code_Start__c}*`
    );
  }
  return parts.length
    ? `${address}: ${parts.join(" / ")}`
    : "Any address in this segment";
}

const norm = (v) => (v || "").trim().toUpperCase();

/** True when rule a matches every address rule b could match (so b can never fire after a). */
function covers(a, b) {
  const addressOk =
    norm(a.Address_Type__c) === "EITHER" ||
    !a.Address_Type__c ||
    a.Address_Type__c === b.Address_Type__c;
  const countryOk = !a.Country__c || norm(a.Country__c) === norm(b.Country__c);
  const stateOk = !a.State__c || norm(a.State__c) === norm(b.State__c);
  let postalOk = !a.Postal_Code_Start__c;
  if (
    !postalOk &&
    !a.Postal_Code_End__c &&
    b.Postal_Code_Start__c &&
    !b.Postal_Code_End__c
  ) {
    postalOk = norm(b.Postal_Code_Start__c).startsWith(
      norm(a.Postal_Code_Start__c)
    );
  }
  return addressOk && countryOk && stateOk && postalOk;
}

function isUsable(rule) {
  if (!rule.Is_Active__c) return false;
  if (rule.Assigned_User__r) return rule.Assigned_User__r.IsActive;
  return !rule.Assignment_Pool__r || rule.Assignment_Pool__r.Is_Active__c;
}

/** Map of rule Id -> name of an earlier active rule that fully covers it. Rules arrive sorted by priority. */
function findShadowedRules(rules) {
  const result = new Map();
  const earlier = [];
  for (const rule of rules) {
    if (rule.Is_Active__c) {
      const blocker = earlier.find(
        (e) => e.Segment__c === rule.Segment__c && covers(e, rule)
      );
      if (blocker) {
        result.set(rule.Id, blocker.Name);
      }
    }
    if (isUsable(rule)) {
      earlier.push(rule);
    }
  }
  return result;
}
