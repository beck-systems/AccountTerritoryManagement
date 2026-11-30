@IsTest
private class TerritoryPoolAllocatorTest {
  @IsTest
  static void weightsControlTheShareOfAccounts() {
    List<User> reps = TerritoryTestFactory.createUsers(2);
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'East',
      TerritoryTestFactory.COMMERCIAL,
      false,
      reps
    );
    Pool_Member__c heavy = [
      SELECT Id
      FROM Pool_Member__c
      WHERE User__c = :reps[0].Id
    ];
    heavy.Weight__c = 2;
    update heavy;

    TerritoryPoolAllocator allocator = new TerritoryPoolAllocator(false);
    allocator.load(new Set<Id>{ pool.Id });
    Map<Id, Integer> picks = new Map<Id, Integer>{
      reps[0].Id => 0,
      reps[1].Id => 0
    };
    for (Integer i = 0; i < 30; i++) {
      Id userId = allocator.next(pool.Id).User__c;
      picks.put(userId, picks.get(userId) + 1);
    }

    Assert.areEqual(
      20,
      picks.get(reps[0].Id),
      'Weight 2 should get two thirds'
    );
    Assert.areEqual(10, picks.get(reps[1].Id), 'Weight 1 should get one third');
  }

  @IsTest
  static void skipsInactiveUsersAndMembersAtCapacity() {
    List<User> reps = TerritoryTestFactory.createUsers(3);
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'East',
      TerritoryTestFactory.COMMERCIAL,
      false,
      reps
    );
    Pool_Member__c capped = [
      SELECT Id
      FROM Pool_Member__c
      WHERE User__c = :reps[1].Id
    ];
    capped.Max_Accounts__c = 1;
    update capped;
    insert new Account(Name = 'Already owned', OwnerId = reps[1].Id);
    System.runAs(new User(Id = UserInfo.getUserId())) {
      reps[2].IsActive = false;
      update reps[2];
    }

    TerritoryPoolAllocator allocator = new TerritoryPoolAllocator(true);
    allocator.load(new Set<Id>{ pool.Id });
    for (Integer i = 0; i < 5; i++) {
      Assert.areEqual(
        reps[0].Id,
        allocator.next(pool.Id).User__c,
        'Only rep 0 is eligible'
      );
    }
    allocator.commitChanges();

    Pool_Member__c saved = [
      SELECT Assignments_Received__c, Last_Assigned_At__c
      FROM Pool_Member__c
      WHERE User__c = :reps[0].Id
    ];
    Assert.areEqual(5, saved.Assignments_Received__c.intValue());
    Assert.isNotNull(saved.Last_Assigned_At__c);
  }

  @IsTest
  static void returnsNullWhenNobodyIsEligible() {
    TerritoryPoolAllocator allocator = new TerritoryPoolAllocator(false);
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'Empty',
      TerritoryTestFactory.COMMERCIAL,
      false,
      new List<User>()
    );
    allocator.load(new Set<Id>{ pool.Id });
    Assert.isNull(allocator.next(pool.Id));
    Assert.isNull(allocator.next(null));
  }

  @IsTest
  static void newMembersStartAtThePoolsCurrentLoad() {
    List<User> reps = TerritoryTestFactory.createUsers(2);
    Assignment_Pool__c pool = TerritoryTestFactory.createPool(
      'East',
      TerritoryTestFactory.COMMERCIAL,
      false,
      new List<User>{ reps[0] }
    );
    Pool_Member__c veteran = [
      SELECT Id
      FROM Pool_Member__c
      WHERE Assignment_Pool__c = :pool.Id
    ];
    veteran.Assignments_Received__c = 40;
    update veteran;

    Pool_Member__c newcomer = new Pool_Member__c(
      Assignment_Pool__c = pool.Id,
      User__c = reps[1].Id,
      Weight__c = 1
    );
    insert newcomer;

    Assert.areEqual(
      40,
      [
          SELECT Assignments_Received__c
          FROM Pool_Member__c
          WHERE Id = :newcomer.Id
        ]
        .Assignments_Received__c.intValue(),
      'A new rep should not receive the next 40 Accounts in a row'
    );
  }
}
