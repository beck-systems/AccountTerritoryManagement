/**
 * Server side of the Territory Management console.
 *
 * Security model:
 *   - Reads use WITH USER_MODE, so object, field and record access of the signed-in user apply.
 *   - Rule and pool edits do not come through here at all: the console uses Lightning Data Service
 *     record forms, which enforce the same checks plus validation rules and page layouts.
 *   - Actions that change owners at scale (realignment) require Territory Rule edit access, which
 *     only the Territory Manager permission set grants.
 *   - Manual reassignment checks UserRecordAccess.HasTransferAccess for the Account first.
 */
public with sharing class TerritoryAdminController {
  private static final String STATUS_RECEIVING = 'Receiving';

  // ---------------------------------------------------------------------------------------------
  // Rules and pools
  // ---------------------------------------------------------------------------------------------

  @AuraEnabled(cacheable=true)
  public static List<Territory_Rule__c> getRules() {
    try {
      return [
        SELECT
          Id,
          Name,
          Segment__c,
          Priority__c,
          Is_Active__c,
          Address_Type__c,
          Country__c,
          State__c,
          Postal_Code_Start__c,
          Postal_Code_End__c,
          Description__c,
          Assigned_User__c,
          Assigned_User__r.Name,
          Assigned_User__r.IsActive,
          Assignment_Pool__c,
          Assignment_Pool__r.Name,
          Assignment_Pool__r.Is_Active__c
        FROM Territory_Rule__c
        WITH USER_MODE
        ORDER BY Priority__c ASC NULLS LAST, Name ASC
        LIMIT 2000
      ];
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  @AuraEnabled(cacheable=true)
  public static List<PoolView> getPools() {
    try {
      List<Assignment_Pool__c> pools = [
        SELECT
          Id,
          Name,
          Segment__c,
          Is_Default__c,
          Is_Active__c,
          Description__c,
          (
            SELECT
              Id,
              User__c,
              User__r.Name,
              User__r.IsActive,
              Is_Active__c,
              Weight__c,
              Max_Accounts__c,
              Assignments_Received__c,
              Last_Assigned_At__c
            FROM Pool_Members__r
            ORDER BY User__r.Name
          )
        FROM Assignment_Pool__c
        WITH USER_MODE
        ORDER BY Segment__c ASC NULLS LAST, Name ASC
        LIMIT 500
      ];

      Set<Id> userIds = new Set<Id>();
      for (Assignment_Pool__c pool : pools) {
        for (Pool_Member__c member : pool.Pool_Members__r) {
          userIds.add(member.User__c);
        }
      }
      Map<Id, Integer> ownedCounts = TerritorySelector.ownedAccountCounts(
        userIds
      );

      Map<Id, Integer> ruleCounts = new Map<Id, Integer>();
      for (AggregateResult row : [
        SELECT Assignment_Pool__c poolKey, COUNT(Id) ruleCount
        FROM Territory_Rule__c
        WHERE Assignment_Pool__c != NULL
        WITH USER_MODE
        GROUP BY Assignment_Pool__c
      ]) {
        ruleCounts.put((Id) row.get('poolKey'), (Integer) row.get('ruleCount'));
      }

      List<PoolView> views = new List<PoolView>();
      for (Assignment_Pool__c pool : pools) {
        views.add(new PoolView(pool, ruleCounts.get(pool.Id), ownedCounts));
      }
      return views;
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Simulator
  // ---------------------------------------------------------------------------------------------

  @AuraEnabled
  public static SimulationResult simulateAccount(Id accountId) {
    try {
      Account acc = [
        SELECT
          Id,
          Name,
          OwnerId,
          Owner.Name,
          Segment__c,
          Owner_Locked__c,
          Matched_Territory_Rule__c,
          BillingCountry,
          BillingState,
          BillingPostalCode,
          ShippingCountry,
          ShippingState,
          ShippingPostalCode
        FROM Account
        WHERE Id = :accountId
        WITH USER_MODE
        LIMIT 1
      ];
      return simulate(acc);
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  @AuraEnabled
  public static SimulationResult simulateAddress(SimulationInput input) {
    try {
      if (input == null || String.isBlank(input.segment)) {
        throw userError('Choose a segment to simulate.');
      }
      return simulate(
        new Account(
          Segment__c = input.segment,
          BillingCountry = input.billingCountry,
          BillingState = input.billingState,
          BillingPostalCode = input.billingPostalCode,
          ShippingCountry = input.shippingCountry,
          ShippingState = input.shippingState,
          ShippingPostalCode = input.shippingPostalCode
        )
      );
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  private static SimulationResult simulate(Account acc) {
    requireRuleAccess();
    SimulationResult result = new SimulationResult();
    result.segment = acc.Segment__c;
    result.ownerLocked = acc.Owner_Locked__c == true;
    result.currentOwnerName = acc.Owner != null ? acc.Owner.Name : null;

    TerritoryRuleMatcher.Result match = new TerritoryRuleMatcher(
        TerritorySelector.activeRules()
      )
      .match(acc, true);
    result.trace = match.trace;
    result.billing = match.billing;
    result.shipping = match.shipping;

    // Same engine the trigger uses, with a non-locking allocator that never saves its picks.
    TerritoryAssignmentService.Decision d = TerritoryAssignmentService.decide(
      new List<Account>{ acc },
      new TerritoryPoolAllocator(false)
    )[0];
    result.method = d.method;
    result.outcome = d.notes;
    result.ruleName = d.rule != null ? d.rule.Name : null;
    if (d.newOwnerId != null) {
      result.ownerId = d.newOwnerId;
      result.ownerName = [
        SELECT Name
        FROM User
        WHERE Id = :d.newOwnerId
        LIMIT 1
      ]
      .Name;
    }
    if (d.poolId != null) {
      result.poolName = [
        SELECT Name
        FROM Assignment_Pool__c
        WHERE Id = :d.poolId
        LIMIT 1
      ]
      .Name;
    }
    return result;
  }

  // ---------------------------------------------------------------------------------------------
  // Realignment
  // ---------------------------------------------------------------------------------------------

  @AuraEnabled
  public static RunHandle startPreview(String segment) {
    try {
      requireManageAccess();
      RunHandle handle = new RunHandle();
      handle.runId = UUID.randomUUID().toString();
      handle.jobId = Database.executeBatch(
        new TerritoryRealignmentPreviewBatch(segment, handle.runId),
        200
      );
      return handle;
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  @AuraEnabled
  public static Id startApply(String runId) {
    try {
      requireManageAccess();
      if (String.isBlank(runId)) {
        throw userError('Run a preview first.');
      }
      Integer applied = [
        SELECT COUNT()
        FROM Territory_Assignment_Log__c
        WHERE Run_Id__c = :runId AND Is_Preview__c = FALSE
      ];
      if (applied > 0) {
        throw userError(
          'This preview has already been applied. Run a new preview.'
        );
      }
      return Database.executeBatch(
        new TerritoryRealignmentApplyBatch(runId),
        200
      );
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  @AuraEnabled
  public static JobStatus getJobStatus(Id jobId) {
    try {
      AsyncApexJob job = [
        SELECT
          Status,
          JobItemsProcessed,
          TotalJobItems,
          NumberOfErrors,
          ExtendedStatus
        FROM AsyncApexJob
        WHERE Id = :jobId
        LIMIT 1
      ];
      JobStatus status = new JobStatus();
      status.status = job.Status;
      status.processed = job.JobItemsProcessed;
      status.total = job.TotalJobItems;
      status.errors = job.NumberOfErrors;
      status.message = job.ExtendedStatus;
      status.done =
        job.Status == 'Completed' ||
        job.Status == 'Failed' ||
        job.Status == 'Aborted';
      return status;
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  @AuraEnabled
  public static RunSummary getRunSummary(String runId) {
    try {
      RunSummary summary = new RunSummary();
      summary.rows = new List<RunRow>();
      summary.byOwner = new List<OwnerTotal>();
      for (Territory_Assignment_Log__c log : [
        SELECT
          Id,
          Account__c,
          Account__r.Name,
          Previous_Owner__r.Name,
          Assigned_To__r.Name,
          Assignment_Method__c,
          Matched_Rule__c,
          Assignment_Pool__r.Name,
          Business_Line__c,
          Notes__c,
          Is_Preview__c
        FROM Territory_Assignment_Log__c
        WHERE Run_Id__c = :runId
        WITH USER_MODE
        ORDER BY Account__r.Name ASC
        LIMIT 5000
      ]) {
        Boolean placed =
          log.Assignment_Method__c !=
          TerritoryAssignmentService.METHOD_UNASSIGNED;
        if (log.Is_Preview__c) {
          if (placed) {
            summary.moves++;
          } else {
            summary.unplaced++;
          }
          if (summary.rows.size() < 1000) {
            summary.rows.add(new RunRow(log));
          }
        } else if (placed) {
          summary.applied++;
        } else {
          summary.skipped++;
        }
      }
      summary.isApplied = summary.applied + summary.skipped > 0;

      for (AggregateResult row : [
        SELECT Assigned_To__r.Name ownerName, COUNT(Id) total
        FROM Territory_Assignment_Log__c
        WHERE
          Run_Id__c = :runId
          AND Is_Preview__c = TRUE
          AND Assigned_To__c != NULL
        WITH USER_MODE
        GROUP BY Assigned_To__r.Name
        ORDER BY COUNT(Id) DESC
        LIMIT 50
      ]) {
        OwnerTotal total = new OwnerTotal();
        total.ownerName = (String) row.get('ownerName');
        total.accounts = (Integer) row.get('total');
        summary.byOwner.add(total);
      }
      return summary;
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Account detail, manual reassignment and owner lock
  // ---------------------------------------------------------------------------------------------

  @AuraEnabled
  public static AccountDetail getAccountDetail(Id accountId) {
    try {
      AccountDetail detail = new AccountDetail();
      detail.account = [
        SELECT
          Id,
          Name,
          OwnerId,
          Owner.Name,
          Segment__c,
          Owner_Locked__c,
          Matched_Territory_Rule__c,
          Matched_Territory_Rule__r.Name,
          BillingCity,
          BillingState,
          BillingCountry,
          BillingPostalCode,
          ShippingCity,
          ShippingState,
          ShippingCountry,
          ShippingPostalCode
        FROM Account
        WHERE Id = :accountId
        WITH USER_MODE
        LIMIT 1
      ];
      detail.logs = [
        SELECT
          Id,
          CreatedDate,
          CreatedBy.Name,
          Assigned_To__r.Name,
          Previous_Owner__r.Name,
          Assignment_Method__c,
          Matched_Rule__c,
          Assignment_Pool__r.Name,
          Triggered_By__c,
          Notes__c,
          Is_Preview__c
        FROM Territory_Assignment_Log__c
        WHERE Account__c = :accountId
        WITH USER_MODE
        ORDER BY CreatedDate DESC, Name DESC
        LIMIT 25
      ];
      return detail;
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  @AuraEnabled
  public static void reassignAccount(
    Id accountId,
    Id userId,
    Boolean lockOwner
  ) {
    try {
      List<UserRecordAccess> access = [
        SELECT RecordId, HasTransferAccess
        FROM UserRecordAccess
        WHERE UserId = :UserInfo.getUserId() AND RecordId = :accountId
        LIMIT 1
      ];
      if (access.isEmpty() || !access[0].HasTransferAccess) {
        throw userError(
          'You do not have permission to change the owner of this Account.'
        );
      }
      TerritoryAssignmentService.manualAssign(
        accountId,
        userId,
        lockOwner == true
      );
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  @AuraEnabled
  public static void setOwnerLock(Id accountId, Boolean locked) {
    try {
      Account acc = [
        SELECT Id, OwnerId, Segment__c
        FROM Account
        WHERE Id = :accountId
        WITH USER_MODE
        LIMIT 1
      ];
      Database.update(
        new Account(Id = accountId, Owner_Locked__c = locked == true),
        AccessLevel.USER_MODE
      );
      insert as system new Territory_Assignment_Log__c(
        Account__c = accountId,
        Assigned_To__c = acc.OwnerId,
        Previous_Owner__c = acc.OwnerId,
        Assignment_Method__c = TerritoryAssignmentService.METHOD_MANUAL,
        Business_Line__c = acc.Segment__c,
        Triggered_By__c = TerritoryAssignmentService.SOURCE_MANUAL,
        Notes__c = locked == true
          ? 'Owner locked: territory rules and realignment will skip this Account.'
          : 'Owner unlocked: territory rules apply again on the next address or segment change.'
      );
    } catch (Exception e) {
      throw toAuraException(e);
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------------------------

  private static void requireRuleAccess() {
    if (!Schema.SObjectType.Territory_Rule__c.isAccessible()) {
      throw userError(
        'You need the Territory Manager permission set to use the simulator.'
      );
    }
  }

  private static void requireManageAccess() {
    if (!Schema.SObjectType.Territory_Rule__c.isUpdateable()) {
      throw userError(
        'You need the Territory Manager permission set to run a realignment.'
      );
    }
  }

  /**
   * AuraHandledException only exposes its text to getMessage() (and to anything that logs it)
   * when setMessage() is also called, so every user-facing error is built here.
   */
  private static AuraHandledException userError(String message) {
    AuraHandledException aura = new AuraHandledException(message);
    aura.setMessage(message);
    return aura;
  }

  @TestVisible
  private static AuraHandledException toAuraException(Exception e) {
    if (e instanceof AuraHandledException) {
      return (AuraHandledException) e;
    }
    String message = e instanceof DmlException
      ? ((DmlException) e).getDmlMessage(0)
      : e.getMessage();
    return userError(message);
  }

  // ---------------------------------------------------------------------------------------------
  // DTOs
  // ---------------------------------------------------------------------------------------------

  public class PoolView {
    @AuraEnabled
    public Id id;
    @AuraEnabled
    public String name;
    @AuraEnabled
    public String segment;
    @AuraEnabled
    public Boolean isDefault;
    @AuraEnabled
    public Boolean isActive;
    @AuraEnabled
    public String description;
    @AuraEnabled
    public Integer ruleCount;
    @AuraEnabled
    public Integer eligibleCount = 0;
    @AuraEnabled
    public List<MemberView> members = new List<MemberView>();

    public PoolView(
      Assignment_Pool__c pool,
      Integer ruleCount,
      Map<Id, Integer> ownedCounts
    ) {
      id = pool.Id;
      name = pool.Name;
      segment = pool.Segment__c;
      isDefault = pool.Is_Default__c;
      isActive = pool.Is_Active__c;
      description = pool.Description__c;
      this.ruleCount = ruleCount == null ? 0 : ruleCount;

      Decimal eligibleWeight = 0;
      for (Pool_Member__c member : pool.Pool_Members__r) {
        MemberView view = new MemberView(
          member,
          ownedCounts.get(member.User__c)
        );
        members.add(view);
        if (view.status == STATUS_RECEIVING) {
          eligibleWeight += view.weight;
          eligibleCount++;
        }
      }
      for (MemberView view : members) {
        view.sharePercent = (view.status == STATUS_RECEIVING &&
          eligibleWeight > 0)
          ? (view.weight * 100 / eligibleWeight).setScale(0)
          : 0;
      }
    }
  }

  public class MemberView {
    @AuraEnabled
    public Id id;
    @AuraEnabled
    public Id userId;
    @AuraEnabled
    public String userName;
    @AuraEnabled
    public Boolean isActive;
    @AuraEnabled
    public Decimal weight;
    @AuraEnabled
    public Decimal maxAccounts;
    @AuraEnabled
    public Integer ownedAccounts;
    @AuraEnabled
    public Decimal assignmentsReceived;
    @AuraEnabled
    public Datetime lastAssignedAt;
    @AuraEnabled
    public Decimal sharePercent;
    @AuraEnabled
    public String status;

    public MemberView(Pool_Member__c member, Integer owned) {
      id = member.Id;
      userId = member.User__c;
      userName = member.User__r != null ? member.User__r.Name : null;
      isActive = member.Is_Active__c;
      weight = member.Weight__c == null ? 1 : member.Weight__c;
      maxAccounts = member.Max_Accounts__c;
      ownedAccounts = owned == null ? 0 : owned;
      assignmentsReceived = member.Assignments_Received__c;
      lastAssignedAt = member.Last_Assigned_At__c;
      if (!member.Is_Active__c) {
        status = 'Paused';
      } else if (member.User__r == null || !member.User__r.IsActive) {
        status = 'User inactive';
      } else if (maxAccounts != null && ownedAccounts >= maxAccounts) {
        status = 'At capacity';
      } else {
        status = STATUS_RECEIVING;
      }
    }
  }

  public class SimulationInput {
    @AuraEnabled
    public String segment { get; set; }
    @AuraEnabled
    public String billingCountry { get; set; }
    @AuraEnabled
    public String billingState { get; set; }
    @AuraEnabled
    public String billingPostalCode { get; set; }
    @AuraEnabled
    public String shippingCountry { get; set; }
    @AuraEnabled
    public String shippingState { get; set; }
    @AuraEnabled
    public String shippingPostalCode { get; set; }
  }

  public class SimulationResult {
    @AuraEnabled
    public String segment;
    @AuraEnabled
    public Boolean ownerLocked;
    @AuraEnabled
    public String currentOwnerName;
    @AuraEnabled
    public String method;
    @AuraEnabled
    public String outcome;
    @AuraEnabled
    public String ruleName;
    @AuraEnabled
    public String poolName;
    @AuraEnabled
    public Id ownerId;
    @AuraEnabled
    public String ownerName;
    @AuraEnabled
    public TerritoryRuleMatcher.AddressSnapshot billing;
    @AuraEnabled
    public TerritoryRuleMatcher.AddressSnapshot shipping;
    @AuraEnabled
    public List<TerritoryRuleMatcher.RuleTrace> trace;
  }

  public class RunHandle {
    @AuraEnabled
    public String runId;
    @AuraEnabled
    public Id jobId;
  }

  public class JobStatus {
    @AuraEnabled
    public String status;
    @AuraEnabled
    public Integer processed;
    @AuraEnabled
    public Integer total;
    @AuraEnabled
    public Integer errors;
    @AuraEnabled
    public String message;
    @AuraEnabled
    public Boolean done;
  }

  public class RunSummary {
    @AuraEnabled
    public Integer moves = 0;
    @AuraEnabled
    public Integer unplaced = 0;
    @AuraEnabled
    public Integer applied = 0;
    @AuraEnabled
    public Integer skipped = 0;
    @AuraEnabled
    public Boolean isApplied = false;
    @AuraEnabled
    public List<RunRow> rows;
    @AuraEnabled
    public List<OwnerTotal> byOwner;
  }

  public class RunRow {
    @AuraEnabled
    public Id id;
    @AuraEnabled
    public Id accountId;
    @AuraEnabled
    public String accountName;
    @AuraEnabled
    public String previousOwner;
    @AuraEnabled
    public String newOwner;
    @AuraEnabled
    public String method;
    @AuraEnabled
    public String ruleName;
    @AuraEnabled
    public String poolName;
    @AuraEnabled
    public String segment;
    @AuraEnabled
    public String notes;

    public RunRow(Territory_Assignment_Log__c log) {
      id = log.Id;
      accountId = log.Account__c;
      accountName = log.Account__r != null ? log.Account__r.Name : null;
      previousOwner = log.Previous_Owner__r != null
        ? log.Previous_Owner__r.Name
        : null;
      newOwner = log.Assigned_To__r != null ? log.Assigned_To__r.Name : null;
      method = log.Assignment_Method__c;
      ruleName = log.Matched_Rule__c;
      poolName = log.Assignment_Pool__r != null
        ? log.Assignment_Pool__r.Name
        : null;
      segment = log.Business_Line__c;
      notes = log.Notes__c;
    }
  }

  public class OwnerTotal {
    @AuraEnabled
    public String ownerName;
    @AuraEnabled
    public Integer accounts;
  }

  public class AccountDetail {
    @AuraEnabled
    public Account account;
    @AuraEnabled
    public List<Territory_Assignment_Log__c> logs;
  }
}
