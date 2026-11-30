import { api } from "lwc";
import LightningModal from "lightning/modal";

/**
 * Generic create/edit modal built on lightning-record-edit-form.
 *
 * Using Lightning Data Service instead of custom Apex means field-level security, validation
 * rules, required fields and picklist values all come from the org's own metadata.
 *
 * Usage:
 *   const result = await TerritoryRecordModal.open({
 *       size: 'small', label: 'New rule', objectApiName: 'Territory_Rule__c',
 *       fields: ['Segment__c', 'Priority__c'], defaults: { Priority__c: 10 }, hiddenFields: { ... }
 *   });
 *   // result is { id } after a save, undefined if cancelled.
 */
export default class TerritoryRecordModal extends LightningModal {
  @api label;
  @api objectApiName;
  @api recordId;
  /** Visible fields, in order. Strings, or { fieldName, size } objects for 2-column layouts. */
  @api fields = [];
  /** Initial values for new records, keyed by field API name. */
  @api defaults = {};
  /** Values submitted but not shown, e.g. the parent pool on a new pool member. */
  @api hiddenFields = {};
  @api description;

  saving = false;

  get fieldList() {
    return (this.fields || []).map((f) => {
      const fieldName = typeof f === "string" ? f : f.fieldName;
      const size = typeof f === "string" ? 12 : f.size || 12;
      return {
        fieldName,
        key: fieldName,
        size,
        value: this.recordId ? undefined : this.defaults?.[fieldName]
      };
    });
  }

  get hiddenList() {
    return Object.entries(this.hiddenFields || {}).map(
      ([fieldName, value]) => ({ fieldName, value, key: fieldName })
    );
  }

  get saveLabel() {
    return this.saving ? "Saving…" : "Save";
  }

  handleSave() {
    const form = this.template.querySelector("lightning-record-edit-form");
    const inputs = [...this.template.querySelectorAll("lightning-input-field")];
    const valid = inputs.reduce(
      (ok, input) => input.reportValidity() && ok,
      true
    );
    if (!valid) {
      return;
    }
    this.saving = true;
    this.disableClose = true;
    form.submit();
  }

  handleSuccess(event) {
    this.saving = false;
    this.disableClose = false;
    this.close({ id: event.detail.id });
  }

  handleError() {
    // lightning-messages shows validation rule and field errors inside the form.
    this.saving = false;
    this.disableClose = false;
  }

  handleCancel() {
    this.close();
  }
}
