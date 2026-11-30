/**
 * When an Account changes owner, moves its Contacts and open Opportunities that the previous
 * owner held. Records owned by someone else (a specialist, a partner rep) are left alone.
 * Closed Opportunities are never touched, so historical bookings keep their original owner.
 *
 * Controlled by the Territory_Setting__mdt "Default" record. Runs as a Queueable from the trigger
 * so the rep's save stays fast, or inline when already in async context.
 */
public without sharing class TerritoryOwnershipCascade implements Queueable {
  private final Map<Id, Id> previousOwnerByAccount;
  private final Map<Id, Id> newOwnerByAccount;

  public TerritoryOwnershipCascade(
    Map<Id, Id> previousOwnerByAccount,
    Map<Id, Id> newOwnerByAccount
  ) {
    this.previousOwnerByAccount = previousOwnerByAccount;
    this.newOwnerByAccount = newOwnerByAccount;
  }

  public static void schedule(
    Map<Id, Id> previousOwnerByAccount,
    Map<Id, Id> newOwnerByAccount
  ) {
    if (newOwnerByAccount == null || newOwnerByAccount.isEmpty()) {
      return;
    }
    Territory_Setting__mdt setting = settings();
    if (
      !setting.Cascade_Contacts__c && !setting.Cascade_Open_Opportunities__c
    ) {
      return;
    }
    TerritoryOwnershipCascade job = new TerritoryOwnershipCascade(
      previousOwnerByAccount,
      newOwnerByAccount
    );
    Boolean alreadyAsync =
      System.isBatch() ||
      System.isFuture() ||
      System.isQueueable();
    if (
      alreadyAsync ||
      Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()
    ) {
      job.run();
    } else {
      System.enqueueJob(job);
    }
  }

  public void execute(QueueableContext context) {
    run();
  }

  public void run() {
    Territory_Setting__mdt setting = settings();
    Set<Id> accountIds = newOwnerByAccount.keySet();
    List<SObject> updates = new List<SObject>();

    if (setting.Cascade_Contacts__c) {
      for (Contact c : [
        SELECT Id, AccountId, OwnerId
        FROM Contact
        WHERE AccountId IN :accountIds
      ]) {
        if (c.OwnerId == previousOwnerByAccount.get(c.AccountId)) {
          updates.add(
            new Contact(Id = c.Id, OwnerId = newOwnerByAccount.get(c.AccountId))
          );
        }
      }
    }
    if (setting.Cascade_Open_Opportunities__c) {
      for (Opportunity o : [
        SELECT Id, AccountId, OwnerId
        FROM Opportunity
        WHERE AccountId IN :accountIds AND IsClosed = FALSE
      ]) {
        if (o.OwnerId == previousOwnerByAccount.get(o.AccountId)) {
          updates.add(
            new Opportunity(
              Id = o.Id,
              OwnerId = newOwnerByAccount.get(o.AccountId)
            )
          );
        }
      }
    }
    if (updates.isEmpty()) {
      return;
    }
    // Partial success: one Contact failing a validation rule should not stop the rest from moving.
    for (Database.SaveResult result : Database.update(updates, false)) {
      if (!result.isSuccess()) {
        System.debug(
          LoggingLevel.WARN,
          'Territory cascade could not move ' +
            result.getId() +
            ': ' +
            result.getErrors()[0].getMessage()
        );
      }
    }
  }

  @TestVisible
  private static Territory_Setting__mdt settingOverride;

  private static Territory_Setting__mdt settings() {
    if (settingOverride != null) {
      return settingOverride;
    }
    Territory_Setting__mdt setting = Territory_Setting__mdt.getInstance(
      'Default'
    );
    if (setting == null) {
      setting = new Territory_Setting__mdt(
        Cascade_Contacts__c = true,
        Cascade_Open_Opportunities__c = true
      );
    }
    return setting;
  }
}
