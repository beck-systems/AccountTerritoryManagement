/**
 * Pure rule evaluation: no SOQL, no DML.
 *
 * Given the active rules (already ordered by Priority__c, then Name) it returns the first rule
 * whose segment, country, state and postal code match the Account. When asked to explain, it
 * also returns a trace saying why each rule in the Account's segment did or did not match.
 *
 * The trigger, the realignment batch and the simulator all use this one class, so the
 * simulator can never disagree with what the trigger will actually do.
 */
public inherited sharing class TerritoryRuleMatcher {
  private final Map<String, List<CompiledRule>> rulesBySegment = new Map<String, List<CompiledRule>>();

  public TerritoryRuleMatcher(List<Territory_Rule__c> orderedRules) {
    for (Territory_Rule__c rule : orderedRules) {
      if (String.isBlank(rule.Segment__c)) {
        continue;
      }
      if (!rulesBySegment.containsKey(rule.Segment__c)) {
        rulesBySegment.put(rule.Segment__c, new List<CompiledRule>());
      }
      rulesBySegment.get(rule.Segment__c).add(new CompiledRule(rule));
    }
  }

  public Result match(Account acc, Boolean explain) {
    Result res = new Result();
    res.billing = new AddressSnapshot(
      'Billing',
      acc.BillingCountry,
      acc.BillingState,
      acc.BillingPostalCode
    );
    res.shipping = new AddressSnapshot(
      'Shipping',
      acc.ShippingCountry,
      acc.ShippingState,
      acc.ShippingPostalCode
    );

    List<CompiledRule> candidates = String.isBlank(acc.Segment__c)
      ? null
      : rulesBySegment.get(acc.Segment__c);
    if (candidates == null) {
      return res;
    }
    for (CompiledRule candidate : candidates) {
      String whyNot = candidate.whyNot(res.billing, res.shipping);
      if (explain == true) {
        res.trace.add(new RuleTrace(candidate.record, whyNot));
      }
      if (whyNot == null) {
        res.rule = candidate.record;
        break;
      }
    }
    return res;
  }

  public class Result {
    /** First matching rule, or null. */
    public Territory_Rule__c rule;
    public AddressSnapshot billing;
    public AddressSnapshot shipping;
    public List<RuleTrace> trace = new List<RuleTrace>();
  }

  /** Normalized view of one address, exposed to the simulator UI. */
  public class AddressSnapshot {
    @AuraEnabled
    public String label;
    @AuraEnabled
    public String country;
    @AuraEnabled
    public String state;
    @AuraEnabled
    public String postalCode;

    public AddressSnapshot(
      String label,
      String country,
      String state,
      String postalCode
    ) {
      this.label = label;
      this.country = TerritoryLocationNormalizer.country(country);
      this.state = TerritoryLocationNormalizer.state(state);
      this.postalCode = TerritoryLocationNormalizer.postalCode(postalCode);
    }
  }

  /** One line of the simulator's explanation. */
  public class RuleTrace {
    @AuraEnabled
    public Id ruleId;
    @AuraEnabled
    public String ruleName;
    @AuraEnabled
    public Decimal priority;
    @AuraEnabled
    public Boolean matched;
    @AuraEnabled
    public String reason;
    @AuraEnabled
    public String assignee;

    public RuleTrace(Territory_Rule__c rule, String whyNot) {
      this.ruleId = rule.Id;
      this.ruleName = rule.Name;
      this.priority = rule.Priority__c;
      this.matched = whyNot == null;
      this.reason = whyNot == null ? 'Matched' : whyNot;
      if (rule.Assigned_User__r != null) {
        this.assignee = rule.Assigned_User__r.Name;
      } else if (rule.Assignment_Pool__r != null) {
        this.assignee = 'Pool: ' + rule.Assignment_Pool__r.Name;
      }
    }
  }

  /** A rule with its values normalized once, instead of once per Account. */
  private class CompiledRule {
    public final Territory_Rule__c record;
    final String country;
    final String state;
    final String postalStart;
    final String postalEnd;
    final Boolean checkBilling;
    final Boolean checkShipping;

    CompiledRule(Territory_Rule__c rule) {
      record = rule;
      country = TerritoryLocationNormalizer.country(rule.Country__c);
      state = TerritoryLocationNormalizer.state(rule.State__c);
      postalStart = TerritoryLocationNormalizer.postalCode(
        rule.Postal_Code_Start__c
      );
      postalEnd = TerritoryLocationNormalizer.postalCode(
        rule.Postal_Code_End__c
      );
      checkBilling = rule.Address_Type__c != 'Shipping';
      checkShipping = rule.Address_Type__c != 'Billing';
    }

    /** Returns null when the rule matches, otherwise a plain-English reason. */
    public String whyNot(AddressSnapshot billing, AddressSnapshot shipping) {
      String assigneeProblem = assigneeProblem();
      if (assigneeProblem != null) {
        return assigneeProblem;
      }
      List<String> issues = new List<String>();
      if (checkBilling) {
        String issue = addressIssue(billing);
        if (issue == null) {
          return null;
        }
        issues.add(issue);
      }
      if (checkShipping) {
        String issue = addressIssue(shipping);
        if (issue == null) {
          return null;
        }
        issues.add(issue);
      }
      return String.join(issues, '; ');
    }

    String assigneeProblem() {
      if (
        record.Assigned_User__c == null &&
        record.Assignment_Pool__c == null
      ) {
        return 'Rule has no assigned user or pool';
      }
      if (
        record.Assigned_User__c != null &&
        record.Assigned_User__r != null &&
        record.Assigned_User__r.IsActive != true
      ) {
        return 'Skipped: assigned user ' +
          record.Assigned_User__r.Name +
          ' is inactive';
      }
      if (
        record.Assigned_User__c == null &&
        record.Assignment_Pool__r != null &&
        record.Assignment_Pool__r.Is_Active__c != true
      ) {
        return 'Skipped: pool ' +
          record.Assignment_Pool__r.Name +
          ' is inactive';
      }
      return null;
    }

    String addressIssue(AddressSnapshot address) {
      if (country != null && country != address.country) {
        return address.label +
          ' country is ' +
          show(address.country) +
          ', rule needs ' +
          country;
      }
      if (state != null && state != address.state) {
        return address.label +
          ' state is ' +
          show(address.state) +
          ', rule needs ' +
          state;
      }
      if (postalStart != null && !postalMatches(address.postalCode)) {
        return address.label +
          ' postal code ' +
          show(address.postalCode) +
          ' is outside ' +
          postalLabel();
      }
      return null;
    }

    Boolean postalMatches(String postal) {
      if (postal == null) {
        return false;
      }
      if (postalEnd == null) {
        return postal.startsWith(postalStart);
      }
      if (postal.length() < postalStart.length()) {
        return false;
      }
      String head = postal.left(postalStart.length());
      return head.compareTo(postalStart) >= 0 && head.compareTo(postalEnd) <= 0;
    }

    String postalLabel() {
      return postalEnd == null
        ? 'prefix ' + postalStart
        : 'range ' + postalStart + '-' + postalEnd;
    }

    String show(String value) {
      return value == null ? '(blank)' : value;
    }
  }
}
