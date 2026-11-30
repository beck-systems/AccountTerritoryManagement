// Creates the demo sales reps used by seed-demo-data.apex. Run this first:
//   sf apex run --file scripts/apex/seed-demo-users.apex --target-org territory-dev
//
// Safe to re-run: existing demo users are reactivated, never duplicated. No welcome emails are sent.
// Users are a setup object, so they live in their own script (mixing them with Account/pool DML in
// one transaction fails with MIXED_DML_OPERATION).
//
// Licenses: a Developer Edition org has 2 Salesforce + 3 Salesforce Platform licenses. Dana takes the
// free Salesforce license, so she can own Opportunities; the three Platform reps can own Accounts and
// Contacts but not Opportunities, so the seed data only routes them Small Business Accounts.

String domain = 'td-' + UserInfo.getOrganizationId().left(15).toLowerCase() + '.example.com';
User me = [SELECT TimeZoneSidKey, LocaleSidKey, LanguageLocaleKey, EmailEncodingKey FROM User WHERE Id = :UserInfo.getUserId()];
Map<String, Id> profileIds = new Map<String, Id>();
for (Profile p : [SELECT Id, Name FROM Profile WHERE Name IN ('Standard User', 'Standard Platform User')]) {
  profileIds.put(p.Name, p.Id);
}

// first name, last name, alias, profile
List<List<String>> reps = new List<List<String>>{
  new List<String>{ 'Dana', 'Reyes', 'dreyes', 'Standard User' },
  new List<String>{ 'Marcus', 'Chen', 'mchen', 'Standard Platform User' },
  new List<String>{ 'Priya', 'Natarajan', 'pnataraj', 'Standard Platform User' },
  new List<String>{ 'Sam', 'Okafor', 'sokafor', 'Standard Platform User' }
};

Map<String, List<String>> repByUsername = new Map<String, List<String>>();
for (List<String> r : reps) {
  repByUsername.put((r[0] + '.' + r[1] + '@' + domain).toLowerCase(), r);
}
Map<String, User> existing = new Map<String, User>();
for (User u : [SELECT Id, Username, IsActive FROM User WHERE Username IN :repByUsername.keySet()]) {
  existing.put(u.Username, u);
}

List<User> toInsert = new List<User>();
List<User> toReactivate = new List<User>();
for (String username : repByUsername.keySet()) {
  List<String> r = repByUsername.get(username);
  if (existing.containsKey(username)) {
    if (!existing.get(username).IsActive) {
      toReactivate.add(new User(Id = existing.get(username).Id, IsActive = true));
    }
    continue;
  }
  toInsert.add(new User(
    FirstName = r[0],
    LastName = r[1],
    Alias = r[2],
    Username = username,
    Email = username,
    CommunityNickname = r[2] + '.' + domain.left(18),
    ProfileId = profileIds.get(r[3]),
    TimeZoneSidKey = me.TimeZoneSidKey,
    LocaleSidKey = me.LocaleSidKey,
    LanguageLocaleKey = me.LanguageLocaleKey,
    EmailEncodingKey = me.EmailEncodingKey,
    Title = 'Account Executive',
    // Developer Edition has only a couple of CRM Content feature licenses; the demo doesn't need one.
    UserPermissionsSFContentUser = false
  ));
}

Database.DMLOptions noEmail = new Database.DMLOptions();
noEmail.EmailHeader.triggerUserEmail = false;
noEmail.OptAllOrNone = true;
Database.insert(toInsert, noEmail);
update toReactivate;

System.debug(LoggingLevel.ERROR, 'SEED users created: ' + toInsert.size() + ', reactivated: ' + toReactivate.size() + ', already active: ' + (reps.size() - toInsert.size() - toReactivate.size()));
for (User u : [SELECT Name, Username, Profile.UserLicense.Name FROM User WHERE Username IN :repByUsername.keySet() ORDER BY Name]) {
  System.debug(LoggingLevel.ERROR, 'SEED   ' + u.Name + ' <' + u.Username + '> ' + u.Profile.UserLicense.Name);
}
