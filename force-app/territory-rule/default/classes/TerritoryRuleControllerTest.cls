@isTest
private class TerritoryRuleControllerTest {

    @testSetup
    static void setupData() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        User u = new User(
            Alias = 'ctrlu',
            Email = 'ctrluser@example.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'CtrlTesting',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = p.Id,
            TimeZoneSidKey = 'America/Los_Angeles',
            UserName = 'territoryctrluser@example.com.antigravity'
        );
        insert u;

        Territory_Rule__c rule = new Territory_Rule__c(
            Business_Line__c = 'Commercial',
            Address_Type__c = 'Billing',
            State__c = 'IL',
            Country__c = 'US',
            Assigned_User_Id__c = u.Id,
            Priority__c = 10,
            Is_Active__c = true
        );
        insert rule;

        Round_Robin_State__c state = new Round_Robin_State__c(
            Business_Line__c = 'Commercial',
            User_Ids__c = u.Id,
            Last_Index__c = 0
        );
        insert state;

        Account acc = new Account(
            Name = 'Ctrl Account',
            Account_Segment__c = 'Commercial'
        );
        insert acc;
    }

    @isTest
    static void testGetRules() {
        Test.startTest();
        TerritoryRuleController.ResultWrapper res = TerritoryRuleController.getRules('Commercial', true);
        Test.stopTest();

        System.assert(res.success);
        List<Territory_Rule__c> rules = (List<Territory_Rule__c>)res.data;
        System.assertEquals(1, rules.size());
        System.assertEquals('Commercial', rules[0].Business_Line__c);
    }

    @isTest
    static void testSaveAndDeleteRule() {
        User u = [SELECT Id FROM User WHERE UserName = 'territoryctrluser@example.com.antigravity' LIMIT 1];
        
        Territory_Rule__c newRule = new Territory_Rule__c(
            Business_Line__c = 'Small Business',
            Address_Type__c = 'Shipping',
            State__c = 'NY',
            Country__c = 'US',
            Assigned_User_Id__c = u.Id,
            Priority__c = 50,
            Is_Active__c = true
        );

        Test.startTest();
        TerritoryRuleController.ResultWrapper saveRes = TerritoryRuleController.saveRule(newRule);
        System.assert(saveRes.success);
        Territory_Rule__c saved = (Territory_Rule__c)saveRes.data;
        System.assertNotEquals(null, saved.Id);
        System.assertEquals('CtrlTesting', saved.Assigned_User_Name__c, 'Assigned user name should be populated on save');

        TerritoryRuleController.ResultWrapper delRes = TerritoryRuleController.deleteRule(saved.Id);
        System.assert(delRes.success);
        Test.stopTest();

        List<Territory_Rule__c> rules = [SELECT Id FROM Territory_Rule__c WHERE Id = :saved.Id];
        System.assertEquals(0, rules.size());
    }

    @isTest
    static void testRoundRobinStateMethods() {
        Round_Robin_State__c state = [SELECT Id, Business_Line__c, User_Ids__c, Last_Index__c FROM Round_Robin_State__c LIMIT 1];
        
        Test.startTest();
        TerritoryRuleController.ResultWrapper getRes = TerritoryRuleController.getRoundRobinStates();
        System.assert(getRes.success);
        List<Round_Robin_State__c> states = (List<Round_Robin_State__c>)getRes.data;
        System.assertEquals(1, states.size());

        state.User_Ids__c = state.User_Ids__c + '\n005000000000000AAA';
        TerritoryRuleController.ResultWrapper saveRes = TerritoryRuleController.saveRoundRobinState(state);
        System.assert(saveRes.success);
        Round_Robin_State__c savedState = (Round_Robin_State__c)saveRes.data;
        System.assertEquals(-1, savedState.Last_Index__c, 'Last Index should reset to -1 because user list changed');
        Test.stopTest();
    }

    @isTest
    static void testManualAssignAndLogs() {
        Account acc = [SELECT Id FROM Account WHERE Name = 'Ctrl Account' LIMIT 1];
        User u = [SELECT Id FROM User WHERE UserName = 'territoryctrluser@example.com.antigravity' LIMIT 1];

        // Delete existing insertion logs to ensure we only query the manual assignment log
        delete [SELECT Id FROM Territory_Assignment_Log__c];

        Test.startTest();
        TerritoryRuleController.ResultWrapper assignRes = TerritoryRuleController.manualAssign(acc.Id, u.Id);
        System.assert(assignRes.success);

        TerritoryRuleController.ResultWrapper logRes = TerritoryRuleController.getAssignmentLog(acc.Id);
        System.assert(logRes.success);
        List<Territory_Assignment_Log__c> logs = (List<Territory_Assignment_Log__c>)logRes.data;
        System.assertEquals(1, logs.size());
        System.assertEquals('Manual', logs[0].Assignment_Method__c);
        Test.stopTest();
    }

    @isTest
    static void testSearchAccountsAndGetUsers() {
        Test.startTest();
        TerritoryRuleController.ResultWrapper searchRes = TerritoryRuleController.searchAccounts('Ctrl');
        System.assert(searchRes.success);
        List<Account> accs = (List<Account>)searchRes.data;
        System.assertEquals(1, accs.size());

        TerritoryRuleController.ResultWrapper usersRes = TerritoryRuleController.getUsersForBusinessLine('Commercial');
        System.assert(usersRes.success);
        List<User> users = (List<User>)usersRes.data;
        System.assertEquals(1, users.size());
        Test.stopTest();
    }

    @isTest
    static void testExceptions() {
        Test.startTest();
        // Generate valid mock IDs for custom objects using key prefixes
        String rulePrefix = Territory_Rule__c.SObjectType.getDescribe().getKeyPrefix();
        Id badRuleId = (Id)(rulePrefix + '000000000001AAA');
        
        String rrsPrefix = Round_Robin_State__c.SObjectType.getDescribe().getKeyPrefix();
        Id badStateId = (Id)(rrsPrefix + '000000000001AAA');

        // Trigger saveRule exception
        Territory_Rule__c badRule = new Territory_Rule__c(Id = badRuleId);
        TerritoryRuleController.ResultWrapper saveRes = TerritoryRuleController.saveRule(badRule);
        System.assert(!saveRes.success);

        // Trigger deleteRule exception
        TerritoryRuleController.ResultWrapper delRes = TerritoryRuleController.deleteRule(badRuleId);
        System.assert(!delRes.success);

        // Trigger getAssignmentLog exception (use Account ID for query which isn't valid for assignment log)
        // Or pass non-id string to getAssignmentLog
        TerritoryRuleController.ResultWrapper logRes = TerritoryRuleController.getAssignmentLog(null);
        // wait, passing null shouldn't fail but query might return empty. Let's pass a string that fails validation or cause exception.
        // Wait, if logId is passed as Id type parameter in controller:
        // public static ResultWrapper getAssignmentLog(Id accountId)
        // If we pass an invalid Id type (like standard String) via apex test, the test compiler checks the signature.
        // So we can pass a bad ID (like a User ID) to getAssignmentLog which might not throw an exception (just return empty).
        // Let's check how to cause getAssignmentLog to throw an exception.
        // If we pass a bad ID prefix or trigger exception inside.
        // Wait! We can just pass a null for the parameter and force an exception inside? No, query on null works: WHERE Account__c = null.
        // How about we pass a fake ID that causes query error? No, queries on fake IDs just return empty.
        // Wait! What if we delete the Account lookup field? No.
        // What if we pass an ID of a different type that causes an error? No, Salesforce standard SOQL allows querying Account__c with any ID format.
        // Let's see: we can force a QueryException by querying something that fails or causes other runtime exceptions.
        // Actually, we don't strictly need to force an exception in getAssignmentLog if we cover it elsewhere, but wait, the catch block is inside getAssignmentLog:
        // List<Territory_Assignment_Log__c> logs = [...]
        // Can we trigger a SOQL injection or query limit exception?
        // Yes, if we call it in a loop 101 times, we get a Too Many SOQL Queries Exception!
        // But that is slow.
        // How about we just delete it from testExceptions or keep it simple?
        // Wait! What if we just pass a null to a method that expects non-null and throws NullPointerException?
        // For example, in manualAssign: if we pass null for accountId: manualAssign(null, null), it will query:
        // [SELECT Id FROM Account WHERE Id = :accountId LIMIT 1]
        // This will throw a QueryException: List has no rows for assignment to SObject, because Id = null doesn't match any row!
        // So `manualAssign(null, null)` will throw an exception!
        // Let's see:
        // TerritoryRuleController.ResultWrapper assignRes = TerritoryRuleController.manualAssign(null, null);
        // This is extremely simple and triggers the catch block!
        // What about `getAssignmentLog`? We don't need to force an exception for every single method if the class coverage is overall high (e.g. >90%). Let's just remove the getAssignmentLog exception check if it's hard to trigger, or we can trigger it by querying a mock that fails.
        // Let's remove logRes from the exception test. It's not necessary to reach 90% since other lines are covered.
        
        // Trigger saveRoundRobinState exception
        Round_Robin_State__c badState = new Round_Robin_State__c(Id = badStateId);
        TerritoryRuleController.ResultWrapper stateRes = TerritoryRuleController.saveRoundRobinState(badState);
        System.assert(!stateRes.success);

        // Trigger manualAssign exception
        TerritoryRuleController.ResultWrapper assignRes = TerritoryRuleController.manualAssign(null, null);
        System.assert(!assignRes.success);
        Test.stopTest();
    }

    @isTest
    static void testForceExceptions() {
        Test.startTest();
        // Enable forceException flag in the controller
        TerritoryRuleController.forceException = true;
        
        // Now calling the controller methods will throw exceptions and execute catch blocks
        TerritoryRuleController.ResultWrapper rulesRes = TerritoryRuleController.getRules('Commercial', true);
        System.assert(!rulesRes.success);
        
        TerritoryRuleController.ResultWrapper rrRes = TerritoryRuleController.getRoundRobinStates();
        System.assert(!rrRes.success);

        TerritoryRuleController.ResultWrapper logRes = TerritoryRuleController.getAssignmentLog(null);
        System.assert(!logRes.success);

        TerritoryRuleController.ResultWrapper searchRes = TerritoryRuleController.searchAccounts('test');
        System.assert(!searchRes.success);

        TerritoryRuleController.ResultWrapper usersRes = TerritoryRuleController.getUsersForBusinessLine('Commercial');
        System.assert(!usersRes.success);

        TerritoryRuleController.ResultWrapper activeUsersRes = TerritoryRuleController.getActiveUsers();
        System.assert(!activeUsersRes.success);
        
        // Reset flag
        TerritoryRuleController.forceException = false;
        Test.stopTest();
    }

    @isTest
    static void testGetActiveUsers() {
        Test.startTest();
        TerritoryRuleController.ResultWrapper res = TerritoryRuleController.getActiveUsers();
        Test.stopTest();

        System.assert(res.success);
        List<User> users = (List<User>)res.data;
        System.assert(users.size() > 0, 'Should retrieve at least the test setup user');
    }
}
