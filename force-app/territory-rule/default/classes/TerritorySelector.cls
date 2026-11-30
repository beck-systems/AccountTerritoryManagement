/**
 * All configuration queries used by the assignment engine.
 *
 * Runs WITHOUT sharing on purpose: assignment happens while an ordinary rep saves an Account,
 * and that rep must not need read access to every rule, pool and pool member for routing
 * to work. Admin-facing reads go through TerritoryAdminController, which uses USER_MODE.
 */
public without sharing class TerritorySelector {
  public static final String ACCOUNT_FIELDS =
    'Id, Name, OwnerId, Segment__c, Owner_Locked__c, Matched_Territory_Rule__c, ' +
    'BillingCountry, BillingState, BillingPostalCode, ShippingCountry, ShippingState, ShippingPostalCode';

  public static List<Territory_Rule__c> activeRules() {
    return [
      SELECT
        Id,
        Name,
        Segment__c,
        Priority__c,
        Address_Type__c,
        Country__c,
        State__c,
        Postal_Code_Start__c,
        Postal_Code_End__c,
        Assigned_User__c,
        Assigned_User__r.Name,
        Assigned_User__r.IsActive,
        Assignment_Pool__c,
        Assignment_Pool__r.Name,
        Assignment_Pool__r.Is_Active__c
      FROM Territory_Rule__c
      WHERE Is_Active__c = TRUE
      ORDER BY Priority__c ASC NULLS LAST, Name ASC
    ];
  }

  /** One active default pool per segment. If an admin flags two, the oldest wins. */
  public static Map<String, Assignment_Pool__c> defaultPoolsBySegment() {
    Map<String, Assignment_Pool__c> result = new Map<String, Assignment_Pool__c>();
    for (Assignment_Pool__c pool : [
      SELECT Id, Name, Segment__c
      FROM Assignment_Pool__c
      WHERE Is_Default__c = TRUE AND Is_Active__c = TRUE AND Segment__c != NULL
      ORDER BY CreatedDate ASC, Name ASC
    ]) {
      if (!result.containsKey(pool.Segment__c)) {
        result.put(pool.Segment__c, pool);
      }
    }
    return result;
  }

  /**
   * Active members of active pools. With lockRows the rows are locked (FOR UPDATE) until the
   * transaction ends, so two Account saves at the same moment cannot pick the same "next" rep.
   * SOQL does not allow ORDER BY with FOR UPDATE; the allocator orders members itself.
   */
  public static List<Pool_Member__c> activeMembers(
    Set<Id> poolIds,
    Boolean lockRows
  ) {
    if (lockRows == true) {
      return [
        SELECT
          Id,
          Assignment_Pool__c,
          User__c,
          User__r.Name,
          User__r.IsActive,
          Weight__c,
          Max_Accounts__c,
          Assignments_Received__c,
          Last_Assigned_At__c
        FROM Pool_Member__c
        WHERE
          Assignment_Pool__c IN :poolIds
          AND Is_Active__c = TRUE
          AND Assignment_Pool__r.Is_Active__c = TRUE
        FOR UPDATE
      ];
    }
    return [
      SELECT
        Id,
        Assignment_Pool__c,
        User__c,
        User__r.Name,
        User__r.IsActive,
        Weight__c,
        Max_Accounts__c,
        Assignments_Received__c,
        Last_Assigned_At__c
      FROM Pool_Member__c
      WHERE
        Assignment_Pool__c IN :poolIds
        AND Is_Active__c = TRUE
        AND Assignment_Pool__r.Is_Active__c = TRUE
    ];
  }

  /** Number of Accounts each user owns. Users with none are returned with 0. */
  public static Map<Id, Integer> ownedAccountCounts(Set<Id> userIds) {
    Map<Id, Integer> counts = new Map<Id, Integer>();
    for (Id userId : userIds) {
      counts.put(userId, 0);
    }
    if (userIds.isEmpty()) {
      return counts;
    }
    for (AggregateResult row : [
      SELECT OwnerId ownerKey, COUNT(Id) accountCount
      FROM Account
      WHERE OwnerId IN :userIds
      GROUP BY OwnerId
    ]) {
      counts.put((Id) row.get('ownerKey'), (Integer) row.get('accountCount'));
    }
    return counts;
  }
}
