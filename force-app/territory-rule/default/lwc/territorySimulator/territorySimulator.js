import { LightningElement, api } from "lwc";
import simulateAccount from "@salesforce/apex/TerritoryAdminController.simulateAccount";
import simulateAddress from "@salesforce/apex/TerritoryAdminController.simulateAddress";
import { reduceErrors } from "c/territoryUtils";

const TRACE_COLUMNS = [
  {
    label: "Priority",
    fieldName: "priority",
    type: "number",
    initialWidth: 90,
    cellAttributes: { alignment: "left" }
  },
  { label: "Rule", fieldName: "ruleName", initialWidth: 110 },
  { label: "Assigns to", fieldName: "assignee", initialWidth: 180 },
  {
    label: "Result",
    fieldName: "reason",
    wrapText: true,
    cellAttributes: {
      iconName: { fieldName: "icon" },
      class: { fieldName: "resultClass" }
    }
  }
];

/**
 * Simulator tab: "who would own this Account, and why?" for a real Account or a made-up address.
 * Runs the same engine as the trigger without saving anything, including pool rotation.
 */
export default class TerritorySimulator extends LightningElement {
  @api segmentOptions = [];

  traceColumns = TRACE_COLUMNS;
  mode = "account";
  accountId;
  input = {
    segment: "",
    billingCountry: "",
    billingState: "",
    billingPostalCode: "",
    shippingCountry: "",
    shippingState: "",
    shippingPostalCode: ""
  };
  result;
  errorMessage;
  running = false;

  get modeOptions() {
    return [
      { label: "An existing Account", value: "account" },
      { label: "A hypothetical address", value: "address" }
    ];
  }

  get isAccountMode() {
    return this.mode === "account";
  }

  get runDisabled() {
    return (
      this.running ||
      (this.isAccountMode ? !this.accountId : !this.input.segment)
    );
  }

  get traceRows() {
    return (this.result?.trace || []).map((t) => ({
      ...t,
      key: t.ruleId,
      icon: t.matched ? "utility:success" : "utility:close",
      resultClass: t.matched
        ? "slds-text-color_success"
        : "slds-text-color_weak"
    }));
  }

  get hasTrace() {
    return this.traceRows.length > 0;
  }

  get outcomeTitle() {
    const r = this.result;
    if (!r) return "";
    if (r.ownerName) return `Would be owned by ${r.ownerName}`;
    return "No owner would be assigned";
  }

  get outcomeIcon() {
    return this.result?.ownerName ? "utility:success" : "utility:warning";
  }

  get outcomeVariant() {
    return this.result?.ownerName ? "success" : "warning";
  }

  get routeBadges() {
    const r = this.result;
    if (!r) return [];
    return [
      r.method,
      r.ruleName && `Rule ${r.ruleName}`,
      r.poolName && `Pool ${r.poolName}`
    ]
      .filter(Boolean)
      .map((label) => ({ label, key: label }));
  }

  get normalizedAddresses() {
    const r = this.result;
    if (!r) return [];
    return [r.billing, r.shipping].map((a) => ({
      labelKey: `${a.label}-label`,
      valueKey: `${a.label}-value`,
      label: a.label,
      text: [a.country, a.state, a.postalCode].map((v) => v || "—").join(" / ")
    }));
  }

  handleMode(event) {
    this.mode = event.detail.value;
    this.result = undefined;
    this.errorMessage = undefined;
  }

  handleAccount(event) {
    this.accountId = event.detail.recordId;
    this.result = undefined;
  }

  handleInput(event) {
    this.input = { ...this.input, [event.target.name]: event.detail.value };
  }

  async handleRun() {
    this.running = true;
    this.errorMessage = undefined;
    try {
      this.result = this.isAccountMode
        ? await simulateAccount({ accountId: this.accountId })
        : await simulateAddress({ input: this.input });
    } catch (error) {
      this.result = undefined;
      this.errorMessage = reduceErrors(error);
    } finally {
      this.running = false;
    }
  }
}
