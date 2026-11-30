// =====================================================================================================
// Territory Management v1 -> v2 data migration
//
// Run AFTER the v2 metadata is deployed (phase 1) and BEFORE the v1 cleanup deploy (phase 2):
//
//     sf apex run --file scripts/migration/migrate-v1-data.apex --target-org <alias>
//
// What it does (safe to run repeatedly; already-migrated records are skipped):
//   1. Territory rules: Business_Line__c -> Segment__c, Assigned_User_Id__c (text) -> Assigned_User__c (lookup)
//   2. Round robin: each Round_Robin_State__c becomes a Default Assignment Pool for its segment, with one
//      Pool Member per user in the old list. The rotation continues where it left off.
//   3. Accounts: Account_Segment__c -> Segment__c, up to 5,000 per run. Re-run until "Accounts left: 0".
//
// Territory routing is bypassed for these updates, so no owner changes while migrating.
// Look for lines starting with "MIGRATION" in the output.
// =====================================================================================================

TerritoryTriggerHandler.bypassed = true;
List<String> report = new List<String>();
Pattern USER_ID = Pattern.compile('005[a-zA-Z0-9]{12}([a-zA-Z0-9]{3})?');

// ---- 1. Rules -----------------------------------------------------------------------------------
List<Territory_Rule__c> rules = [
    SELECT Id, Name, Business_Line__c, Assigned_User_Id__c, Segment__c, Assigned_User__c, Assignment_Pool__c
    FROM Territory_Rule__c
];
Set<Id> referencedUsers = new Set<Id>();
for (Territory_Rule__c r : rules) {
    if (r.Assigned_User_Id__c != null && USER_ID.matcher(r.Assigned_User_Id__c.trim()).matches()) {
        referencedUsers.add(Id.valueOf(r.Assigned_User_Id__c.trim()));
    }
}
Map<Id, User> existingUsers = new Map<Id, User>([SELECT Id FROM User WHERE Id IN :referencedUsers]);

List<Territory_Rule__c> ruleUpdates = new List<Territory_Rule__c>();
for (Territory_Rule__c r : rules) {
    Boolean changed = false;
    if (r.Segment__c == null && r.Business_Line__c != null) {
        r.Segment__c = r.Business_Line__c;
        changed = true;
    }
    if (
        r.Assigned_User__c == null &&
        r.Assignment_Pool__c == null &&
        r.Assigned_User_Id__c != null &&
        USER_ID.matcher(r.Assigned_User_Id__c.trim()).matches()
    ) {
        Id userId = Id.valueOf(r.Assigned_User_Id__c.trim());
        if (existingUsers.containsKey(userId)) {
            r.Assigned_User__c = userId;
            changed = true;
        }
    }
    if (changed) {
        ruleUpdates.add(r);
    }
}
Integer ruleIndex = 0;
for (Database.SaveResult sr : Database.update(ruleUpdates, false)) {
    if (!sr.isSuccess()) {
        report.add('Rule ' + ruleUpdates[ruleIndex].Name + ' needs attention: ' + sr.getErrors()[0].getMessage());
    }
    ruleIndex++;
}
report.add('Rules migrated: ' + ruleUpdates.size());

// ---- 2. Round robin -> default pools -----------------------------------------------------------
Set<String> segmentsWithDefault = new Set<String>();
for (Assignment_Pool__c p : [SELECT Segment__c FROM Assignment_Pool__c WHERE Is_Default__c = TRUE AND Segment__c != NULL]) {
    segmentsWithDefault.add(p.Segment__c);
}

Map<String, Assignment_Pool__c> newPools = new Map<String, Assignment_Pool__c>();
Map<String, List<Id>> orderedUsersBySegment = new Map<String, List<Id>>();
for (Round_Robin_State__c state : [SELECT Business_Line__c, User_Ids__c, Last_Index__c FROM Round_Robin_State__c]) {
    if (String.isBlank(state.Business_Line__c) || segmentsWithDefault.contains(state.Business_Line__c)) {
        continue;
    }
    List<Id> userIds = new List<Id>();
    for (String line : (state.User_Ids__c == null ? '' : state.User_Ids__c).split('\n')) {
        String value = line.trim();
        if (USER_ID.matcher(value).matches()) {
            userIds.add(Id.valueOf(value));
        }
    }
    // Rotate the list so the user who was "next" in v1 comes first.
    Integer nextIndex = state.Last_Index__c == null || userIds.isEmpty() ? 0 : Math.mod(state.Last_Index__c.intValue() + 1, userIds.size());
    List<Id> rotated = new List<Id>();
    for (Integer i = 0; i < userIds.size(); i++) {
        rotated.add(userIds[Math.mod(nextIndex + i, userIds.size())]);
    }
    orderedUsersBySegment.put(state.Business_Line__c, rotated);
    newPools.put(
        state.Business_Line__c,
        new Assignment_Pool__c(
            Name = state.Business_Line__c + ' default (migrated)',
            Segment__c = state.Business_Line__c,
            Is_Default__c = true,
            Is_Active__c = true,
            Description__c = 'Created from the v1 round robin rotation.'
        )
    );
}
insert newPools.values();

Set<Id> allPoolUsers = new Set<Id>();
for (List<Id> ids : orderedUsersBySegment.values()) {
    allPoolUsers.addAll(ids);
}
Map<Id, User> poolUsers = new Map<Id, User>([SELECT Id FROM User WHERE Id IN :allPoolUsers]);

List<Pool_Member__c> members = new List<Pool_Member__c>();
Datetime base = System.now().addDays(-1);
for (String segment : newPools.keySet()) {
    Integer position = 0;
    for (Id userId : orderedUsersBySegment.get(segment)) {
        if (!poolUsers.containsKey(userId)) {
            report.add('Skipped unknown user ' + userId + ' in the ' + segment + ' rotation');
            continue;
        }
        // Equal counters; staggered "last assigned" times keep the v1 order (oldest goes first).
        members.add(
            new Pool_Member__c(
                Assignment_Pool__c = newPools.get(segment).Id,
                User__c = userId,
                Weight__c = 1,
                Is_Active__c = true,
                Assignments_Received__c = 0,
                Last_Assigned_At__c = base.addSeconds(position++)
            )
        );
    }
}
insert members;
report.add('Default pools created: ' + newPools.size() + ' with ' + members.size() + ' members');

// ---- 3. Accounts --------------------------------------------------------------------------------
List<Account> accounts = [
    SELECT Id, Name, Account_Segment__c
    FROM Account
    WHERE Account_Segment__c != NULL AND Segment__c = NULL
    LIMIT 5000
];
for (Account a : accounts) {
    a.Segment__c = a.Account_Segment__c;
}
Integer failed = 0;
Integer accountIndex = 0;
for (Database.SaveResult sr : Database.update(accounts, false)) {
    if (!sr.isSuccess()) {
        failed++;
        if (failed <= 20) {
            report.add('Account ' + accounts[accountIndex].Name + ' not migrated: ' + sr.getErrors()[0].getMessage());
        }
    }
    accountIndex++;
}
Integer remaining = [SELECT COUNT() FROM Account WHERE Account_Segment__c != NULL AND Segment__c = NULL];
report.add('Accounts migrated this run: ' + (accounts.size() - failed) + ', failed: ' + failed);
report.add('Accounts left: ' + remaining + (remaining > 0 ? ' (run the script again)' : ' (data migration complete; phase 2 cleanup is safe)'));

TerritoryTriggerHandler.bypassed = false;
for (String line : report) {
    System.debug(LoggingLevel.ERROR, 'MIGRATION ' + line);
}
