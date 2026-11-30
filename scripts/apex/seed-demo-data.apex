// Seeds a realistic demo: a default pool per segment, a named team pool, five territory rules, and
// 50 Accounts that are routed by the real trigger as they are inserted.
//   sf apex run --file scripts/apex/seed-demo-users.apex --target-org territory-dev   (first, once)
//   sf apex run --file scripts/apex/seed-demo-data.apex  --target-org territory-dev
//
// Safe to re-run: pools, members and rules are matched by name/description and reused, and the
// Accounts are only inserted if none of the demo Account names exist yet. Every seeded record is
// tagged with DEMO_TAG in its Description so it is easy to recognise later.
//
// What it builds (segments come from the Territory_Segment global value set):
//
//   Pools                          Members (weight, cap)
//   Commercial - Default           Dana Reyes (2), Brandon (1)
//   Partners - Default             Dana Reyes (1), Brandon (1)
//   Small Business - Default       Marcus Chen (2), Priya Natarajan (1), Sam Okafor (1, cap 8)
//   Small Business - Central Team  Marcus Chen (1), Sam Okafor (1)
//
//   Rules (priority order within each segment)
//   Commercial      10  US / NY                         -> Dana Reyes
//   Commercial      20  US / postal 900-935 (SoCal)     -> Brandon
//   Small Business  10  US / TX                         -> Small Business - Central Team pool
//   Small Business  20  US / postal prefix 021 (Boston) -> Priya Natarajan
//   Partners        10  Canada                          -> Dana Reyes
//
// Commercial and Partners only route to users with a full Salesforce license, because those
// Accounts may carry open Opportunities that the ownership cascade moves with them.

final String DEMO_TAG = 'Territory demo data (scripts/apex/seed-demo-data.apex)';
String domain = 'td-' + UserInfo.getOrganizationId().left(15).toLowerCase() + '.example.com';

// ---- Users ---------------------------------------------------------------------------------
Map<String, Id> userIds = new Map<String, Id>{ 'Brandon' => UserInfo.getUserId() };
for (User u : [SELECT Id, FirstName FROM User WHERE Username LIKE :('%@' + domain) AND IsActive = true]) {
  userIds.put(u.FirstName, u.Id);
}
for (String needed : new List<String>{ 'Dana', 'Marcus', 'Priya', 'Sam' }) {
  if (!userIds.containsKey(needed)) {
    throw new IllegalArgumentException('Demo user ' + needed + ' not found. Run scripts/apex/seed-demo-users.apex first.');
  }
}

// ---- Pools ---------------------------------------------------------------------------------
// name, segment, is default
List<List<Object>> poolSpecs = new List<List<Object>>{
  new List<Object>{ 'Commercial - Default', 'Commercial', true },
  new List<Object>{ 'Partners - Default', 'Partners', true },
  new List<Object>{ 'Small Business - Default', 'Small Business', true },
  new List<Object>{ 'Small Business - Central Team', 'Small Business', false }
};
Map<String, Assignment_Pool__c> pools = new Map<String, Assignment_Pool__c>();
Set<String> poolNames = new Set<String>();
for (List<Object> s : poolSpecs) {
  poolNames.add((String) s[0]);
}
for (Assignment_Pool__c p : [SELECT Id, Name FROM Assignment_Pool__c WHERE Name IN :poolNames]) {
  pools.put(p.Name, p);
}
List<Assignment_Pool__c> newPools = new List<Assignment_Pool__c>();
for (List<Object> s : poolSpecs) {
  if (!pools.containsKey((String) s[0])) {
    Assignment_Pool__c p = new Assignment_Pool__c(
      Name = (String) s[0],
      Segment__c = (String) s[1],
      Is_Default__c = (Boolean) s[2],
      Is_Active__c = true,
      Description__c = DEMO_TAG
    );
    newPools.add(p);
    pools.put(p.Name, p);
  }
}
insert newPools;

// ---- Pool members --------------------------------------------------------------------------
// pool, user, weight, max accounts (null = no cap)
List<List<Object>> memberSpecs = new List<List<Object>>{
  new List<Object>{ 'Commercial - Default', 'Dana', 2, null },
  new List<Object>{ 'Commercial - Default', 'Brandon', 1, null },
  new List<Object>{ 'Partners - Default', 'Dana', 1, null },
  new List<Object>{ 'Partners - Default', 'Brandon', 1, null },
  new List<Object>{ 'Small Business - Default', 'Marcus', 2, null },
  new List<Object>{ 'Small Business - Default', 'Priya', 1, null },
  new List<Object>{ 'Small Business - Default', 'Sam', 1, 8 },
  new List<Object>{ 'Small Business - Central Team', 'Marcus', 1, null },
  new List<Object>{ 'Small Business - Central Team', 'Sam', 1, null }
};
Set<String> existingMembers = new Set<String>();
for (Pool_Member__c m : [SELECT Assignment_Pool__r.Name, User__c FROM Pool_Member__c WHERE Assignment_Pool__r.Name IN :poolNames]) {
  existingMembers.add(m.Assignment_Pool__r.Name + '|' + m.User__c);
}
List<Pool_Member__c> newMembers = new List<Pool_Member__c>();
for (List<Object> s : memberSpecs) {
  Id userId = userIds.get((String) s[1]);
  if (existingMembers.contains((String) s[0] + '|' + userId)) {
    continue;
  }
  newMembers.add(new Pool_Member__c(
    Assignment_Pool__c = pools.get((String) s[0]).Id,
    User__c = userId,
    Weight__c = (Integer) s[2],
    Max_Accounts__c = (Integer) s[3],
    Is_Active__c = true
  ));
}
insert newMembers;

// ---- Rules ---------------------------------------------------------------------------------
// segment, priority, country, state, postal start, postal end, user (or null), pool (or null), description
List<List<Object>> ruleSpecs = new List<List<Object>>{
  new List<Object>{ 'Commercial', 10, 'US', 'NY', null, null, 'Dana', null, 'Commercial New York -> Dana Reyes' },
  new List<Object>{ 'Commercial', 20, 'US', null, '900', '935', 'Brandon', null, 'Commercial Southern California (900-935) -> Brandon' },
  new List<Object>{ 'Small Business', 10, 'US', 'TX', null, null, null, 'Small Business - Central Team', 'Small Business Texas -> Central Team pool' },
  new List<Object>{ 'Small Business', 20, 'US', null, '021', null, 'Priya', null, 'Small Business Boston (021xx) -> Priya Natarajan' },
  new List<Object>{ 'Partners', 10, 'CA', null, null, null, 'Dana', null, 'Partners Canada -> Dana Reyes' }
};
Set<String> existingRules = new Set<String>();
for (Territory_Rule__c r : [SELECT Description__c FROM Territory_Rule__c WHERE Description__c != null]) {
  existingRules.add(r.Description__c);
}
List<Territory_Rule__c> newRules = new List<Territory_Rule__c>();
for (List<Object> s : ruleSpecs) {
  if (existingRules.contains((String) s[8])) {
    continue;
  }
  newRules.add(new Territory_Rule__c(
    Segment__c = (String) s[0],
    Priority__c = (Integer) s[1],
    Country__c = (String) s[2],
    State__c = (String) s[3],
    Postal_Code_Start__c = (String) s[4],
    Postal_Code_End__c = (String) s[5],
    Assigned_User__c = s[6] == null ? null : userIds.get((String) s[6]),
    Assignment_Pool__c = s[7] == null ? null : pools.get((String) s[7]).Id,
    Address_Type__c = 'Either',
    Is_Active__c = true,
    Description__c = (String) s[8]
  ));
}
insert newRules;

// ---- Accounts ------------------------------------------------------------------------------
// name | segment | city | state | postal | country. Country and state spellings vary on purpose
// ("USA", "United States", "New York", "Texas", "Ontario") to show Location Alias normalization.
List<String> accountSpecs = new List<String>{
  // Commercial: New York -> Dana (rule)
  'Hudson Ridge Capital|Commercial|New York|NY|10016|USA',
  'Empire Freight Systems|Commercial|Buffalo|New York|14203|United States',
  'Lakeshore Medical Group|Commercial|Rochester|NY|14604|US',
  'Brightline Media Partners|Commercial|Brooklyn|NY|11201|United States of America',
  // Commercial: Southern California -> Brandon (rule)
  'Pacific Crest Aerospace|Commercial|Los Angeles|CA|90012|USA',
  'Harborview Logistics|Commercial|Long Beach|CA|90802|USA',
  'Sunset Bay Biotech|Commercial|San Diego|CA|92101|United States',
  'Mesa Verde Energy|Commercial|Riverside|CA|92501|US',
  // Commercial: no rule -> Commercial - Default pool (Dana 2 : Brandon 1)
  'Northwind Industrial|Commercial|Chicago|IL|60601|USA',
  'Cascade Timberworks|Commercial|Seattle|WA|98101|USA',
  'Silicon Prairie Software|Commercial|Omaha|NE|68102|USA',
  'Bluegrass Health Systems|Commercial|Louisville|KY|40202|USA',
  'Golden Gate Analytics|Commercial|San Francisco|CA|94105|USA',
  'Peachtree Financial|Commercial|Atlanta|GA|30303|USA',
  'Twin Cities Manufacturing|Commercial|Minneapolis|MN|55401|USA',
  'Front Range Outfitters|Commercial|Denver|CO|80202|USA',
  // Small Business: Texas -> Central Team pool (Marcus 1 : Sam 1)
  'Lone Star Plumbing|Small Business|Austin|TX|78701|USA',
  'Alamo City Bakery|Small Business|San Antonio|Texas|78205|USA',
  'Gulf Coast Marine Supply|Small Business|Houston|TX|77002|United States',
  'Big Sky Ranch Supply|Small Business|Amarillo|TX|79101|USA',
  'Trinity Dental Studio|Small Business|Dallas|TX|75201|US',
  'Rio Grande Print Shop|Small Business|El Paso|TX|79901|USA',
  // Small Business: Boston 021xx -> Priya (rule)
  'Beacon Hill Bookkeeping|Small Business|Boston|MA|02108|USA',
  'Back Bay Fitness|Small Business|Boston|MA|02116|USA',
  'Charles River Coffee Co|Small Business|Cambridge|MA|02139|USA',
  // Small Business: no rule -> Small Business - Default pool (Marcus 2 : Priya 1 : Sam 1, Sam capped at 8)
  'Magnolia Florist|Small Business|Savannah|GA|31401|USA',
  'Desert Bloom Landscaping|Small Business|Phoenix|AZ|85004|USA',
  'Rocky Mountain Bike Co|Small Business|Boulder|CO|80302|USA',
  'Bayou Catering|Small Business|New Orleans|LA|70112|USA',
  'Green Mountain Cidery|Small Business|Burlington|VT|05401|USA',
  'Cornhusker Auto Repair|Small Business|Lincoln|NE|68508|USA',
  'Ozark Outdoor Gear|Small Business|Springfield|MO|65806|USA',
  'Palmetto Pet Clinic|Small Business|Charleston|SC|29401|USA',
  'Great Lakes Tutoring|Small Business|Cleveland|OH|44113|USA',
  'Willamette Woodworks|Small Business|Portland|OR|97204|USA',
  'Sandhills Hardware|Small Business|Fayetteville|NC|28301|USA',
  'Prairie Wind Solar|Small Business|Wichita|KS|67202|USA',
  'Sunshine State Pools|Small Business|Tampa|FL|33602|USA',
  'Hoosier Home Inspections|Small Business|Indianapolis|IN|46204|USA',
  'Keystone Cleaning Co|Small Business|Pittsburgh|PA|15222|USA',
  // Partners: Canada -> Dana (rule)
  'Maple Leaf Integrators|Partners|Toronto|Ontario|M5H 2N2|Canada',
  'Pacific Northwest Resellers|Partners|Vancouver|BC|V6B 1A1|Canada',
  'Prairie Systems Group|Partners|Calgary|AB|T2P 1J9|Canada',
  // Partners: no rule -> Partners - Default pool (Dana 1 : Brandon 1)
  'Summit Channel Partners|Partners|Salt Lake City|UT|84101|USA',
  'Keystone Solutions Group|Partners|Philadelphia|PA|19103|USA',
  'Atlantic Cloud Consulting|Partners|Miami|FL|33131|USA',
  'Heartland Value Resellers|Partners|Kansas City|MO|64105|USA',
  'Liberty Systems Integration|Partners|Boston|MA|02110|USA',
  'Copper State Distributors|Partners|Tucson|AZ|85701|USA',
  'Evergreen Partner Network|Partners|Tacoma|WA|98402|USA'
};

// Account.Description is a long text area, which SOQL can't filter on, so demo Accounts are found by name.
Set<String> demoNames = new Set<String>();
for (String spec : accountSpecs) {
  demoNames.add(spec.substringBefore('|'));
}
Integer existingDemoAccounts = [SELECT COUNT() FROM Account WHERE Name IN :demoNames];
Integer inserted = 0;
if (existingDemoAccounts == 0) {
  List<Account> accounts = new List<Account>();
  for (String spec : accountSpecs) {
    List<String> f = spec.split('\\|');
    accounts.add(new Account(
      Name = f[0],
      Segment__c = f[1],
      BillingCity = f[2],
      BillingState = f[3],
      BillingPostalCode = f[4],
      BillingCountry = f[5],
      Description = DEMO_TAG
    ));
  }
  insert accounts; // AccountTerritoryTrigger routes them here, as one bulk insert
  inserted = accounts.size();
}

// ---- Report --------------------------------------------------------------------------------
System.debug(LoggingLevel.ERROR, 'SEED pools created: ' + newPools.size() + ', members created: ' + newMembers.size() + ', rules created: ' + newRules.size());
System.debug(LoggingLevel.ERROR, 'SEED accounts inserted: ' + inserted + (existingDemoAccounts > 0 ? ' (skipped: ' + existingDemoAccounts + ' demo Accounts already exist)' : ''));
for (AggregateResult ar : [
  SELECT Segment__c seg, Owner.Name owner, COUNT(Id) n
  FROM Account
  WHERE Name IN :demoNames
  GROUP BY Segment__c, Owner.Name
  ORDER BY Segment__c, Owner.Name
]) {
  System.debug(LoggingLevel.ERROR, 'SEED   ' + ar.get('seg') + ' -> ' + ar.get('owner') + ': ' + ar.get('n'));
}
for (AggregateResult ar : [
  SELECT Assignment_Method__c method, COUNT(Id) n
  FROM Territory_Assignment_Log__c
  WHERE Account__r.Name IN :demoNames
  GROUP BY Assignment_Method__c
]) {
  System.debug(LoggingLevel.ERROR, 'SEED   log method ' + ar.get('method') + ': ' + ar.get('n'));
}
