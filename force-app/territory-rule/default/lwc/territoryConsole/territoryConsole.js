import { LightningElement, wire } from "lwc";
import { getObjectInfo, getPicklistValues } from "lightning/uiObjectInfoApi";
import ACCOUNT_OBJECT from "@salesforce/schema/Account";
import SEGMENT_FIELD from "@salesforce/schema/Account.Segment__c";

/**
 * Shell for the Territory Management app page. Loads the segment list once (from the
 * Territory_Segment global value set, via the Account field) and hands it to each tab,
 * so no component hardcodes business segments.
 */
export default class TerritoryConsole extends LightningElement {
  segmentOptions = [];
  activeTab = "rules";

  @wire(getObjectInfo, { objectApiName: ACCOUNT_OBJECT })
  accountInfo;

  @wire(getPicklistValues, {
    recordTypeId: "$accountInfo.data.defaultRecordTypeId",
    fieldApiName: SEGMENT_FIELD
  })
  wiredSegments({ data }) {
    if (data) {
      this.segmentOptions = data.values.map((v) => ({
        label: v.label,
        value: v.value
      }));
    }
  }

  handleTabActive(event) {
    this.activeTab = event.target.value;
  }

  /** Lets one tab send the user to another, e.g. "Simulate this rule" -> Simulator. */
  handleNavigate(event) {
    this.activeTab = event.detail.tab;
  }
}
