@isTest
private class AccountTerritoryTriggerTest {

    @testSetup
    static void setupData() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        List<User> testUsers = new List<User>();
        for (Integer i = 0; i < 2; i++) {
            testUsers.add(new User(
                Alias = 'trig' + i,
                Email = 'triggeruser' + i + '@example.com',
                EmailEncodingKey = 'UTF-8',
                LastName = 'Testing' + i,
                LanguageLocaleKey = 'en_US',
                LocaleSidKey = 'en_US',
                ProfileId = p.Id,
                TimeZoneSidKey = 'America/Los_Angeles',
                UserName = 'territorytriggeruser' + i + '@example.com.antigravity'
            ));
        }
        insert testUsers;

        List<Territory_Rule__c> rules = new List<Territory_Rule__c>();
        rules.add(new Territory_Rule__c(
            Business_Line__c = 'Commercial',
            Address_Type__c = 'Billing',
            State__c = 'NY',
            Country__c = 'US',
            Assigned_User_Id__c = testUsers[0].Id,
            Priority__c = 10,
            Is_Active__c = true
        ));

        rules.add(new Territory_Rule__c(
            Business_Line__c = 'Commercial',
            Address_Type__c = 'Billing',
            State__c = 'TX',
            Country__c = 'US',
            Assigned_User_Id__c = testUsers[1].Id,
            Priority__c = 20,
            Is_Active__c = true
        ));
        insert rules;
    }

    @isTest
    static void testInsertAndOwnerAssigned() {
        User u0 = [SELECT Id FROM User WHERE UserName = 'territorytriggeruser0@example.com.antigravity' LIMIT 1];

        Account acc = new Account(
            Name = 'Trigger Insert NY Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'NY',
            BillingCountry = 'US'
        );

        Test.startTest();
        insert acc;
        Test.stopTest();

        Account updatedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u0.Id, updatedAcc.OwnerId, 'Owner should be assigned to User 0 upon insert');
    }

    @isTest
    static void testUpdateAndOwnerReassigned() {
        User u0 = [SELECT Id FROM User WHERE UserName = 'territorytriggeruser0@example.com.antigravity' LIMIT 1];
        User u1 = [SELECT Id FROM User WHERE UserName = 'territorytriggeruser1@example.com.antigravity' LIMIT 1];

        Account acc = new Account(
            Name = 'Trigger Reassign Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'NY',
            BillingCountry = 'US'
        );
        insert acc;

        Account insertedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u0.Id, insertedAcc.OwnerId);

        Test.startTest();
        acc.BillingState = 'TX';
        update acc;
        Test.stopTest();

        Account updatedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u1.Id, updatedAcc.OwnerId, 'Owner should be reassigned to User 1 upon BillingState change');
    }

    @isTest
    static void testUpdateUnrelatedFieldNoChange() {
        User u0 = [SELECT Id FROM User WHERE UserName = 'territorytriggeruser0@example.com.antigravity' LIMIT 1];

        Account acc = new Account(
            Name = 'Trigger No Change Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'NY',
            BillingCountry = 'US'
        );
        insert acc;

        Account insertedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u0.Id, insertedAcc.OwnerId);

        Test.startTest();
        acc.Name = 'New Name';
        update acc;
        Test.stopTest();

        List<Territory_Assignment_Log__c> logs = [SELECT Id FROM Territory_Assignment_Log__c WHERE Account__c = :acc.Id];
        System.assertEquals(1, logs.size(), 'Only 1 log from insertion should exist, none from the name-only update');
    }

    @isTest
    static void testRecursiveBypass() {
        TerritoryTriggerHandler.isFirstRun = false;

        Account acc = new Account(
            Name = 'Recursive Bypass Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'NY',
            BillingCountry = 'US'
        );

        Test.startTest();
        insert acc;
        Test.stopTest();

        Account insertedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        User currentUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        System.assertEquals(currentUser.Id, insertedAcc.OwnerId, 'Owner should not be changed when recursive bypass is active');
        
        TerritoryTriggerHandler.isFirstRun = true;
    }

    @isTest
    static void testCustomPermissionBypass() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        User bypassUser = new User(
            Alias = 'bypu',
            Email = 'bypassuser@example.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'Bypass',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = p.Id,
            TimeZoneSidKey = 'America/Los_Angeles',
            UserName = 'bypassuser@example.com.antigravity'
        );
        insert bypassUser;

        PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name = 'Territory_Manager' LIMIT 1];
        PermissionSetAssignment psa = new PermissionSetAssignment(
            AssigneeId = bypassUser.Id,
            PermissionSetId = ps.Id
        );
        insert psa;

        System.runAs(bypassUser) {
            Account acc = new Account(
                Name = 'Bypassed Corp',
                Account_Segment__c = 'Commercial',
                BillingState = 'NY',
                BillingCountry = 'US'
            );

            Test.startTest();
            insert acc;
            Test.stopTest();

            Account insertedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
            System.assertEquals(bypassUser.Id, insertedAcc.OwnerId, 'Owner should remain the bypass user');
            
            List<Territory_Assignment_Log__c> logs = [SELECT Id FROM Territory_Assignment_Log__c WHERE Account__c = :acc.Id];
            System.assertEquals(0, logs.size(), 'No logs should be created when bypassed');
        }
    }
}
