@IsTest
private class TerritoryAssignmentServiceTest {
  @IsTest
  static void manualAssignLocksOwnerAndCascadesChildren() {
    List<User> reps = TerritoryTestFactory.createUsers(2);
    Account acc = TerritoryTestFactory.account(
      'Acme',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    insert acc;
    Contact ownedByPrevious = new Contact(
      LastName = 'Moves',
      AccountId = acc.Id
    );
    Contact ownedBySpecialist = new Contact(
      LastName = 'Stays',
      AccountId = acc.Id,
      OwnerId = reps[1].Id
    );
    insert new List<Contact>{ ownedByPrevious, ownedBySpecialist };
    Opportunity openOpp = new Opportunity(
      Name = 'Open',
      AccountId = acc.Id,
      StageName = 'Prospecting',
      CloseDate = Date.today().addDays(30)
    );
    insert openOpp;

    Test.startTest();
    TerritoryAssignmentService.manualAssign(acc.Id, reps[0].Id, true);
    Test.stopTest();

    Account saved = [
      SELECT OwnerId, Owner_Locked__c
      FROM Account
      WHERE Id = :acc.Id
    ];
    Assert.areEqual(reps[0].Id, saved.OwnerId);
    Assert.isTrue(saved.Owner_Locked__c);
    Assert.areEqual(
      reps[0].Id,
      [SELECT OwnerId FROM Contact WHERE Id = :ownedByPrevious.Id].OwnerId
    );
    Assert.areEqual(
      reps[1].Id,
      [SELECT OwnerId FROM Contact WHERE Id = :ownedBySpecialist.Id].OwnerId,
      'Contacts owned by someone else stay put'
    );
    Assert.areEqual(
      reps[0].Id,
      [SELECT OwnerId FROM Opportunity WHERE Id = :openOpp.Id].OwnerId
    );

    List<Territory_Assignment_Log__c> logs = TerritoryTestFactory.logsFor(
      acc.Id
    );
    Territory_Assignment_Log__c manual = logs[logs.size() - 1];
    Assert.areEqual(
      TerritoryAssignmentService.METHOD_MANUAL,
      manual.Assignment_Method__c
    );
    Assert.isTrue(manual.Notes__c.contains('locked'));
  }

  @IsTest
  static void cascadeRespectsSettings() {
    List<User> reps = TerritoryTestFactory.createUsers(1);
    Account acc = new Account(Name = 'No cascade');
    insert acc;
    Contact c = new Contact(LastName = 'Stays', AccountId = acc.Id);
    insert c;

    TerritoryOwnershipCascade.settingOverride = new Territory_Setting__mdt(
      Cascade_Contacts__c = false,
      Cascade_Open_Opportunities__c = false
    );
    Test.startTest();
    TerritoryAssignmentService.manualAssign(acc.Id, reps[0].Id);
    Test.stopTest();

    Assert.areEqual(
      UserInfo.getUserId(),
      [SELECT OwnerId FROM Contact WHERE Id = :c.Id].OwnerId
    );
  }

  @IsTest
  static void manualAssignRejectsInactiveUsers() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    System.runAs(new User(Id = UserInfo.getUserId())) {
      rep.IsActive = false;
      update rep;
    }
    Account acc = new Account(Name = 'Acme');
    insert acc;
    try {
      TerritoryAssignmentService.manualAssign(acc.Id, rep.Id);
      Assert.fail('Expected an exception');
    } catch (TerritoryAssignmentService.TerritoryException e) {
      Assert.isTrue(e.getMessage().contains('active user'));
    }
  }

  @IsTest
  static void realignmentPreviewsThenAppliesExactlyWhatWasPreviewed() {
    List<User> reps = TerritoryTestFactory.createUsers(3);
    TerritoryTriggerHandler.bypassed = true;
    List<Account> accounts = new List<Account>{
      TerritoryTestFactory.account(
        'Moves',
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'NY'
      ),
      TerritoryTestFactory.account(
        'Locked',
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'NY'
      ),
      TerritoryTestFactory.account(
        'Changes owner later',
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'NY'
      )
    };
    accounts[1].Owner_Locked__c = true;
    insert accounts;
    TerritoryTriggerHandler.bypassed = false;
    insert TerritoryTestFactory.userRule(
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY',
      reps[0].Id,
      10
    );

    String runId = 'test-run-1';
    Test.startTest();
    Database.executeBatch(
      new TerritoryRealignmentPreviewBatch(
        TerritoryTestFactory.COMMERCIAL,
        runId
      ),
      200
    );
    Test.stopTest();

    Assert.areEqual(
      2,
      [
        SELECT COUNT()
        FROM Territory_Assignment_Log__c
        WHERE Run_Id__c = :runId AND Is_Preview__c = TRUE
      ],
      'Locked Account is excluded'
    );
    Assert.areEqual(
      UserInfo.getUserId(),
      [SELECT OwnerId FROM Account WHERE Id = :accounts[0].Id].OwnerId,
      'Preview changes nothing'
    );

    // Someone moves one Account by hand between preview and apply.
    TerritoryTriggerHandler.bypassed = true;
    update new Account(Id = accounts[2].Id, OwnerId = reps[2].Id);
    TerritoryTriggerHandler.bypassed = false;

    TerritoryAssignmentService.applyPreview(
      [
        SELECT
          Id,
          Account__c,
          Assigned_To__c,
          Previous_Owner__c,
          Assignment_Method__c,
          Assignment_Pool__c,
          Matched_Rule__c,
          Business_Line__c,
          Notes__c
        FROM Territory_Assignment_Log__c
        WHERE Run_Id__c = :runId AND Is_Preview__c = TRUE
      ],
      runId
    );

    Assert.areEqual(
      reps[0].Id,
      [SELECT OwnerId FROM Account WHERE Id = :accounts[0].Id].OwnerId
    );
    Assert.areEqual(
      reps[2].Id,
      [SELECT OwnerId FROM Account WHERE Id = :accounts[2].Id].OwnerId,
      'Stale preview row must be skipped'
    );
    Territory_Assignment_Log__c skipped = [
      SELECT Notes__c
      FROM Territory_Assignment_Log__c
      WHERE
        Run_Id__c = :runId
        AND Is_Preview__c = FALSE
        AND Account__c = :accounts[2].Id
    ];
    Assert.isTrue(
      skipped.Notes__c.contains('owner changed after the preview'),
      skipped.Notes__c
    );
  }

  @IsTest
  static void realignmentKeepsAccountsWithEligiblePoolOwners() {
    List<User> reps = TerritoryTestFactory.createUsers(2);
    TerritoryTestFactory.createPool(
      'Default',
      TerritoryTestFactory.COMMERCIAL,
      true,
      reps
    );
    TerritoryTriggerHandler.bypassed = true;
    Account inPool = TerritoryTestFactory.account(
      'Owner is in the pool',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'OH'
    );
    inPool.OwnerId = reps[1].Id;
    Account outsidePool = TerritoryTestFactory.account(
      'Owner is not in the pool',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'OH'
    );
    insert new List<Account>{ inPool, outsidePool };
    TerritoryTriggerHandler.bypassed = false;

    String runId = 'test-run-keep';
    Test.startTest();
    Database.executeBatch(
      new TerritoryRealignmentPreviewBatch(
        TerritoryTestFactory.COMMERCIAL,
        runId
      ),
      200
    );
    Test.stopTest();

    List<Territory_Assignment_Log__c> previews = [
      SELECT Account__c, Assigned_To__c
      FROM Territory_Assignment_Log__c
      WHERE Run_Id__c = :runId AND Is_Preview__c = TRUE
    ];
    Assert.areEqual(
      1,
      previews.size(),
      'Only the Account owned outside the pool should move'
    );
    Assert.areEqual(outsidePool.Id, previews[0].Account__c);
    Assert.isTrue(
      new Set<Id>{ reps[0].Id, reps[1].Id }
        .contains(previews[0].Assigned_To__c),
      'The moved Account goes to a pool member'
    );
  }

  @IsTest
  static void applyBatchCreditsPoolMembers() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    TerritoryTriggerHandler.bypassed = true;
    Account acc = TerritoryTestFactory.account(
      'Pool target',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    insert acc;
    TerritoryTriggerHandler.bypassed = false;
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'Default',
      TerritoryTestFactory.COMMERCIAL,
      true,
      new List<User>{ rep }
    );
    insert new Territory_Assignment_Log__c(
      Account__c = acc.Id,
      Assigned_To__c = rep.Id,
      Previous_Owner__c = UserInfo.getUserId(),
      Assignment_Method__c = TerritoryAssignmentService.METHOD_ROUND_ROBIN,
      Assignment_Pool__c = pool.Id,
      Business_Line__c = TerritoryTestFactory.COMMERCIAL,
      Triggered_By__c = TerritoryAssignmentService.SOURCE_PREVIEW,
      Is_Preview__c = true,
      Run_Id__c = 'run-2'
    );

    Test.startTest();
    Database.executeBatch(new TerritoryRealignmentApplyBatch('run-2'), 200);
    Test.stopTest();

    Assert.areEqual(
      rep.Id,
      [SELECT OwnerId FROM Account WHERE Id = :acc.Id].OwnerId
    );
    Assert.areEqual(
      1,
      [
          SELECT Assignments_Received__c
          FROM Pool_Member__c
          WHERE Assignment_Pool__c = :pool.Id
        ]
        .Assignments_Received__c.intValue()
    );
  }

  @IsTest
  static void logsAreAppendOnly() {
    Account acc = TerritoryTestFactory.account(
      'Audit',
      TerritoryTestFactory.SMALL_BUSINESS,
      'US',
      'NY'
    );
    insert acc;
    Territory_Assignment_Log__c log = TerritoryTestFactory.logsFor(acc.Id)[0];

    log.Notes__c = 'tampered';
    Assert.isFalse(
      Database.update(log, false).isSuccess(),
      'Edits are blocked by validation rule'
    );
    Assert.isFalse(
      Database.delete(log, false).isSuccess(),
      'Deletes are blocked without Territory Log Purge'
    );
  }
}
