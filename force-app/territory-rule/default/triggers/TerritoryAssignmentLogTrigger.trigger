/**
 * Keeps the assignment log append-only. Edits are blocked by the Log_Is_Read_Only validation
 * rule; deletes are blocked here unless the user holds the Territory_Log_Purge permission.
 */
trigger TerritoryAssignmentLogTrigger on Territory_Assignment_Log__c(
  before delete
) {
  if (!FeatureManagement.checkPermission('Territory_Log_Purge')) {
    for (Territory_Assignment_Log__c log : Trigger.old) {
      log.addError(
        'Territory assignment logs are an audit trail and cannot be deleted without the Territory Log Purge permission.'
      );
    }
  }
}
