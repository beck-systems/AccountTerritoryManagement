/**
 * The assignment engine. Decides who should own each Account and records why.
 *
 * Order of precedence for an unlocked Account with a segment:
 *   1. First active Territory Rule that matches (lowest Priority__c wins).
 *      - Rule with an Assigned User: that user.
 *      - Rule with an Assignment Pool: next rep in that pool's weighted rotation.
 *   2. No rule matched, or the rule's pool had nobody eligible: the segment's Default pool.
 *   3. Still nobody: the owner is left unchanged and an "Unassigned" log explains why.
 *
 * decide() never performs DML on Accounts, so the same logic serves the before-trigger (which
 * just sets OwnerId on the records being saved), the realignment preview (which only writes
 * logs) and the simulator (which writes nothing).
 */
public without sharing class TerritoryAssignmentService {
  public static final String METHOD_RULE = 'Rule Match';
  public static final String METHOD_ROUND_ROBIN = 'Round Robin';
  public static final String METHOD_MANUAL = 'Manual';
  public static final String METHOD_UNASSIGNED = 'Unassigned';

  public static final String SOURCE_INSERT = 'Insert';
  public static final String SOURCE_UPDATE = 'Update';
  public static final String SOURCE_MANUAL = 'Manual';
  public static final String SOURCE_PREVIEW = 'Realignment Preview';
  public static final String SOURCE_REALIGNMENT = 'Realignment';

  public class TerritoryException extends Exception {
  }

  /** The outcome for one Account. */
  public class Decision {
    public Account account;
    /** Position in the caller's list; the trigger handler uses it to find the record's Id after insert. */
    public Integer position;
    public Id previousOwnerId;
    public Id newOwnerId;
    public String method;
    public Territory_Rule__c rule;
    public Id poolId;
    public String notes;

    public Decision(Account account) {
      this.account = account;
      this.previousOwnerId = account.OwnerId;
    }

    public Boolean ownerChanges() {
      return newOwnerId != null && newOwnerId != previousOwnerId;
    }

    /** Worth an audit row: the owner moves, or we could not place the Account. */
    public Boolean isLoggable() {
      return ownerChanges() || method == METHOD_UNASSIGNED;
    }

    public void resolve(Id ownerId, String method, Id poolId, String notes) {
      this.newOwnerId = ownerId;
      this.method = method;
      this.poolId = poolId;
      this.notes = notes;
    }
  }

  public static List<Decision> decide(
    List<Account> accounts,
    TerritoryPoolAllocator allocator
  ) {
    return decide(accounts, allocator, false);
  }

  /**
   * @param keepEligibleOwners true for realignment: when an Account routes to a pool and its
   *   current owner is an eligible member of that pool, it stays with them instead of being
   *   rotated to someone else. Rules that name a specific user always win.
   */
  public static List<Decision> decide(
    List<Account> accounts,
    TerritoryPoolAllocator allocator,
    Boolean keepEligibleOwners
  ) {
    List<Decision> decisions = new List<Decision>();
    if (accounts == null || accounts.isEmpty()) {
      return decisions;
    }
    TerritoryRuleMatcher matcher = new TerritoryRuleMatcher(
      TerritorySelector.activeRules()
    );
    Map<String, Assignment_Pool__c> defaultPools = TerritorySelector.defaultPoolsBySegment();

    Set<Id> poolsNeeded = new Set<Id>();
    for (Integer i = 0; i < accounts.size(); i++) {
      Decision d = new Decision(accounts[i]);
      d.position = i;
      d.rule = matcher.match(d.account, false).rule;
      if (d.rule != null && d.rule.Assigned_User__c != null) {
        d.resolve(
          d.rule.Assigned_User__c,
          METHOD_RULE,
          null,
          'Matched ' + describe(d.rule) + '.'
        );
      } else {
        if (d.rule != null) {
          poolsNeeded.add(d.rule.Assignment_Pool__c);
        }
        Assignment_Pool__c defaultPool = defaultPools.get(d.account.Segment__c);
        if (defaultPool != null) {
          poolsNeeded.add(defaultPool.Id);
        }
      }
      decisions.add(d);
    }

    if (!poolsNeeded.isEmpty()) {
      allocator.load(poolsNeeded);
    }
    for (Decision d : decisions) {
      if (d.method == null) {
        assignFromPools(
          d,
          defaultPools.get(d.account.Segment__c),
          allocator,
          keepEligibleOwners == true
        );
      }
    }
    return decisions;
  }

  private static void assignFromPools(
    Decision d,
    Assignment_Pool__c defaultPool,
    TerritoryPoolAllocator allocator,
    Boolean keepEligibleOwners
  ) {
    List<String> notes = new List<String>();
    if (d.rule != null) {
      String poolName = d.rule.Assignment_Pool__r != null
        ? d.rule.Assignment_Pool__r.Name
        : 'pool';
      if (
        keepEligibleOwners &&
        allocator.isEligibleMember(d.rule.Assignment_Pool__c, d.account.OwnerId)
      ) {
        d.resolve(
          d.account.OwnerId,
          METHOD_ROUND_ROBIN,
          d.rule.Assignment_Pool__c,
          'Matched ' +
            describe(d.rule) +
            '; current owner is already a member of pool ' +
            poolName +
            '.'
        );
        return;
      }
      Pool_Member__c member = allocator.next(d.rule.Assignment_Pool__c);
      if (member != null) {
        d.resolve(
          member.User__c,
          METHOD_ROUND_ROBIN,
          d.rule.Assignment_Pool__c,
          'Matched ' +
            describe(d.rule) +
            '; pool ' +
            poolName +
            ' rotated to ' +
            member.User__r.Name +
            '.'
        );
        return;
      }
      notes.add(
        'Matched ' +
          describe(d.rule) +
          ' but pool ' +
          poolName +
          ' has no eligible members'
      );
    } else {
      notes.add('No territory rule matched');
    }

    Boolean defaultAlreadyTried =
      defaultPool != null &&
      d.rule != null &&
      defaultPool.Id == d.rule.Assignment_Pool__c;
    if (defaultPool != null && !defaultAlreadyTried) {
      if (
        keepEligibleOwners &&
        allocator.isEligibleMember(defaultPool.Id, d.account.OwnerId)
      ) {
        notes.add(
          'current owner is already a member of default pool ' +
          defaultPool.Name
        );
        d.resolve(
          d.account.OwnerId,
          METHOD_ROUND_ROBIN,
          defaultPool.Id,
          String.join(notes, '; ') + '.'
        );
        return;
      }
      Pool_Member__c member = allocator.next(defaultPool.Id);
      if (member != null) {
        notes.add(
          'default pool ' +
            defaultPool.Name +
            ' rotated to ' +
            member.User__r.Name
        );
        d.resolve(
          member.User__c,
          METHOD_ROUND_ROBIN,
          defaultPool.Id,
          String.join(notes, '; ') + '.'
        );
        return;
      }
      notes.add(
        'default pool ' + defaultPool.Name + ' has no eligible members'
      );
    } else if (defaultPool == null) {
      notes.add(
        'segment ' + d.account.Segment__c + ' has no active default pool'
      );
    }
    d.resolve(
      null,
      METHOD_UNASSIGNED,
      null,
      String.join(notes, '; ') + '. Owner left unchanged.'
    );
  }

  /** Applies decisions to records that are still being saved (before-trigger context). */
  public static void applyToRecords(List<Decision> decisions) {
    for (Decision d : decisions) {
      if (d.newOwnerId != null) {
        d.account.OwnerId = d.newOwnerId;
        d.account.Matched_Territory_Rule__c = d.rule != null ? d.rule.Id : null;
      }
    }
  }

  public static Territory_Assignment_Log__c toLog(
    Decision d,
    Id accountId,
    String triggeredBy
  ) {
    return new Territory_Assignment_Log__c(
      Account__c = accountId,
      Assigned_To__c = d.newOwnerId,
      Previous_Owner__c = d.previousOwnerId,
      Assignment_Method__c = d.method,
      Assignment_Pool__c = d.poolId,
      Matched_Rule__c = d.rule != null ? d.rule.Name : null,
      Business_Line__c = d.account.Segment__c,
      Triggered_By__c = triggeredBy,
      Notes__c = d.notes
    );
  }

  // ---------------------------------------------------------------------------------------------
  // Manual reassignment
  // ---------------------------------------------------------------------------------------------

  public static void manualAssign(Id accountId, Id userId) {
    manualAssign(accountId, userId, false);
  }

  /**
   * Reassigns an Account by hand. With lockOwner the Account is also locked, so later address
   * or segment changes and realignment runs will not move it.
   */
  public static void manualAssign(Id accountId, Id userId, Boolean lockOwner) {
    List<User> users = [
      SELECT Id, Name, IsActive
      FROM User
      WHERE Id = :userId
      LIMIT 1
    ];
    if (users.isEmpty() || !users[0].IsActive) {
      throw new TerritoryException('Choose an active user as the new owner.');
    }
    Account acc = [
      SELECT Id, OwnerId, Segment__c
      FROM Account
      WHERE Id = :accountId
      LIMIT 1
    ];
    Id previousOwnerId = acc.OwnerId;

    update new Account(
      Id = accountId,
      OwnerId = userId,
      Owner_Locked__c = lockOwner == true,
      Matched_Territory_Rule__c = null
    );

    insert new Territory_Assignment_Log__c(
      Account__c = accountId,
      Assigned_To__c = userId,
      Previous_Owner__c = previousOwnerId,
      Assignment_Method__c = METHOD_MANUAL,
      Business_Line__c = acc.Segment__c,
      Triggered_By__c = SOURCE_MANUAL,
      Notes__c = 'Manually reassigned to ' +
        users[0].Name +
        (lockOwner == true ? ' and owner locked.' : '.')
    );

    if (previousOwnerId != userId) {
      TerritoryOwnershipCascade.schedule(
        new Map<Id, Id>{ accountId => previousOwnerId },
        new Map<Id, Id>{ accountId => userId }
      );
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Realignment apply
  // ---------------------------------------------------------------------------------------------

  /**
   * Executes preview rows exactly as previewed ("what you saw is what you get").
   * An Account is skipped, with a log row saying why, when it was locked or changed owner after
   * the preview, or when the target user has since been deactivated.
   */
  public static void applyPreview(
    List<Territory_Assignment_Log__c> previews,
    String runId
  ) {
    Set<Id> accountIds = new Set<Id>();
    Set<Id> userIds = new Set<Id>();
    Set<String> ruleNames = new Set<String>();
    Set<Id> poolIds = new Set<Id>();
    for (Territory_Assignment_Log__c preview : previews) {
      accountIds.add(preview.Account__c);
      userIds.add(preview.Assigned_To__c);
      if (preview.Matched_Rule__c != null) {
        ruleNames.add(preview.Matched_Rule__c);
      }
      if (preview.Assignment_Pool__c != null) {
        poolIds.add(preview.Assignment_Pool__c);
      }
    }
    Map<Id, Account> accounts = new Map<Id, Account>(
      [SELECT Id, OwnerId, Owner_Locked__c FROM Account WHERE Id IN :accountIds]
    );
    Map<Id, User> users = new Map<Id, User>(
      [SELECT Id, IsActive FROM User WHERE Id IN :userIds]
    );
    Map<String, Id> ruleIdByName = new Map<String, Id>();
    for (Territory_Rule__c rule : [
      SELECT Id, Name
      FROM Territory_Rule__c
      WHERE Name IN :ruleNames
    ]) {
      ruleIdByName.put(rule.Name, rule.Id);
    }

    List<Account> updates = new List<Account>();
    List<Territory_Assignment_Log__c> logs = new List<Territory_Assignment_Log__c>();
    Map<Id, Id> previousOwners = new Map<Id, Id>();
    Map<Id, Id> newOwners = new Map<Id, Id>();
    Map<String, Integer> picksByPoolAndUser = new Map<String, Integer>();

    for (Territory_Assignment_Log__c preview : previews) {
      Account acc = accounts.get(preview.Account__c);
      if (acc == null) {
        continue;
      }
      String skipReason = null;
      User target = users.get(preview.Assigned_To__c);
      if (acc.Owner_Locked__c) {
        skipReason = 'the owner was locked after the preview';
      } else if (acc.OwnerId != preview.Previous_Owner__c) {
        skipReason = 'the owner changed after the preview';
      } else if (target == null || !target.IsActive) {
        skipReason = 'the previewed owner is no longer active';
      }

      Territory_Assignment_Log__c log = new Territory_Assignment_Log__c(
        Account__c = acc.Id,
        Previous_Owner__c = acc.OwnerId,
        Business_Line__c = preview.Business_Line__c,
        Triggered_By__c = SOURCE_REALIGNMENT,
        Run_Id__c = runId,
        Is_Preview__c = false
      );
      if (skipReason != null) {
        log.Assignment_Method__c = METHOD_UNASSIGNED;
        log.Notes__c = 'Skipped: ' + skipReason + '.';
        logs.add(log);
        continue;
      }
      log.Assigned_To__c = preview.Assigned_To__c;
      log.Assignment_Method__c = preview.Assignment_Method__c;
      log.Assignment_Pool__c = preview.Assignment_Pool__c;
      log.Matched_Rule__c = preview.Matched_Rule__c;
      log.Notes__c = preview.Notes__c;
      logs.add(log);

      updates.add(
        new Account(
          Id = acc.Id,
          OwnerId = preview.Assigned_To__c,
          Matched_Territory_Rule__c = preview.Matched_Rule__c == null
            ? null
            : ruleIdByName.get(preview.Matched_Rule__c)
        )
      );
      previousOwners.put(acc.Id, acc.OwnerId);
      newOwners.put(acc.Id, preview.Assigned_To__c);
      if (preview.Assignment_Pool__c != null) {
        String key = preview.Assignment_Pool__c + ':' + preview.Assigned_To__c;
        Integer count = picksByPoolAndUser.get(key);
        picksByPoolAndUser.put(key, count == null ? 1 : count + 1);
      }
    }

    Boolean wasBypassed = TerritoryTriggerHandler.bypassed;
    TerritoryTriggerHandler.bypassed = true;
    try {
      update updates;
    } finally {
      TerritoryTriggerHandler.bypassed = wasBypassed;
    }
    insert logs;
    creditPoolMembers(poolIds, picksByPoolAndUser);
    TerritoryOwnershipCascade.schedule(previousOwners, newOwners);
  }

  /** Keeps the pool rotation fair after a realignment by crediting the reps who received Accounts. */
  private static void creditPoolMembers(
    Set<Id> poolIds,
    Map<String, Integer> picksByPoolAndUser
  ) {
    if (picksByPoolAndUser.isEmpty()) {
      return;
    }
    List<Pool_Member__c> updates = new List<Pool_Member__c>();
    for (Pool_Member__c member : [
      SELECT Id, Assignment_Pool__c, User__c, Assignments_Received__c
      FROM Pool_Member__c
      WHERE Assignment_Pool__c IN :poolIds
      FOR UPDATE
    ]) {
      Integer picks = picksByPoolAndUser.get(
        member.Assignment_Pool__c + ':' + member.User__c
      );
      if (picks != null) {
        Decimal received = member.Assignments_Received__c == null
          ? 0
          : member.Assignments_Received__c;
        updates.add(
          new Pool_Member__c(
            Id = member.Id,
            Assignments_Received__c = received + picks,
            Last_Assigned_At__c = System.now()
          )
        );
      }
    }
    update updates;
  }

  private static String describe(Territory_Rule__c rule) {
    return rule.Name + ' (priority ' + rule.Priority__c + ')';
  }
}
