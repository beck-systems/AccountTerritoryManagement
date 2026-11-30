/**
 * Step 2 of a realignment: applies a reviewed preview, row by row, exactly as previewed.
 * See TerritoryAssignmentService.applyPreview for the safety checks.
 */
public without sharing class TerritoryRealignmentApplyBatch implements Database.Batchable<SObject> {
  private final String runId;

  public TerritoryRealignmentApplyBatch(String runId) {
    this.runId = runId;
  }

  public Database.QueryLocator start(Database.BatchableContext context) {
    return Database.getQueryLocatorWithBinds(
      'SELECT Id, Account__c, Assigned_To__c, Previous_Owner__c, Assignment_Method__c, Assignment_Pool__c, ' +
        'Matched_Rule__c, Business_Line__c, Notes__c ' +
        'FROM Territory_Assignment_Log__c ' +
        'WHERE Run_Id__c = :runId AND Is_Preview__c = true AND Assigned_To__c != null AND Account__c != null',
      new Map<String, Object>{ 'runId' => runId },
      AccessLevel.SYSTEM_MODE
    );
  }

  public void execute(
    Database.BatchableContext context,
    List<Territory_Assignment_Log__c> scope
  ) {
    TerritoryAssignmentService.applyPreview(scope, runId);
  }

  public void finish(Database.BatchableContext context) {
  }
}
