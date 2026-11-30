@IsTest
private class TerritoryAdminControllerTest {
  @TestSetup
  static void setup() {
    List<User> reps = TerritoryTestFactory.createUsers(2);
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'East',
      TerritoryTestFactory.COMMERCIAL,
      true,
      reps
    );
    insert new List<Territory_Rule__c>{
      TerritoryTestFactory.userRule(
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'NY',
        reps[0].Id,
        10
      ),
      TerritoryTestFactory.poolRule(
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'TX',
        pool.Id,
        20
      )
    };
    insert TerritoryTestFactory.account(
      'Acme',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
  }

  /** Console users get access through the Territory Manager permission set, so every test runs as one. */
  private static User manager() {
    User u = TerritoryTestFactory.createUsers(1)[0];
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert new PermissionSetAssignment(
        AssigneeId = u.Id,
        PermissionSetId = [
          SELECT Id
          FROM PermissionSet
          WHERE Name = 'Territory_Manager'
        ]
        .Id
      );
    }
    return u;
  }

  @IsTest
  static void listsRulesAndPools() {
    System.runAs(manager()) {
      Assert.areEqual(2, TerritoryAdminController.getRules().size());

      List<TerritoryAdminController.PoolView> pools = TerritoryAdminController.getPools();
      Assert.areEqual(1, pools.size());
      Assert.areEqual(1, pools[0].ruleCount);
      Assert.areEqual(2, pools[0].eligibleCount);
      Assert.areEqual(50, pools[0].members[0].sharePercent.intValue());
    }
  }

  @IsTest
  static void simulatesAnExistingAccount() {
    User mgr = manager();
    System.runAs(mgr) {
      Account acc = [SELECT Id FROM Account LIMIT 1];
      TerritoryAdminController.SimulationResult result = TerritoryAdminController.simulateAccount(
        acc.Id
      );
      Assert.areEqual(TerritoryAssignmentService.METHOD_RULE, result.method);
      Assert.isTrue(result.trace[0].matched);
      Assert.isNotNull(result.ownerName);
    }
  }

  @IsTest
  static void simulatesAHypotheticalAddressWithoutSavingPoolPicks() {
    User mgr = manager();
    System.runAs(mgr) {
      TerritoryAdminController.SimulationInput input = new TerritoryAdminController.SimulationInput();
      input.segment = TerritoryTestFactory.COMMERCIAL;
      input.billingCountry = 'USA';
      input.billingState = 'Texas';

      TerritoryAdminController.SimulationResult result = TerritoryAdminController.simulateAddress(
        input
      );

      Assert.areEqual(
        TerritoryAssignmentService.METHOD_ROUND_ROBIN,
        result.method
      );
      Assert.areEqual('East', result.poolName);
      Assert.areEqual('TX', result.billing.state);
      Assert.areEqual(2, result.trace.size());
      Assert.areEqual(
        0,
        [SELECT COUNT() FROM Pool_Member__c WHERE Assignments_Received__c > 0],
        'Simulation must not advance the rotation'
      );
    }
  }

  @IsTest
  static void simulateRequiresASegment() {
    User mgr = manager();
    System.runAs(mgr) {
      try {
        TerritoryAdminController.simulateAddress(
          new TerritoryAdminController.SimulationInput()
        );
        Assert.fail('Expected an error');
      } catch (AuraHandledException e) {
        Assert.isTrue(e.getMessage().contains('segment'));
      }
    }
  }

  @IsTest
  static void runsPreviewAndApplyAndSummarizes() {
    User mgr = manager();
    System.runAs(mgr) {
      Account acc = [SELECT Id, OwnerId FROM Account LIMIT 1];
      User newRep = TerritoryTestFactory.createUsers(1)[0];
      Territory_Rule__c nyRule = [
        SELECT Id
        FROM Territory_Rule__c
        WHERE State__c = 'NY'
      ];
      nyRule.Assigned_User__c = newRep.Id;
      update nyRule;

      Test.startTest();
      TerritoryAdminController.RunHandle handle = TerritoryAdminController.startPreview(
        TerritoryTestFactory.COMMERCIAL
      );
      Test.stopTest();

      TerritoryAdminController.RunSummary preview = TerritoryAdminController.getRunSummary(
        handle.runId
      );
      Assert.areEqual(1, preview.moves);
      Assert.isFalse(preview.isApplied);
      Assert.areEqual(
        newRep.Id,
        [
          SELECT Assigned_To__c
          FROM Territory_Assignment_Log__c
          WHERE Run_Id__c = :handle.runId
        ]
        .Assigned_To__c
      );
      Assert.areEqual(1, preview.byOwner[0].accounts);
      Assert.isTrue(TerritoryAdminController.getJobStatus(handle.jobId).done);

      Id applyJob = TerritoryAdminController.startApply(handle.runId);
      Assert.isNotNull(applyJob);
    }
  }

  @IsTest
  static void applyingTwiceIsRejected() {
    User mgr = manager();
    System.runAs(mgr) {
      insert new Territory_Assignment_Log__c(
        Account__c = [SELECT Id FROM Account LIMIT 1]
        .Id,
        Assignment_Method__c = TerritoryAssignmentService.METHOD_RULE,
        Triggered_By__c = TerritoryAssignmentService.SOURCE_REALIGNMENT,
        Run_Id__c = 'done-run'
      );
      try {
        TerritoryAdminController.startApply('done-run');
        Assert.fail('Expected an error');
      } catch (AuraHandledException e) {
        Assert.isTrue(e.getMessage().contains('already been applied'));
      }
    }
  }

  @IsTest
  static void reassignsLocksAndShowsHistory() {
    User mgr = manager();
    System.runAs(mgr) {
      Account acc = [SELECT Id FROM Account LIMIT 1];
      Id currentOwner = [SELECT OwnerId FROM Account WHERE Id = :acc.Id]
      .OwnerId;
      User target = [
        SELECT Id
        FROM User
        WHERE
          Username LIKE 'territory.rep%'
          AND IsActive = TRUE
          AND Id != :currentOwner
          AND Id != :mgr.Id
        LIMIT 1
      ];

      Test.startTest();
      TerritoryAdminController.reassignAccount(acc.Id, target.Id, true);
      TerritoryAdminController.setOwnerLock(acc.Id, false);
      Test.stopTest();

      TerritoryAdminController.AccountDetail detail = TerritoryAdminController.getAccountDetail(
        acc.Id
      );
      Assert.areEqual(target.Id, detail.account.OwnerId);
      Assert.isFalse(detail.account.Owner_Locked__c);
      Assert.areEqual(
        3,
        detail.logs.size(),
        'Insert, manual reassignment and unlock'
      );
    }
  }

  @IsTest
  static void wrapsDmlErrorsInAuraExceptions() {
    try {
      insert new Territory_Rule__c();
      Assert.fail('Expected validation errors');
    } catch (DmlException e) {
      AuraHandledException wrapped = TerritoryAdminController.toAuraException(
        e
      );
      Assert.areEqual(
        e.getDmlMessage(0),
        wrapped.getMessage(),
        'Users see the validation message, not the DML stack'
      );
    }
  }
}
