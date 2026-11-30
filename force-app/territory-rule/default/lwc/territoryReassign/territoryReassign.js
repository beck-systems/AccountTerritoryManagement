import { LightningElement } from "lwc";
import getAccountDetail from "@salesforce/apex/TerritoryAdminController.getAccountDetail";
import reassignAccount from "@salesforce/apex/TerritoryAdminController.reassignAccount";
import setOwnerLock from "@salesforce/apex/TerritoryAdminController.setOwnerLock";
import { toast, toastError, recordUrl } from "c/territoryUtils";

const LOG_COLUMNS = [
  {
    label: "When",
    fieldName: "CreatedDate",
    type: "date",
    initialWidth: 160,
    typeAttributes: {
      year: "numeric",
      month: "short",
      day: "numeric",
      hour: "2-digit",
      minute: "2-digit"
    }
  },
  { label: "Event", fieldName: "event", initialWidth: 170 },
  { label: "From", fieldName: "fromOwner" },
  { label: "To", fieldName: "toOwner" },
  { label: "By", fieldName: "actor" },
  { label: "Details", fieldName: "Notes__c", wrapText: true }
];

const ACTIVE_USERS = {
  criteria: [{ fieldPath: "IsActive", operator: "eq", value: true }]
};

/**
 * Reassign & History tab: look up an Account, see how it got its owner, move it by hand and
 * optionally lock the owner so rules and realignments leave it alone (e.g. strategic accounts).
 */
export default class TerritoryReassign extends LightningElement {
  logColumns = LOG_COLUMNS;
  activeUserFilter = ACTIVE_USERS;
  accountId;
  detail;
  newOwnerId;
  lockOwner = false;
  loading = false;

  get account() {
    return this.detail?.account;
  }

  get accountUrl() {
    return recordUrl("Account", this.account?.Id);
  }

  get isLocked() {
    return this.account?.Owner_Locked__c === true;
  }

  get lockButtonLabel() {
    return this.isLocked ? "Unlock owner" : "Lock current owner";
  }

  get lockButtonIcon() {
    return this.isLocked ? "utility:unlock" : "utility:lock";
  }

  get billingText() {
    const a = this.account;
    return a
      ? [a.BillingCity, a.BillingState, a.BillingPostalCode, a.BillingCountry]
          .filter(Boolean)
          .join(", ") || "—"
      : "";
  }

  get shippingText() {
    const a = this.account;
    return a
      ? [
          a.ShippingCity,
          a.ShippingState,
          a.ShippingPostalCode,
          a.ShippingCountry
        ]
          .filter(Boolean)
          .join(", ") || "—"
      : "";
  }

  get matchedRule() {
    return (
      this.account?.Matched_Territory_Rule__r?.Name ||
      "None (pool default, manual or not yet routed)"
    );
  }

  get logRows() {
    return (this.detail?.logs || []).map((log) => ({
      ...log,
      event: [
        log.Is_Preview__c ? "Preview" : null,
        log.Triggered_By__c,
        log.Assignment_Method__c
      ]
        .filter(Boolean)
        .join(" · "),
      fromOwner: log.Previous_Owner__r?.Name,
      toOwner: log.Assigned_To__r?.Name || "—",
      actor: log.CreatedBy?.Name
    }));
  }

  get hasLogs() {
    return this.logRows.length > 0;
  }

  get reassignDisabled() {
    return (
      this.loading ||
      !this.newOwnerId ||
      this.newOwnerId === this.account?.OwnerId
    );
  }

  async handleAccount(event) {
    this.accountId = event.detail.recordId;
    this.newOwnerId = undefined;
    this.lockOwner = false;
    await this.load();
  }

  handleNewOwner(event) {
    this.newOwnerId = event.detail.recordId;
  }

  handleLockChoice(event) {
    this.lockOwner = event.target.checked;
  }

  async load() {
    if (!this.accountId) {
      this.detail = undefined;
      return;
    }
    this.loading = true;
    try {
      this.detail = await getAccountDetail({ accountId: this.accountId });
    } catch (error) {
      this.detail = undefined;
      toastError(this, error, "Could not load the Account");
    } finally {
      this.loading = false;
    }
  }

  async handleReassign() {
    this.loading = true;
    try {
      await reassignAccount({
        accountId: this.accountId,
        userId: this.newOwnerId,
        lockOwner: this.lockOwner
      });
      toast(
        this,
        "Owner changed",
        this.lockOwner
          ? "Account reassigned and locked."
          : "Account reassigned."
      );
      this.newOwnerId = undefined;
      this.template
        .querySelector("lightning-record-picker.owner-picker")
        ?.clearSelection();
      await this.load();
    } catch (error) {
      toastError(this, error, "Could not reassign");
    } finally {
      this.loading = false;
    }
  }

  async handleToggleLock() {
    this.loading = true;
    try {
      await setOwnerLock({ accountId: this.accountId, locked: !this.isLocked });
      toast(
        this,
        this.isLocked ? "Owner unlocked" : "Owner locked",
        "The change is recorded in the assignment history."
      );
      await this.load();
    } catch (error) {
      toastError(this, error);
    } finally {
      this.loading = false;
    }
  }
}
