@IsTest
private class TerritoryRuleMatcherTest {
  @IsTest
  static void normalizesAliasesBeforeComparing() {
    Assert.areEqual(
      'US',
      TerritoryLocationNormalizer.country('United States of America')
    );
    Assert.areEqual('US', TerritoryLocationNormalizer.country('u.s.a.'));
    Assert.areEqual('NY', TerritoryLocationNormalizer.state(' New   York '));
    Assert.areEqual('ON', TerritoryLocationNormalizer.state('Ontario'));
    Assert.areEqual(
      'ATLANTIS',
      TerritoryLocationNormalizer.country('Atlantis'),
      'Unknown values are compared in cleaned form'
    );
    Assert.areEqual(
      'K1A0B1',
      TerritoryLocationNormalizer.postalCode('k1a 0b1')
    );
    Assert.isNull(TerritoryLocationNormalizer.country('  '));
  }

  @IsTest
  static void firstMatchingRuleByPriorityWins() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    insert new List<Territory_Rule__c>{
      TerritoryTestFactory.userRule(
        TerritoryTestFactory.COMMERCIAL,
        'US',
        null,
        rep.Id,
        50
      ),
      TerritoryTestFactory.userRule(
        TerritoryTestFactory.COMMERCIAL,
        'US',
        'NY',
        rep.Id,
        10
      )
    };
    TerritoryRuleMatcher matcher = new TerritoryRuleMatcher(
      TerritorySelector.activeRules()
    );

    TerritoryRuleMatcher.Result result = matcher.match(
      TerritoryTestFactory.account(
        'Acme',
        TerritoryTestFactory.COMMERCIAL,
        'United States',
        'New York'
      ),
      true
    );

    Assert.areEqual(
      10,
      result.rule.Priority__c.intValue(),
      'The more specific, lower-priority-number rule should win'
    );
    Assert.areEqual(
      1,
      result.trace.size(),
      'Evaluation stops at the first match'
    );
    Assert.isTrue(result.trace[0].matched);
  }

  @IsTest
  static void explainsWhyRulesDidNotMatch() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    Territory_Rule__c billingOnly = TerritoryTestFactory.userRule(
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'TX',
      rep.Id,
      10
    );
    billingOnly.Address_Type__c = 'Billing';
    insert billingOnly;

    Account acc = TerritoryTestFactory.account(
      'Acme',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    acc.ShippingCountry = 'US';
    acc.ShippingState = 'TX';
    TerritoryRuleMatcher.Result result = new TerritoryRuleMatcher(
        TerritorySelector.activeRules()
      )
      .match(acc, true);

    Assert.isNull(
      result.rule,
      'Billing-only rule must ignore the shipping address'
    );
    Assert.isTrue(
      result.trace[0].reason.contains('Billing state is NY, rule needs TX'),
      result.trace[0].reason
    );
  }

  @IsTest
  static void matchesPostalPrefixAndRange() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    Territory_Rule__c range = TerritoryTestFactory.userRule(
      TerritoryTestFactory.COMMERCIAL,
      'US',
      null,
      rep.Id,
      10
    );
    range.Postal_Code_Start__c = '10000';
    range.Postal_Code_End__c = '14999';
    Territory_Rule__c prefix = TerritoryTestFactory.userRule(
      TerritoryTestFactory.SMALL_BUSINESS,
      'CA',
      null,
      rep.Id,
      10
    );
    prefix.Postal_Code_Start__c = 'K1A';
    insert new List<Territory_Rule__c>{ range, prefix };
    TerritoryRuleMatcher matcher = new TerritoryRuleMatcher(
      TerritorySelector.activeRules()
    );

    Account inRange = TerritoryTestFactory.account(
      'A',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    inRange.BillingPostalCode = '12345-6789';
    Account outOfRange = TerritoryTestFactory.account(
      'B',
      TerritoryTestFactory.COMMERCIAL,
      'US',
      'NY'
    );
    outOfRange.BillingPostalCode = '20001';
    Account prefixMatch = TerritoryTestFactory.account(
      'C',
      TerritoryTestFactory.SMALL_BUSINESS,
      'Canada',
      'ON'
    );
    prefixMatch.BillingPostalCode = 'k1a 0b1';

    Assert.isNotNull(matcher.match(inRange, false).rule);
    Assert.isNull(matcher.match(outOfRange, false).rule);
    Assert.isNotNull(matcher.match(prefixMatch, false).rule);
  }

  @IsTest
  static void skipsRulesWithInactiveAssignee() {
    User rep = TerritoryTestFactory.createUsers(1)[0];
    insert TerritoryTestFactory.userRule(
      TerritoryTestFactory.COMMERCIAL,
      null,
      null,
      rep.Id,
      10
    );
    System.runAs(new User(Id = UserInfo.getUserId())) {
      rep.IsActive = false;
      update rep;
    }

    TerritoryRuleMatcher.Result result = new TerritoryRuleMatcher(
        TerritorySelector.activeRules()
      )
      .match(
        TerritoryTestFactory.account(
          'A',
          TerritoryTestFactory.COMMERCIAL,
          'US',
          'NY'
        ),
        true
      );

    Assert.isNull(result.rule);
    Assert.isTrue(
      result.trace[0].reason.contains('inactive'),
      result.trace[0].reason
    );
  }
}
