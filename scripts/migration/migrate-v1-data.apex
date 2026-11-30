// =====================================================================================================
// Territory Management v1 -> v2 data migration
//
// Run AFTER the v2 metadata is deployed (phase 1) and BEFORE the v1 cleanup deploy (phase 2), either
// from GitHub (Actions > Migrate v1 data) or locally:
//
//     sf apex run --file scripts/migration/migrate-v1-data.apex --target-org <alias>
//
// What it does (safe to run repeatedly; already-migrated records are skipped):
//   1. Territory rules: Business_Line__c -> Segment__c, Assigned_User_Id__c (text) -> Assigned_User__c (lookup)
//   2. Round robin: each Round_Robin_State__c becomes a Default Assignment Pool for its segment, with one
//      Pool Member per user in the old list. The rotation continues where it left off.
//   3. Accounts: Account_Segment__c -> Segment__c, up to 5,000 per run. Re-run until "Accounts left: 0".
//
// v1 installs differ between orgs, so every v1 field and object is looked up at run time with Schema
// describe and accessed dynamically. Anything missing is reported and skipped instead of failing to compile.
//
// Territory routing is bypassed for these updates, so no owner changes while migrating.
// Look for lines starting with "MIGRATION" in the output.
// =====================================================================================================

TerritoryTriggerHandler.bypassed = true;
List<String> report = new List<String>();
Pattern USER_ID = Pattern.compile('005[a-zA-Z0-9]{12}([a-zA-Z0-9]{3})?');
Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();

Map<String, Schema.SObjectField> ruleFields = Schema.SObjectType.Territory_Rule__c.fields.getMap();
Map<String, Schema.SObjectField> accountFields = Schema.SObjectType.Account.fields.getMap();
Boolean hasRuleSegment = ruleFields.containsKey('business_line__c');
Boolean hasRuleUserId = ruleFields.containsKey('assigned_user_id__c');
Boolean hasRoundRobin = globalDescribe.containsKey('round_robin_state__c');
Boolean hasAccountSegment = accountFields.containsKey('account_segment__c');
report.add(
    'v1 schema found: Territory_Rule__c.Business_Line__c=' + hasRuleSegment +
    ', Territory_Rule__c.Assigned_User_Id__c=' + hasRuleUserId +
    ', Round_Robin_State__c=' + hasRoundRobin +
    ', Account.Account_Segment__c=' + hasAccountSegment
);

// ---- 1. Rules -----------------------------------------------------------------------------------
if (hasRuleSegment || hasRuleUserId) {
    List<String> selectFields = new List<String>{ 'Id', 'Name', 'Segment__c', 'Assigned_User__c', 'Assignment_Pool__c' };
    if (hasRuleSegment) {
        selectFields.add('Business_Line__c');
    }
    if (hasRuleUserId) {
        selectFields.add('Assigned_User_Id__c');
    }
    List<Territory_Rule__c> rules = Database.query('SELECT ' + String.join(selectFields, ', ') + ' FROM Territory_Rule__c');

    Set<Id> referencedUsers = new Set<Id>();
    for (Territory_Rule__c r : rules) {
        String raw = hasRuleUserId ? (String) r.get('Assigned_User_Id__c') : null;
        if (raw != null && USER_ID.matcher(raw.trim()).matches()) {
            referencedUsers.add(Id.valueOf(raw.trim()));
        }
    }
    Map<Id, User> existingUsers = new Map<Id, User>([SELECT Id FROM User WHERE Id IN :referencedUsers]);

    List<Territory_Rule__c> ruleUpdates = new List<Territory_Rule__c>();
    for (Territory_Rule__c r : rules) {
        Boolean changed = false;
        String oldSegment = hasRuleSegment ? (String) r.get('Business_Line__c') : null;
        if (r.Segment__c == null && oldSegment != null) {
            r.Segment__c = oldSegment;
            changed = true;
        }
        String raw = hasRuleUserId ? (String) r.get('Assigned_User_Id__c') : null;
        if (r.Assigned_User__c == null && r.Assignment_Pool__c == null && raw != null && USER_ID.matcher(raw.trim()).matches()) {
            Id userId = Id.valueOf(raw.trim());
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
    Integer ruleFailures = 0;
    for (Database.SaveResult sr : Database.update(ruleUpdates, false)) {
        if (!sr.isSuccess()) {
            ruleFailures++;
            report.add('Rule ' + ruleUpdates[ruleIndex].Name + ' needs attention: ' + sr.getErrors()[0].getMessage());
        }
        ruleIndex++;
    }
    report.add('Rules migrated: ' + (ruleUpdates.size() - ruleFailures) + ' of ' + rules.size() + ' (failed: ' + ruleFailures + ')');
} else {
    report.add('Rules: no v1 rule fields in this org, nothing to migrate');
}

// ---- 2. Round robin -> default pools -----------------------------------------------------------
if (hasRoundRobin) {
    Map<String, Schema.SObjectField> rrFields = globalDescribe.get('round_robin_state__c').getDescribe().fields.getMap();
    if (rrFields.containsKey('business_line__c') && rrFields.containsKey('user_ids__c')) {
        Boolean hasLastIndex = rrFields.containsKey('last_index__c');
        Set<String> segmentsWithDefault = new Set<String>();
        for (Assignment_Pool__c p : [SELECT Segment__c FROM Assignment_Pool__c WHERE Is_Default__c = TRUE AND Segment__c != NULL]) {
            segmentsWithDefault.add(p.Segment__c);
        }

        Map<String, Assignment_Pool__c> newPools = new Map<String, Assignment_Pool__c>();
        Map<String, List<Id>> orderedUsersBySegment = new Map<String, List<Id>>();
        String rrQuery = 'SELECT Business_Line__c, User_Ids__c' + (hasLastIndex ? ', Last_Index__c' : '') + ' FROM Round_Robin_State__c';
        for (SObject state : Database.query(rrQuery)) {
            String segment = (String) state.get('Business_Line__c');
            if (String.isBlank(segment) || segmentsWithDefault.contains(segment) || newPools.containsKey(segment)) {
                continue;
            }
            String userIdsText = (String) state.get('User_Ids__c');
            List<Id> userIds = new List<Id>();
            for (String line : (userIdsText == null ? '' : userIdsText).split('\n')) {
                String value = line.trim();
                if (USER_ID.matcher(value).matches()) {
                    userIds.add(Id.valueOf(value));
                }
            }
            Decimal lastIndex = hasLastIndex ? (Decimal) state.get('Last_Index__c') : null;
            // Rotate the list so the user who was "next" in v1 comes first.
            Integer nextIndex = lastIndex == null || userIds.isEmpty() ? 0 : Math.mod(lastIndex.intValue() + 1, userIds.size());
            if (nextIndex < 0) {
                nextIndex = 0;
            }
            List<Id> rotated = new List<Id>();
            for (Integer i = 0; i < userIds.size(); i++) {
                rotated.add(userIds[Math.mod(nextIndex + i, userIds.size())]);
            }
            orderedUsersBySegment.put(segment, rotated);
            newPools.put(
                segment,
                new Assignment_Pool__c(
                    Name = segment + ' default (migrated)',
                    Segment__c = segment,
                    Is_Default__c = true,
                    Is_Active__c = true,
                    Description__c = 'Created from the v1 round robin rotation.'
                )
            );
        }

        // Pools whose segment is not in the Territory_Segment value set fail here; report and drop them.
        List<String> poolSegments = new List<String>(newPools.keySet());
        List<Assignment_Pool__c> poolRows = new List<Assignment_Pool__c>();
        for (String segment : poolSegments) {
            poolRows.add(newPools.get(segment));
        }
        Integer poolIndex = 0;
        for (Database.SaveResult sr : Database.insert(poolRows, false)) {
            if (!sr.isSuccess()) {
                report.add('Rotation for segment ' + poolSegments[poolIndex] + ' not migrated: ' + sr.getErrors()[0].getMessage());
                newPools.remove(poolSegments[poolIndex]);
            }
            poolIndex++;
        }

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
    } else {
        report.add('Round_Robin_State__c exists but lacks Business_Line__c or User_Ids__c; rotations not migrated');
    }
} else {
    report.add('Round robin: no Round_Robin_State__c in this org, nothing to migrate');
}

// ---- 3. Accounts --------------------------------------------------------------------------------
if (hasAccountSegment) {
    List<Account> accounts = Database.query(
        'SELECT Id, Name, Account_Segment__c FROM Account WHERE Account_Segment__c != null AND Segment__c = null LIMIT 5000'
    );
    for (Account a : accounts) {
        a.Segment__c = (String) a.get('Account_Segment__c');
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
    Integer remaining = Database.countQuery('SELECT COUNT() FROM Account WHERE Account_Segment__c != null AND Segment__c = null');
    report.add('Accounts migrated this run: ' + (accounts.size() - failed) + ', failed: ' + failed);
    report.add('Accounts left: ' + remaining + (remaining > 0 ? ' (run the script again)' : ' (data migration complete; phase 2 cleanup is safe)'));
} else {
    report.add('Accounts: no Account_Segment__c in this org, nothing to migrate');
    report.add('Accounts left: 0 (data migration complete; phase 2 cleanup is safe)');
}

TerritoryTriggerHandler.bypassed = false;
for (String line : report) {
    System.debug(LoggingLevel.ERROR, 'MIGRATION ' + line);
}
