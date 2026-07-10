@isTest
private class TerritoryAssignmentServiceTest {

    @testSetup
    static void setupData() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        List<User> testUsers = new List<User>();
        for (Integer i = 0; i < 3; i++) {
            testUsers.add(new User(
                Alias = 'tusr' + i,
                Email = 'testuser' + i + '@example.com',
                EmailEncodingKey = 'UTF-8',
                LastName = 'Testing' + i,
                LanguageLocaleKey = 'en_US',
                LocaleSidKey = 'en_US',
                ProfileId = p.Id,
                TimeZoneSidKey = 'America/Los_Angeles',
                UserName = 'territorytestuser' + i + '@example.com.antigravity'
            ));
        }
        insert testUsers;

        List<Territory_Rule__c> rules = new List<Territory_Rule__c>();
        
        rules.add(new Territory_Rule__c(
            Business_Line__c = 'Commercial',
            Address_Type__c = 'Billing',
            State__c = 'IL',
            Country__c = 'US',
            Assigned_User_Id__c = testUsers[0].Id,
            Priority__c = 10,
            Is_Active__c = true
        ));

        rules.add(new Territory_Rule__c(
            Business_Line__c = 'Commercial',
            Address_Type__c = 'Shipping',
            State__c = 'CA',
            Country__c = '',
            Assigned_User_Id__c = testUsers[1].Id,
            Priority__c = 20,
            Is_Active__c = true
        ));

        insert rules;

        Round_Robin_State__c rrState = new Round_Robin_State__c(
            Business_Line__c = 'Commercial',
            User_Ids__c = testUsers[1].Id + '\n' + testUsers[2].Id,
            Last_Index__c = -1
        );
        insert rrState;
    }

    @isTest
    static void testBillingStateMatch() {
        User u0 = [SELECT Id FROM User WHERE UserName = 'territorytestuser0@example.com.antigravity' LIMIT 1];
        
        Account acc = new Account(
            Name = 'IL Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'IL',
            BillingCountry = 'US'
        );

        Test.startTest();
        insert acc;
        Test.stopTest();

        Account updatedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u0.Id, updatedAcc.OwnerId, 'Owner should be assigned to User 0 based on Billing State Match');

        List<Territory_Assignment_Log__c> logs = [SELECT Assignment_Method__c, Matched_Rule__c FROM Territory_Assignment_Log__c WHERE Account__c = :acc.Id];
        System.assertEquals(1, logs.size());
        System.assertEquals('Rule Match', logs[0].Assignment_Method__c);
    }

    @isTest
    static void testShippingStateMatch() {
        User u1 = [SELECT Id FROM User WHERE UserName = 'territorytestuser1@example.com.antigravity' LIMIT 1];
        
        Account acc = new Account(
            Name = 'CA Corp',
            Account_Segment__c = 'Commercial',
            ShippingState = 'CA',
            ShippingCountry = 'US'
        );

        Test.startTest();
        insert acc;
        Test.stopTest();

        Account updatedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u1.Id, updatedAcc.OwnerId, 'Owner should be assigned to User 1 based on Shipping State Match');
    }

    @isTest
    static void testWildcardCountryMatch() {
        User u1 = [SELECT Id FROM User WHERE UserName = 'territorytestuser1@example.com.antigravity' LIMIT 1];
        
        Account acc = new Account(
            Name = 'Canada CA Corp',
            Account_Segment__c = 'Commercial',
            ShippingState = 'CA',
            ShippingCountry = 'Canada'
        );

        Test.startTest();
        insert acc;
        Test.stopTest();

        Account updatedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u1.Id, updatedAcc.OwnerId, 'Wildcard country should match and assign to User 1');
    }

    @isTest
    static void testPriorityOrdering() {
        User u2 = [SELECT Id FROM User WHERE UserName = 'territorytestuser2@example.com.antigravity' LIMIT 1];
        
        insert new Territory_Rule__c(
            Business_Line__c = 'Commercial',
            Address_Type__c = 'Billing',
            State__c = 'IL',
            Country__c = 'US',
            Assigned_User_Id__c = u2.Id,
            Priority__c = 5,
            Is_Active__c = true
        );

        Account acc = new Account(
            Name = 'IL Priority Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'IL',
            BillingCountry = 'US'
        );

        Test.startTest();
        insert acc;
        Test.stopTest();

        Account updatedAcc = [SELECT OwnerId FROM Account WHERE Id = :acc.Id];
        System.assertEquals(u2.Id, updatedAcc.OwnerId, 'Lower priority number (5 vs 10) rule should win and assign to User 2');
    }

    @isTest
    static void testRoundRobinFallbackAndRotation() {
        User u1 = [SELECT Id FROM User WHERE UserName = 'territorytestuser1@example.com.antigravity' LIMIT 1];
        User u2 = [SELECT Id FROM User WHERE UserName = 'territorytestuser2@example.com.antigravity' LIMIT 1];

        Account acc1 = new Account(
            Name = 'NY Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'NY',
            BillingCountry = 'US'
        );
        Account acc2 = new Account(
            Name = 'TX Corp',
            Account_Segment__c = 'Commercial',
            BillingState = 'TX',
            BillingCountry = 'US'
        );

        Test.startTest();
        insert acc1;
        insert acc2;
        Test.stopTest();

        Account updatedAcc1 = [SELECT OwnerId FROM Account WHERE Id = :acc1.Id];
        Account updatedAcc2 = [SELECT OwnerId FROM Account WHERE Id = :acc2.Id];

        System.assertEquals(u1.Id, updatedAcc1.OwnerId, 'First round robin should assign User 1');
        System.assertEquals(u2.Id, updatedAcc2.OwnerId, 'Second round robin should assign User 2');

        List<Territory_Assignment_Log__c> logs = [SELECT Assignment_Method__c, Notes__c FROM Territory_Assignment_Log__c WHERE Account__c IN (:acc1.Id, :acc2.Id) ORDER BY CreatedDate ASC];
        System.assertEquals(2, logs.size());
        System.assertEquals('Round Robin', logs[0].Assignment_Method__c);
        System.assertEquals('Round Robin', logs[1].Assignment_Method__c);
    }

    @isTest
    static void testRoundRobinWrapAround() {
        User u1 = [SELECT Id FROM User WHERE UserName = 'territorytestuser1@example.com.antigravity' LIMIT 1];
        User u2 = [SELECT Id FROM User WHERE UserName = 'territorytestuser2@example.com.antigravity' LIMIT 1];

        List<Account> accs = new List<Account>{
            new Account(Name = 'NY Corp 1', Account_Segment__c = 'Commercial', BillingState = 'NY', BillingCountry = 'US'),
            new Account(Name = 'NY Corp 2', Account_Segment__c = 'Commercial', BillingState = 'NY', BillingCountry = 'US'),
            new Account(Name = 'NY Corp 3', Account_Segment__c = 'Commercial', BillingState = 'NY', BillingCountry = 'US')
        };

        Test.startTest();
        insert accs;
        Test.stopTest();

        Account updatedAcc1 = [SELECT OwnerId FROM Account WHERE Id = :accs[0].Id];
        Account updatedAcc2 = [SELECT OwnerId FROM Account WHERE Id = :accs[1].Id];
        Account updatedAcc3 = [SELECT OwnerId FROM Account WHERE Id = :accs[2].Id];

        System.assertEquals(u1.Id, updatedAcc1.OwnerId);
        System.assertEquals(u2.Id, updatedAcc2.OwnerId);
        System.assertEquals(u1.Id, updatedAcc3.OwnerId, 'Third round robin should wrap around back to User 1');
    }

    @isTest
    static void testBulkAssignment() {
        User u0 = [SELECT Id FROM User WHERE UserName = 'territorytestuser0@example.com.antigravity' LIMIT 1];

        List<Account> bulkAccounts = new List<Account>();
        for (Integer i = 0; i < 50; i++) {
            bulkAccounts.add(new Account(
                Name = 'Bulk Account ' + i,
                Account_Segment__c = 'Commercial',
                BillingState = 'IL',
                BillingCountry = 'US'
            ));
        }

        Test.startTest();
        insert bulkAccounts;
        Test.stopTest();

        List<Account> updatedAccounts = [SELECT OwnerId FROM Account WHERE Id IN :bulkAccounts];
        System.assertEquals(50, updatedAccounts.size());
        for (Account a : updatedAccounts) {
            System.assertEquals(u0.Id, a.OwnerId, 'All bulk accounts should be assigned to User 0');
        }

        List<Territory_Assignment_Log__c> logs = [SELECT Id FROM Territory_Assignment_Log__c WHERE Account__c IN :bulkAccounts];
        System.assertEquals(50, logs.size(), 'Logs should be created for each bulk account processed');
    }

    @isTest
    static void testRoundRobinMissingOrEmpty() {
        // Test when segment is Partners (which has no Round Robin State or rules set up)
        Account partnersAcc = new Account(
            Name = 'Partners Corp',
            Account_Segment__c = 'Partners',
            BillingState = 'NY',
            BillingCountry = 'US'
        );
        
        // Also create a Round Robin State with blank User IDs for Small Business
        Round_Robin_State__c emptyRRS = new Round_Robin_State__c(
            Business_Line__c = 'Small Business',
            User_Ids__c = '',
            Last_Index__c = -1
        );
        insert emptyRRS;
        
        Account smallBusAcc = new Account(
            Name = 'Small Bus Corp',
            Account_Segment__c = 'Small Business',
            BillingState = 'NY',
            BillingCountry = 'US'
        );

        // Also test account segment blank fallback
        Account blankSegmentAcc = new Account(
            Name = 'Blank Segment Corp',
            Account_Segment__c = ''
        );

        Test.startTest();
        insert partnersAcc;
        insert smallBusAcc;
        insert blankSegmentAcc;
        // Also test null list and empty list check
        TerritoryAssignmentService.assign(null, 'Insert');
        TerritoryAssignmentService.assign(new List<Account>(), 'Insert');
        Test.stopTest();

        List<Territory_Assignment_Log__c> logs = [
            SELECT Assignment_Method__c, Notes__c, Business_Line__c 
            FROM Territory_Assignment_Log__c 
            WHERE Account__c IN (:partnersAcc.Id, :smallBusAcc.Id)
        ];
        System.assertEquals(2, logs.size());
    }
}
