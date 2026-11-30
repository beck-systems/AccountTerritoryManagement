@IsTest
private class AccountTerritoryTriggerTest {
  @IsTest
  static void insertAssignsOwnerFromMatchingRule() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    insert TerritoryTestFactory.userRule(
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY',
      rep.Id,
      10
    );

    Account acc = TerritoryTestFactory.account(
      'Acme',
      TerritoryTestFactory.COMMERCIAL,
      'United States',
      'New York'
    );
    Test.startTest();
    insert acc;
    Test.stopTest();

    Account saved = [
      SELECT OwnerId, Matched_Territory_Rule__c
      FROM Account
      WHERE Id = :acc.Id
    ];
    Assert.areEqual(
      rep.Id,
      saved.OwnerId,
      'Aliases ("New York", "United States") should match the NY/US rule'
    );
    Assert.isNotNull(saved.Matched_Territory_Rule__c);

    List<Territory_Assignment_Log__c> logs = TerritoryTestFactory.logsFor(
      acc.Id
    );
    Assert.areEqual(1, logs.size());
    Assert.areEqual(
      TerritoryAssignmentService.METHOD_RULE,
      logs[0].Assignment_Method__c
    );
    Assert.areEqual(
      TerritoryAssignmentService.SOURCE_INSERT,
      logs[0].Triggered_By__c
    );
    Assert.areEqual(UserInfo.getUserId(), logs[0].Previous_Owner__c);
  }

  @IsTest
  static void ruleCanRouteToAPool() {
    List<User> reps = TerritoryTestFactory.createUsers(2);
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'East',
      TerritoryTestFactory.COMMERCIAL,
      false,
      reps
    );
    insert TerritoryTestFactory.poolRule(
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY',
      pool.Id,
      10
    );

    List<Account> accounts = new List<Account>();
    for (Integer i = 0; i < 4; i++) {
      accounts.add(
        TerritoryTestFactory.account(
          'NY ' + i,
          TerritoryTestFactory.COMMERCIAL,
          'US',
          'NY'
        )
      );
    }
    insert accounts;

    Map<Id, Integer> perOwner = new Map<Id, Integer>();
    for (Account acc : [SELECT OwnerId FROM Account WHERE Id IN :accounts]) {
      perOwner.put(
        acc.OwnerId,
        perOwner.containsKey(acc.OwnerId) ? perOwner.get(acc.OwnerId) + 1 : 1
      );
    }
    Assert.areEqual(2, perOwner.get(reps[0].Id));
    Assert.areEqual(2, perOwner.get(reps[1].Id));
    Assert.areEqual(
      4,
      [
        SELECT COUNT()
        FROM Territory_Assignment_Log__c
        WHERE
          Assignment_Pool__c = :pool.Id
          AND Assignment_Method__c = 'Round Robin'
      ]
    );
  }

  @IsTest
  static void unmatchedAccountsFallBackToDefaultPool() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'Commercial catch-all',
      TerritoryTestFactory.COMMERCIAL,
      true,
      new List<User>{ rep }
    );

    Account acc = TerritoryTestFactory.account(
      'Nowhere Inc',
      TerritoryTestFactory.COMMERCIAL,
      'FR',
      null
    );
    insert acc;

    Assert.areEqual(
      rep.Id,
      [SELECT OwnerId FROM Account WHERE Id = :acc.Id].OwnerId
    );
    Territory_Assignment_Log__c log = TerritoryTestFactory.logsFor(acc.Id)[0];
    Assert.areEqual(pool.Id, log.Assignment_Pool__c);
    Assert.isTrue(
      log.Notes__c.contains('No territory rule matched'),
      log.Notes__c
    );
  }

  @IsTest
  static void noConfigurationLeavesOwnerAndLogsWhy() {
    Account acc = TerritoryTestFactory.account(
      'Orphan',
      TerritoryTestFactory.SMALL_BUSINESS,
      'US',
      'NY'
    );
    insert acc;

    Assert.areEqual(
      UserInfo.getUserId(),
      [SELECT OwnerId FROM Account WHERE Id = :acc.Id].OwnerId,
      'Save must succeed with no rules configured'
    );
    Territory_Assignment_Log__c log = TerritoryTestFactory.logsFor(acc.Id)[0];
    Assert.areEqual(
      TerritoryAssignmentService.METHOD_UNASSIGNED,
      log.Assignment_Method__c
    );
    Assert.isNull(log.Assigned_To__c);
  }

  @IsTest
  static void addressChangeReassignsButUnrelatedEditsDoNot() {
    List<User> reps = TerritoryTestFactory.createUsers(2);
    insert new List<Territory_Rule__c>{
      TerritoryTestFactory.userRule(
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'NY',
        reps[0].Id,
        10
      ),
      TerritoryTestFactory.userRule(
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'TX',
        reps[1].Id,
        20
      )
    };
    Account acc = TerritoryTestFactory.account(
      'Mover',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    insert acc;

    Test.startTest();
    update new Account(Id = acc.Id, Phone = '555-0100');
    update new Account(Id = acc.Id, BillingState = 'TX');
    Test.stopTest();

    Assert.areEqual(
      reps[1].Id,
      [SELECT OwnerId FROM Account WHERE Id = :acc.Id].OwnerId
    );
    List<Territory_Assignment_Log__c> logs = TerritoryTestFactory.logsFor(
      acc.Id
    );
    Assert.areEqual(
      2,
      logs.size(),
      'One log for the insert, one for the move; none for the phone edit'
    );
    Assert.areEqual(reps[0].Id, logs[1].Previous_Owner__c);
  }

  @IsTest
  static void lockedAccountsAreNeverRouted() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    insert TerritoryTestFactory.userRule(
      TerritoryTestFactory.COMMERCIAL,
      null,
      null,
      rep.Id,
      10
    );

    Account acc = TerritoryTestFactory.account(
      'Strategic',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    acc.Owner_Locked__c = true;
    insert acc;
    update new Account(Id = acc.Id, BillingState = 'CA');

    Assert.areEqual(
      UserInfo.getUserId(),
      [SELECT OwnerId FROM Account WHERE Id = :acc.Id].OwnerId
    );
    Assert.areEqual(0, TerritoryTestFactory.logsFor(acc.Id).size());
  }

  @IsTest
  static void bypassFlagSkipsRouting() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    insert TerritoryTestFactory.userRule(
      TerritoryTestFactory.COMMERCIAL,
      null,
      null,
      rep.Id,
      10
    );

    TerritoryTriggerHandler.bypassed = true;
    Account acc = TerritoryTestFactory.account(
      'Loaded',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    insert acc;
    TerritoryTriggerHandler.bypassed = false;

    Assert.areEqual(
      UserInfo.getUserId(),
      [SELECT OwnerId FROM Account WHERE Id = :acc.Id].OwnerId
    );
  }

  @IsTest
  static void bypassPermissionSkipsRouting() {
    User integrationUser = TerritoryTestFactory.createUsers(1)[0];
    System.runAs(new User(Id = UserInfo.getUserId())) {
      PermissionSet bypass = [
        SELECT Id
        FROM PermissionSet
        WHERE Name = 'Territory_Assignment_Bypass'
      ];
      insert new PermissionSetAssignment(
        AssigneeId = integrationUser.Id,
        PermissionSetId = bypass.Id
      );
    }
    System.runAs(integrationUser) {
      Assert.isTrue(TerritoryTriggerHandler.isBypassed());
    }
    Assert.isFalse(TerritoryTriggerHandler.isBypassed());
  }

  @IsTest
  static void bulkInsertSpreadsEvenlyAndStaysWithinLimits() {
    List<User> reps = TerritoryTestFactory.createUsers(4);
    TerritoryTestFactory.createPool(
      'Commercial default',
      TerritoryTestFactory.COMMERCIAL,
      true,
      reps
    );

    List<Account> accounts = new List<Account>();
    for (Integer i = 0; i < 200; i++) {
      accounts.add(
        TerritoryTestFactory.account(
          'Bulk ' + i,
          TerritoryTestFactory.COMMERCIAL,
          'DE',
          null
        )
      );
    }
    Test.startTest();
    insert accounts;
    Integer queriesUsed = Limits.getQueries();
    Test.stopTest();

    for (AggregateResult row : [
      SELECT OwnerId, COUNT(Id) total
      FROM Account
      WHERE Id IN :accounts
      GROUP BY OwnerId
    ]) {
      Assert.areEqual(
        50,
        (Integer) row.get('total'),
        'Each of 4 equal-weight reps should get 50'
      );
    }
    Assert.isTrue(
      queriesUsed < 10,
      'Routing 200 Accounts should use a handful of queries, used ' +
      queriesUsed
    );
  }
}
