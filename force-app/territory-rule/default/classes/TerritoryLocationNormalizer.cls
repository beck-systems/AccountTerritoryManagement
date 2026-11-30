/**
 * Turns free-text address values into comparable codes.
 *
 * Reps type "New York", "NY" or "N.Y."; integrations send "United States" or "USA".
 * Rules should not care. Every country and state value (on rules and on Accounts) passes
 * through here: it is cleaned (periods removed, whitespace collapsed, upper-cased) and then
 * mapped through the admin-maintained Location_Alias__mdt records to one canonical code.
 * Values with no alias are compared in their cleaned form, so unmapped regions still work.
 */
public inherited sharing class TerritoryLocationNormalizer {
  public static final String TYPE_COUNTRY = 'Country';
  public static final String TYPE_STATE = 'State';

  private static Map<String, Map<String, String>> aliasesByType;

  public static String country(String value) {
    return normalize(TYPE_COUNTRY, value);
  }

  public static String state(String value) {
    return normalize(TYPE_STATE, value);
  }

  /** Postal codes: strip spaces and upper-case ("k1a 0b1" -> "K1A0B1"). Hyphens are kept. */
  public static String postalCode(String value) {
    if (String.isBlank(value)) {
      return null;
    }
    return value.deleteWhitespace().toUpperCase();
  }

  private static String normalize(String aliasType, String value) {
    if (String.isBlank(value)) {
      return null;
    }
    String key = clean(value);
    String canonical = aliases(aliasType).get(key);
    return canonical != null ? canonical : key;
  }

  @TestVisible
  private static String clean(String value) {
    return value.replace('.', '').normalizeSpace().toUpperCase();
  }

  private static Map<String, String> aliases(String aliasType) {
    if (aliasesByType == null) {
      aliasesByType = new Map<String, Map<String, String>>{
        TYPE_COUNTRY => new Map<String, String>(),
        TYPE_STATE => new Map<String, String>()
      };
      for (Location_Alias__mdt alias : Location_Alias__mdt.getAll().values()) {
        Map<String, String> target = aliasesByType.get(alias.Alias_Type__c);
        if (
          target != null &&
          String.isNotBlank(alias.Alias__c) &&
          String.isNotBlank(alias.Canonical_Value__c)
        ) {
          target.put(clean(alias.Alias__c), clean(alias.Canonical_Value__c));
        }
      }
    }
    return aliasesByType.get(aliasType);
  }
}
