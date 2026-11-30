/**
 * Test data builders shared by every territory test class.
 */
@IsTest
public class TerritoryTestFactory {
  public static final String COMMERCIAL = 'Commercial';
  public static final String SMALL_BUSINESS = 'Small Business';

  private static Integer userSequence = 0;

  /** Creates active users on the running user's profile (avoids locale-dependent profile names). */
  public static List<User> createUsers(Integer count) {
    List<User> users = new List<User>();
    String stamp =
      String.valueOf(Datetime.now().getTime()) +
      String.valueOf(Crypto.getRandomInteger()).replace('-', '');
    for (Integer i = 0; i < count; i++) {
      userSequence++;
      users.add(
        new User(
          Alias = 'terr' + userSequence,
          Email = 'territory.rep' + userSequence + '@example.com',
          EmailEncodingKey = 'UTF-8',
          FirstName = 'Rep',
          LastName = 'Number' + userSequence,
          LanguageLocaleKey = 'en_US',
          LocaleSidKey = 'en_US',
          ProfileId = UserInfo.getProfileId(),
          TimeZoneSidKey = 'America/New_York',
          Username = 'territory.rep' +
            userSequence +
            '.' +
            stamp +
            '@example.com.test'
        )
      );
    }
    // Run as the current user so the setup-object insert does not collide with later non-setup DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert users;
    }
    return users;
  }

  public static Territory_Rule__c userRule(
    String segment,
    String country,
    String state,
    Id userId,
    Integer priority
  ) {
    return new Territory_Rule__c(
      Segment__c = segment,
      Country__c = country,
      State__c = state,
      Address_Type__c = 'Either',
      Assigned_User__c = userId,
      Priority__c = priority,
      Is_Active__c = true
    );
  }

  public static Territory_Rule__c poolRule(
    String segment,
    String country,
    String state,
    Id poolId,
    Integer priority
  ) {
    return new Territory_Rule__c(
      Segment__c = segment,
      Country__c = country,
      State__c = state,
      Address_Type__c = 'Either',
      Assignment_Pool__c = poolId,
      Priority__c = priority,
      Is_Active__c = true
    );
  }

  public static Assignment_Pool__c createPool(
    String name,
    String segment,
    Boolean isDefault,
    List<User> members
  ) {
    Assignment_Pool__c pool = new Assignment_Pool__c(
      Name = name,
      Segment__c = segment,
      Is_Default__c = isDefault,
      Is_Active__c = true
    );
    insert pool;
    List<Pool_Member__c> rows = new List<Pool_Member__c>();
    for (User u : members) {
      rows.add(
        new Pool_Member__c(
          Assignment_Pool__c = pool.Id,
          User__c = u.Id,
          Weight__c = 1,
          Is_Active__c = true
        )
      );
    }
    insert rows;
    return pool;
  }

  public static Account account(
    String name,
    String segment,
    String country,
    String state
  ) {
    return new Account(
      Name = name,
      Segment__c = segment,
      BillingCountry = country,
      BillingState = state
    );
  }

  public static List<Territory_Assignment_Log__c> logsFor(Id accountId) {
    return [
      SELECT
        Id,
        Assigned_To__c,
        Previous_Owner__c,
        Assignment_Method__c,
        Matched_Rule__c,
        Assignment_Pool__c,
        Triggered_By__c,
        Notes__c
      FROM Territory_Assignment_Log__c
      WHERE Account__c = :accountId
      ORDER BY CreatedDate ASC, Name ASC
    ];
  }
}
