/**
 * Step 1 of a realignment: re-evaluates every unlocked Account (optionally one segment) against
 * today's rules and writes a preview log row for each Account that WOULD change owner or could
 * not be placed. No Account is modified and no pool counter is saved. Accounts whose current
 * owner is an eligible member of the pool they route to stay put, so pool Accounts are not
 * reshuffled just because the rotation has moved on.
 *
 * Database.Stateful keeps one allocator across chunks, so the preview spreads pool Accounts
 * across reps exactly as the apply step will.
 */
public without sharing class TerritoryRealignmentPreviewBatch implements Database.Batchable<SObject>, Database.Stateful {
  private final String segment;
  private final String runId;
  private final TerritoryPoolAllocator allocator = new TerritoryPoolAllocator(
    false
  );

  public TerritoryRealignmentPreviewBatch(String segment, String runId) {
    this.segment = segment;
    this.runId = runId;
  }

  public Database.QueryLocator start(Database.BatchableContext context) {
    String soql =
      'SELECT ' +
      TerritorySelector.ACCOUNT_FIELDS +
      ' FROM Account WHERE Segment__c != null AND Owner_Locked__c = false';
    Map<String, Object> binds = new Map<String, Object>();
    if (String.isNotBlank(segment)) {
      soql += ' AND Segment__c = :segment';
      binds.put('segment', segment);
    }
    return Database.getQueryLocatorWithBinds(
      soql,
      binds,
      AccessLevel.SYSTEM_MODE
    );
  }

  public void execute(Database.BatchableContext context, List<Account> scope) {
    List<Territory_Assignment_Log__c> previews = new List<Territory_Assignment_Log__c>();
    for (
      TerritoryAssignmentService.Decision d : TerritoryAssignmentService.decide(
        scope,
        allocator,
        true
      )
    ) {
      if (!d.isLoggable()) {
        continue;
      }
      Territory_Assignment_Log__c log = TerritoryAssignmentService.toLog(
        d,
        d.account.Id,
        TerritoryAssignmentService.SOURCE_PREVIEW
      );
      log.Is_Preview__c = true;
      log.Run_Id__c = runId;
      previews.add(log);
    }
    insert previews;
  }

  public void finish(Database.BatchableContext context) {
    // The console polls the job status and reads the preview rows by Run Id.
  }
}
