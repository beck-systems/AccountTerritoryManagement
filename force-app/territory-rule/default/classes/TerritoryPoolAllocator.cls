/**
 * Weighted round robin with capacity limits.
 *
 * Each member's "load" is Assignments_Received__c / Weight__c. The next Account goes to the
 * eligible member with the lowest load; ties go to whoever has waited longest. A weight-2 rep
 * therefore receives about twice as many Accounts as a weight-1 rep, and the rotation state lives
 * on each member record, so adding or removing a rep never scrambles everyone else's position.
 *
 * Eligible = member active, Salesforce user active, and (if Max_Accounts__c is set) the user owns
 * fewer Accounts than that cap.
 *
 * In-memory state is kept between calls, so one allocator can serve a whole trigger chunk or,
 * because it is serializable, a whole Database.Stateful realignment preview.
 */
public without sharing class TerritoryPoolAllocator {
  private final Boolean lockRows;
  private final Map<Id, List<Pool_Member__c>> membersByPool = new Map<Id, List<Pool_Member__c>>();
  private final Map<Id, Integer> ownedByUser = new Map<Id, Integer>();
  private final Map<Id, Pool_Member__c> changed = new Map<Id, Pool_Member__c>();
  private final Map<Id, Integer> pickOrder = new Map<Id, Integer>();
  private Integer picks = 0;

  /** @param lockRows true when the picks will be saved (trigger); false for previews and simulations. */
  public TerritoryPoolAllocator(Boolean lockRows) {
    this.lockRows = lockRows == true;
  }

  /** Loads members for any pools not loaded yet. Safe to call repeatedly. */
  public void load(Set<Id> poolIds) {
    Set<Id> missing = new Set<Id>();
    for (Id poolId : poolIds) {
      if (poolId != null && !membersByPool.containsKey(poolId)) {
        missing.add(poolId);
        membersByPool.put(poolId, new List<Pool_Member__c>());
      }
    }
    if (missing.isEmpty()) {
      return;
    }
    Set<Id> cappedUsers = new Set<Id>();
    for (
      Pool_Member__c member : TerritorySelector.activeMembers(missing, lockRows)
    ) {
      membersByPool.get(member.Assignment_Pool__c).add(member);
      if (
        member.Max_Accounts__c != null &&
        !ownedByUser.containsKey(member.User__c)
      ) {
        cappedUsers.add(member.User__c);
      }
    }
    ownedByUser.putAll(TerritorySelector.ownedAccountCounts(cappedUsers));
  }

  /** Picks the next member from the pool and records the pick in memory. Returns null if nobody is eligible. */
  public Pool_Member__c next(Id poolId) {
    List<Pool_Member__c> members = membersByPool.get(poolId);
    if (members == null) {
      return null;
    }
    Pool_Member__c best;
    Decimal bestLoad;
    for (Pool_Member__c member : members) {
      if (!isEligible(member)) {
        continue;
      }
      Decimal memberLoad = load(member);
      if (
        best == null ||
        memberLoad < bestLoad ||
        (memberLoad == bestLoad && waitedLonger(member, best))
      ) {
        best = member;
        bestLoad = memberLoad;
      }
    }
    if (best != null) {
      best.Assignments_Received__c = received(best) + 1;
      best.Last_Assigned_At__c = System.now();
      pickOrder.put(best.Id, picks++);
      if (best.Max_Accounts__c != null) {
        ownedByUser.put(best.User__c, owned(best.User__c) + 1);
      }
      changed.put(best.Id, best);
    }
    return best;
  }

  /**
   * True when the user is an active, eligible member of the (loaded) pool. Used by realignment to
   * leave an Account with its current owner instead of rotating it to someone else in the same pool.
   * The owner already holds the Account, so a capacity cap only counts against them when exceeded.
   */
  public Boolean isEligibleMember(Id poolId, Id userId) {
    List<Pool_Member__c> members = membersByPool.get(poolId);
    if (members == null || userId == null) {
      return false;
    }
    for (Pool_Member__c member : members) {
      if (member.User__c != userId) {
        continue;
      }
      return member.User__r != null &&
        member.User__r.IsActive == true &&
        (member.Max_Accounts__c == null ||
        owned(member.User__c) <= member.Max_Accounts__c);
    }
    return false;
  }

  /** Saves the updated rotation counters. Call once, after all picks in the transaction. */
  public void commitChanges() {
    if (changed.isEmpty()) {
      return;
    }
    List<Pool_Member__c> updates = new List<Pool_Member__c>();
    for (Pool_Member__c member : changed.values()) {
      updates.add(
        new Pool_Member__c(
          Id = member.Id,
          Assignments_Received__c = member.Assignments_Received__c,
          Last_Assigned_At__c = member.Last_Assigned_At__c
        )
      );
    }
    update updates;
    changed.clear();
  }

  /**
   * Before-insert hook for Pool_Member__c. A new rep starts at the pool's current lowest load
   * instead of 0; otherwise they would receive every new Account until they "caught up".
   */
  public static void seedNewMembers(List<Pool_Member__c> newMembers) {
    Set<Id> poolIds = new Set<Id>();
    for (Pool_Member__c member : newMembers) {
      if (
        member.Assignments_Received__c == null ||
        member.Assignments_Received__c == 0
      ) {
        poolIds.add(member.Assignment_Pool__c);
      }
    }
    if (poolIds.isEmpty()) {
      return;
    }
    Map<Id, Decimal> lowestLoad = new Map<Id, Decimal>();
    for (Pool_Member__c existing : [
      SELECT Assignment_Pool__c, Assignments_Received__c, Weight__c
      FROM Pool_Member__c
      WHERE Assignment_Pool__c IN :poolIds AND Is_Active__c = TRUE
    ]) {
      Decimal existingLoad = load(existing);
      Decimal current = lowestLoad.get(existing.Assignment_Pool__c);
      if (current == null || existingLoad < current) {
        lowestLoad.put(existing.Assignment_Pool__c, existingLoad);
      }
    }
    for (Pool_Member__c member : newMembers) {
      Decimal poolLoad = lowestLoad.get(member.Assignment_Pool__c);
      if (
        poolLoad != null &&
        (member.Assignments_Received__c == null ||
        member.Assignments_Received__c == 0)
      ) {
        member.Assignments_Received__c = (poolLoad * weight(member))
          .setScale(0, System.RoundingMode.DOWN);
      }
    }
  }

  private Boolean isEligible(Pool_Member__c member) {
    if (member.User__r == null || member.User__r.IsActive != true) {
      return false;
    }
    return member.Max_Accounts__c == null ||
      owned(member.User__c) < member.Max_Accounts__c;
  }

  /** True when a has waited longer than b: not yet picked in this run, then oldest last assignment. */
  private Boolean waitedLonger(Pool_Member__c a, Pool_Member__c b) {
    Integer orderA = pickOrder.get(a.Id);
    Integer orderB = pickOrder.get(b.Id);
    if (orderA != orderB) {
      if (orderA == null) {
        return true;
      }
      if (orderB == null) {
        return false;
      }
      return orderA < orderB;
    }
    Datetime lastA = a.Last_Assigned_At__c;
    Datetime lastB = b.Last_Assigned_At__c;
    if (lastA != lastB) {
      if (lastA == null) {
        return true;
      }
      if (lastB == null) {
        return false;
      }
      return lastA < lastB;
    }
    return String.valueOf(a.Id) < String.valueOf(b.Id);
  }

  private Integer owned(Id userId) {
    Integer count = ownedByUser.get(userId);
    return count == null ? 0 : count;
  }

  private static Decimal received(Pool_Member__c member) {
    return member.Assignments_Received__c == null
      ? 0
      : member.Assignments_Received__c;
  }

  private static Decimal weight(Pool_Member__c member) {
    return (member.Weight__c == null ||
      member.Weight__c < 1)
      ? 1
      : member.Weight__c;
  }

  private static Decimal load(Pool_Member__c member) {
    return received(member).divide(weight(member), 6);
  }
}
