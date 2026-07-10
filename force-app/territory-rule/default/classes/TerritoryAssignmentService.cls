public with sharing class TerritoryAssignmentService {

    public static void assign(List<Account> accounts, String triggerType) {
        if (accounts == null || accounts.isEmpty()) {
            return;
        }

        // 1. Query all active rules ordered by Priority__c ascending
        List<Territory_Rule__c> rules = [
            SELECT Id, Name, Business_Line__c, Country__c, State__c, Address_Type__c, 
                   Assigned_User_Id__c, Assigned_User_Name__c, Priority__c 
            FROM Territory_Rule__c 
            WHERE Is_Active__c = true 
            ORDER BY Priority__c ASC
        ];

        // 2. Query all Round_Robin_State__c records
        Map<String, Round_Robin_State__c> rrStatesByBusinessLine = new Map<String, Round_Robin_State__c>();
        for (Round_Robin_State__c rrs : [
            SELECT Id, Business_Line__c, User_Ids__c, Last_Index__c 
            FROM Round_Robin_State__c
        ]) {
            if (String.isNotBlank(rrs.Business_Line__c)) {
                rrStatesByBusinessLine.put(rrs.Business_Line__c, rrs);
            }
        }

        List<Account> accountsToUpdate = new List<Account>();
        List<Territory_Assignment_Log__c> logsToInsert = new List<Territory_Assignment_Log__c>();
        Map<Id, Round_Robin_State__c> statesToUpdateMap = new Map<Id, Round_Robin_State__c>();

        for (Account acc : accounts) {
            String businessLine = acc.Account_Segment__c;
            if (String.isBlank(businessLine)) {
                continue;
            }

            Boolean ruleMatched = false;
            Territory_Rule__c matchedRule = null;

            for (Territory_Rule__c rule : rules) {
                if (rule.Business_Line__c != businessLine) {
                    continue;
                }

                Boolean checkBilling = rule.Address_Type__c == 'Billing' || rule.Address_Type__c == 'Either';
                Boolean checkShipping = rule.Address_Type__c == 'Shipping' || rule.Address_Type__c == 'Either';

                Boolean billingMatch = checkBilling 
                    && matchLocation(acc.BillingState, rule.State__c) 
                    && matchLocation(acc.BillingCountry, rule.Country__c);

                Boolean shippingMatch = checkShipping 
                    && matchLocation(acc.ShippingState, rule.State__c) 
                    && matchLocation(acc.ShippingCountry, rule.Country__c);

                if (billingMatch || shippingMatch) {
                    ruleMatched = true;
                    matchedRule = rule;
                    break;
                }
            }

            String assignedToId = null;
            String method = null;
            String matchedRuleName = null;
            String notes = '';

            if (ruleMatched && matchedRule != null) {
                assignedToId = matchedRule.Assigned_User_Id__c;
                method = 'Rule Match';
                matchedRuleName = matchedRule.Name;
                notes = 'Matched Rule: ' + matchedRule.Name + ' (Priority: ' + matchedRule.Priority__c + ')';
            } else {
                Round_Robin_State__c rrs = rrStatesByBusinessLine.get(businessLine);
                if (rrs != null && String.isNotBlank(rrs.User_Ids__c)) {
                    List<String> userIds = parseUserIds(rrs.User_Ids__c);
                    if (!userIds.isEmpty()) {
                        Round_Robin_State__c stateToModify = statesToUpdateMap.containsKey(rrs.Id) 
                            ? statesToUpdateMap.get(rrs.Id) 
                            : rrs;
                        
                        Integer lastIndex = (stateToModify.Last_Index__c != null) ? stateToModify.Last_Index__c.intValue() : -1;
                        Integer nextIndex = Math.mod(lastIndex + 1, userIds.size());
                        assignedToId = userIds[nextIndex];
                        method = 'Round Robin';
                        notes = 'No geographic rule matched. Assigned via Round Robin rotation at index ' + nextIndex;

                        stateToModify.Last_Index__c = nextIndex;
                        statesToUpdateMap.put(stateToModify.Id, stateToModify);
                    } else {
                        method = 'Round Robin';
                        notes = 'Failed Round Robin: User ID rotation list is empty for Business Line: ' + businessLine;
                    }
                } else {
                    method = 'Round Robin';
                    notes = 'Failed Round Robin: No Round Robin State record or User IDs configured for Business Line: ' + businessLine;
                }
            }

            if (assignedToId != null) {
                if (acc.OwnerId != assignedToId) {
                    Account accToUpdate = new Account(Id = acc.Id, OwnerId = assignedToId);
                    accountsToUpdate.add(accToUpdate);
                }

                Territory_Assignment_Log__c log = new Territory_Assignment_Log__c(
                    Account__c = acc.Id,
                    Assigned_To__c = assignedToId,
                    Assignment_Method__c = method,
                    Matched_Rule__c = matchedRuleName,
                    Business_Line__c = businessLine,
                    Triggered_By__c = triggerType,
                    Notes__c = notes
                );
                logsToInsert.add(log);
            } else {
                Territory_Assignment_Log__c log = new Territory_Assignment_Log__c(
                    Account__c = acc.Id,
                    Assignment_Method__c = method,
                    Matched_Rule__c = matchedRuleName,
                    Business_Line__c = businessLine,
                    Triggered_By__c = triggerType,
                    Notes__c = 'No owner was assigned. ' + notes
                );
                logsToInsert.add(log);
            }
        }

        if (!accountsToUpdate.isEmpty()) {
            update accountsToUpdate;
        }

        if (!logsToInsert.isEmpty()) {
            insert logsToInsert;
        }

        if (!statesToUpdateMap.isEmpty()) {
            try {
                Database.update(statesToUpdateMap.values(), false);
            } catch (Exception e) {
                System.debug('Failed to update Round Robin states: ' + e.getMessage());
            }
        }
    }

    @AuraEnabled
    public static void manualAssign(Id accountId, Id userId) {
        try {
            Account acc = [SELECT Id, Account_Segment__c, OwnerId FROM Account WHERE Id = :accountId LIMIT 1];
            acc.OwnerId = userId;
            update acc;

            Territory_Assignment_Log__c log = new Territory_Assignment_Log__c(
                Account__c = accountId,
                Assigned_To__c = userId,
                Assignment_Method__c = 'Manual',
                Business_Line__c = acc.Account_Segment__c,
                Triggered_By__c = 'Manual',
                Notes__c = 'Manually reassigned owner.'
            );
            insert log;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    private static Boolean matchLocation(String accVal, String ruleVal) {
        if (String.isBlank(ruleVal)) {
            return true;
        }
        if (String.isBlank(accVal)) {
            return false;
        }
        return accVal.trim().equalsIgnoreCase(ruleVal.trim());
    }

    private static List<String> parseUserIds(String userIdsText) {
        List<String> userIds = new List<String>();
        if (String.isNotBlank(userIdsText)) {
            for (String line : userIdsText.split('\n')) {
                String trimmed = line.trim();
                if (String.isNotBlank(trimmed)) {
                    userIds.add(trimmed);
                }
            }
        }
        return userIds;
    }
}
