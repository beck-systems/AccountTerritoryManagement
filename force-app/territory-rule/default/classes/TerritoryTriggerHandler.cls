/**
 * Account trigger handler.
 *
 * BEFORE insert/update: decide owners and set OwnerId directly on the records being saved.
 *   No second DML on Account, so no recursion and nothing to guard with a static flag.
 * AFTER insert/update: the records now have Ids, so write the audit logs and hand owner
 *   changes to TerritoryOwnershipCascade (Contacts and open Opportunities).
 *
 * An Account is (re)assigned when it is inserted, or when its segment or any billing/shipping
 * country, state or postal code changes, unless Owner_Locked__c is checked.
 */
public without sharing class TerritoryTriggerHandler {
  /** Set by code that must save Accounts without routing (migrations, realignment apply). */
  public static Boolean bypassed = false;

  private static final String BYPASS_PERMISSION = 'Territory_Management_Bypass';

  /** Decisions made in before-insert, waiting for after-insert. A stack, so nested inserts pair up correctly. */
  private static final List<List<TerritoryAssignmentService.Decision>> pendingInserts = new List<List<TerritoryAssignmentService.Decision>>();
  private static final Map<Id, TerritoryAssignmentService.Decision> pendingUpdates = new Map<Id, TerritoryAssignmentService.Decision>();
  /**
   * Routing-field values each Account was last routed with in this transaction. A workflow or
   * flow re-fire arrives with the same values and is skipped, so the rotation never advances twice;
   * a genuine later change in the same transaction has different values and is routed again.
   */
  private static final Map<Id, String> routedFingerprints = new Map<Id, String>();

  public static void run() {
    if (isBypassed()) {
      return;
    }
    switch on Trigger.operationType {
      when BEFORE_INSERT {
        beforeInsert((List<Account>) Trigger.new);
      }
      when AFTER_INSERT {
        afterInsert((List<Account>) Trigger.new);
      }
      when BEFORE_UPDATE {
        beforeUpdate(
          (List<Account>) Trigger.new,
          (Map<Id, Account>) Trigger.oldMap
        );
      }
      when AFTER_UPDATE {
        afterUpdate((List<Account>) Trigger.new);
      }
    }
  }

  @TestVisible
  private static Boolean isBypassed() {
    return bypassed == true ||
      FeatureManagement.checkPermission(BYPASS_PERMISSION);
  }

  private static void beforeInsert(List<Account> newAccounts) {
    List<Account> eligible = new List<Account>();
    List<Integer> positions = new List<Integer>();
    for (Integer i = 0; i < newAccounts.size(); i++) {
      if (isRoutable(newAccounts[i])) {
        eligible.add(newAccounts[i]);
        positions.add(i);
      }
    }
    List<TerritoryAssignmentService.Decision> decisions = decideAndApply(
      eligible
    );
    for (TerritoryAssignmentService.Decision d : decisions) {
      d.position = positions[d.position];
    }
    pendingInserts.add(decisions);
  }

  private static void afterInsert(List<Account> newAccounts) {
    if (pendingInserts.isEmpty()) {
      return;
    }
    List<TerritoryAssignmentService.Decision> decisions = pendingInserts.remove(
      pendingInserts.size() - 1
    );
    List<Territory_Assignment_Log__c> logs = new List<Territory_Assignment_Log__c>();
    for (TerritoryAssignmentService.Decision d : decisions) {
      if (d.position >= newAccounts.size()) {
        continue;
      }
      Id accountId = newAccounts[d.position].Id;
      routedFingerprints.put(accountId, fingerprint(newAccounts[d.position]));
      if (d.isLoggable()) {
        logs.add(
          TerritoryAssignmentService.toLog(
            d,
            accountId,
            TerritoryAssignmentService.SOURCE_INSERT
          )
        );
      }
    }
    insert logs;
  }

  private static void beforeUpdate(
    List<Account> newAccounts,
    Map<Id, Account> oldMap
  ) {
    List<Account> eligible = new List<Account>();
    for (Account acc : newAccounts) {
      if (
        isRoutable(acc) &&
        routingFieldsChanged(acc, oldMap.get(acc.Id)) &&
        routedFingerprints.get(acc.Id) != fingerprint(acc)
      ) {
        eligible.add(acc);
      }
    }
    for (TerritoryAssignmentService.Decision d : decideAndApply(eligible)) {
      pendingUpdates.put(d.account.Id, d);
      routedFingerprints.put(d.account.Id, fingerprint(d.account));
    }
  }

  private static void afterUpdate(List<Account> newAccounts) {
    List<Territory_Assignment_Log__c> logs = new List<Territory_Assignment_Log__c>();
    Map<Id, Id> previousOwners = new Map<Id, Id>();
    Map<Id, Id> newOwners = new Map<Id, Id>();
    for (Account acc : newAccounts) {
      TerritoryAssignmentService.Decision d = pendingUpdates.remove(acc.Id);
      if (d == null) {
        continue;
      }
      if (d.isLoggable()) {
        logs.add(
          TerritoryAssignmentService.toLog(
            d,
            acc.Id,
            TerritoryAssignmentService.SOURCE_UPDATE
          )
        );
      }
      if (d.ownerChanges()) {
        previousOwners.put(acc.Id, d.previousOwnerId);
        newOwners.put(acc.Id, d.newOwnerId);
      }
    }
    insert logs;
    TerritoryOwnershipCascade.schedule(previousOwners, newOwners);
  }

  private static List<TerritoryAssignmentService.Decision> decideAndApply(
    List<Account> accounts
  ) {
    if (accounts.isEmpty()) {
      return new List<TerritoryAssignmentService.Decision>();
    }
    TerritoryPoolAllocator allocator = new TerritoryPoolAllocator(true);
    List<TerritoryAssignmentService.Decision> decisions = TerritoryAssignmentService.decide(
      accounts,
      allocator
    );
    TerritoryAssignmentService.applyToRecords(decisions);
    allocator.commitChanges();
    return decisions;
  }

  private static Boolean isRoutable(Account acc) {
    return String.isNotBlank(acc.Segment__c) && acc.Owner_Locked__c != true;
  }

  private static String fingerprint(Account acc) {
    return String.join(
      new List<String>{
        acc.Segment__c,
        acc.BillingCountry,
        acc.BillingState,
        acc.BillingPostalCode,
        acc.ShippingCountry,
        acc.ShippingState,
        acc.ShippingPostalCode
      },
      '|'
    );
  }

  private static Boolean routingFieldsChanged(Account acc, Account old) {
    return acc.Segment__c != old.Segment__c ||
      acc.BillingCountry != old.BillingCountry ||
      acc.BillingState != old.BillingState ||
      acc.BillingPostalCode != old.BillingPostalCode ||
      acc.ShippingCountry != old.ShippingCountry ||
      acc.ShippingState != old.ShippingState ||
      acc.ShippingPostalCode != old.ShippingPostalCode;
  }
}
