import { LightningElement, api } from "lwc";
import LightningConfirm from "lightning/confirm";
import startPreview from "@salesforce/apex/TerritoryAdminController.startPreview";
import startApply from "@salesforce/apex/TerritoryAdminController.startApply";
import getJobStatus from "@salesforce/apex/TerritoryAdminController.getJobStatus";
import getRunSummary from "@salesforce/apex/TerritoryAdminController.getRunSummary";
import { toast, toastError, recordUrl } from "c/territoryUtils";

const POLL_MS = 2000;

const ROW_COLUMNS = [
  {
    label: "Account",
    fieldName: "accountUrl",
    type: "url",
    typeAttributes: { label: { fieldName: "accountName" }, target: "_blank" }
  },
  { label: "Segment", fieldName: "segment", initialWidth: 130 },
  { label: "From", fieldName: "previousOwner" },
  {
    label: "To",
    fieldName: "newOwnerLabel",
    cellAttributes: { class: { fieldName: "toClass" } }
  },
  { label: "Via", fieldName: "via" },
  { label: "Why", fieldName: "notes", wrapText: true }
];

/**
 * Realignment tab. After rules or pools change, existing Accounts keep their owners until they are
 * edited. This tab re-routes them in two deliberate steps:
 *   1. Preview: a batch job evaluates every unlocked Account and records who WOULD move. Nothing changes.
 *   2. Apply: after review, a second job applies exactly those moves, skipping anything that changed since.
 */
export default class TerritoryRealignment extends LightningElement {
  @api segmentOptions = [];

  rowColumns = ROW_COLUMNS;
  segment = "";
  runId;
  job;
  phase = "idle"; // idle | previewing | previewed | applying | applied
  summary;
  pollTimer;

  disconnectedCallback() {
    this.stopPolling();
  }

  get segmentFilterOptions() {
    return [
      { label: "All segments", value: "" },
      ...(this.segmentOptions || [])
    ];
  }

  get isBusy() {
    return this.phase === "previewing" || this.phase === "applying";
  }

  get previewDisabled() {
    return this.isBusy;
  }

  get canApply() {
    return this.phase === "previewed" && this.summary?.moves > 0;
  }

  get progressValue() {
    if (!this.job?.total) return 0;
    return Math.round((100 * this.job.processed) / this.job.total);
  }

  get progressLabel() {
    const what =
      this.phase === "applying" ? "Applying changes" : "Building preview";
    return this.job?.total
      ? `${what}: ${this.job.processed} of ${this.job.total} batches`
      : `${what}…`;
  }

  get hasSummary() {
    return !!this.summary;
  }

  get applyLabel() {
    return `Apply ${this.summary?.moves || 0} owner changes`;
  }

  get tiles() {
    const s = this.summary;
    if (!s) return [];
    const tiles = [
      { key: "moves", label: "Accounts that would move", value: s.moves },
      { key: "unplaced", label: "Could not be placed", value: s.unplaced }
    ];
    if (s.isApplied) {
      tiles.push(
        { key: "applied", label: "Moved", value: s.applied },
        {
          key: "skipped",
          label: "Skipped (changed since preview)",
          value: s.skipped
        }
      );
    }
    return tiles;
  }

  get ownerBars() {
    const totals = this.summary?.byOwner || [];
    const max = Math.max(1, ...totals.map((t) => t.accounts));
    return totals.map((t) => ({
      key: t.ownerName,
      name: t.ownerName,
      accounts: t.accounts,
      style: `width: ${Math.max(2, Math.round((100 * t.accounts) / max))}%`
    }));
  }

  get hasOwnerBars() {
    return this.ownerBars.length > 0;
  }

  get rows() {
    return (this.summary?.rows || []).map((r) => ({
      ...r,
      accountUrl: recordUrl("Account", r.accountId),
      newOwnerLabel: r.newOwner || "No eligible owner",
      toClass: r.newOwner ? "" : "slds-text-color_error",
      via:
        [r.ruleName && `Rule ${r.ruleName}`, r.poolName && `Pool ${r.poolName}`]
          .filter(Boolean)
          .join(" → ") || r.method
    }));
  }

  get hasRows() {
    return this.rows.length > 0;
  }

  get rowsCaption() {
    const shown = this.rows.length;
    const total = (this.summary?.moves || 0) + (this.summary?.unplaced || 0);
    return shown < total
      ? `Showing the first ${shown} of ${total} rows.`
      : `${total} rows.`;
  }

  get statusMessage() {
    if (this.phase === "applied") {
      return "Realignment applied. Each move is in the assignment log with Triggered By = Realignment.";
    }
    if (this.phase === "previewed" && this.summary?.moves === 0) {
      return "Every Account already has the owner the current rules would give it. Nothing to apply.";
    }
    return null;
  }

  handleSegment(event) {
    this.segment = event.detail.value;
  }

  async handlePreview() {
    try {
      this.summary = undefined;
      const handle = await startPreview({ segment: this.segment || null });
      this.runId = handle.runId;
      this.phase = "previewing";
      this.poll(handle.jobId);
    } catch (error) {
      toastError(this, error, "Could not start the preview");
    }
  }

  async handleApply() {
    const confirmed = await LightningConfirm.open({
      label: "Apply realignment?",
      message:
        `${this.summary.moves} Accounts will change owner, along with their open Opportunities and Contacts held by ` +
        "the previous owner. Accounts that were edited or locked since the preview are skipped.",
      theme: "warning"
    });
    if (!confirmed) {
      return;
    }
    try {
      const jobId = await startApply({ runId: this.runId });
      this.phase = "applying";
      this.poll(jobId);
    } catch (error) {
      toastError(this, error, "Could not apply the realignment");
    }
  }

  poll(jobId) {
    this.stopPolling();
    this.job = { processed: 0, total: 0 };
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    this.pollTimer = setInterval(async () => {
      try {
        const status = await getJobStatus({ jobId });
        this.job = status;
        if (status.done) {
          this.stopPolling();
          await this.finishJob(status);
        }
      } catch (error) {
        this.stopPolling();
        this.phase = "idle";
        toastError(this, error);
      }
    }, POLL_MS);
  }

  async finishJob(status) {
    const wasApplying = this.phase === "applying";
    if (status.status !== "Completed" || status.errors > 0) {
      toast(
        this,
        "The job finished with errors",
        status.message ||
          `${status.errors} batch(es) failed. Check Setup → Apex Jobs.`,
        "error"
      );
    }
    this.summary = await getRunSummary({ runId: this.runId });
    this.phase = wasApplying ? "applied" : "previewed";
    if (wasApplying) {
      toast(
        this,
        "Realignment applied",
        `${this.summary.applied} Accounts moved, ${this.summary.skipped} skipped.`
      );
    }
  }

  stopPolling() {
    if (this.pollTimer) {
      clearInterval(this.pollTimer);
      this.pollTimer = undefined;
    }
  }
}
