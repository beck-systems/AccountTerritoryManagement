public with sharing class TerritoryTriggerHandler {
    public static Boolean isFirstRun = true;

    public static void onAfterInsert(List<Account> newAccounts) {
        if (shouldBypass()) {
            return;
        }

        if (isFirstRun) {
            isFirstRun = false;
            List<Account> relevantAccounts = new List<Account>();
            for (Account acc : newAccounts) {
                if (String.isNotBlank(acc.Account_Segment__c)) {
                    relevantAccounts.add(acc);
                }
            }
            if (!relevantAccounts.isEmpty()) {
                TerritoryAssignmentService.assign(relevantAccounts, 'Insert');
            }
            isFirstRun = true;
        }
    }

    public static void onAfterUpdate(List<Account> newAccounts, Map<Id, Account> oldAccountsMap) {
        if (shouldBypass()) {
            return;
        }

        if (isFirstRun) {
            isFirstRun = false;
            List<Account> relevantAccounts = new List<Account>();
            for (Account acc : newAccounts) {
                Account oldAcc = oldAccountsMap.get(acc.Id);
                if (acc.Account_Segment__c != oldAcc.Account_Segment__c
                    || acc.BillingState != oldAcc.BillingState
                    || acc.BillingCountry != oldAcc.BillingCountry
                    || acc.ShippingState != oldAcc.ShippingState
                    || acc.ShippingCountry != oldAcc.ShippingCountry) {
                    relevantAccounts.add(acc);
                }
            }
            if (!relevantAccounts.isEmpty()) {
                TerritoryAssignmentService.assign(relevantAccounts, 'Update');
            }
            isFirstRun = true;
        }
    }

    private static Boolean shouldBypass() {
        return FeatureManagement.checkPermission('Territory_Management_Bypass');
    }
}
