public with sharing class TerritoryRuleController {

    @TestVisible private static Boolean forceException = false;

    public class ResultWrapper {
        @AuraEnabled public Boolean success {get; set;}
        @AuraEnabled public String message {get; set;}
        @AuraEnabled public Object data {get; set;}
        
        public ResultWrapper(Boolean success, String message, Object data) {
            this.success = success;
            this.message = message;
            this.data = data;
        }
    }

    @AuraEnabled(cacheable=false)
    public static ResultWrapper getRules(String businessLine, Boolean activeOnly) {
        try {
            if (forceException) { throw new IllegalArgumentException('Forced exception'); }
            String query = 'SELECT Id, Name, Business_Line__c, Country__c, State__c, Address_Type__c, Assigned_User_Id__c, Assigned_User_Name__c, Priority__c, Is_Active__c FROM Territory_Rule__c';
            List<String> conditions = new List<String>();
            
            if (String.isNotBlank(businessLine)) {
                conditions.add('Business_Line__c = :businessLine');
            }
            if (activeOnly == true) {
                conditions.add('Is_Active__c = true');
            }
            
            if (!conditions.isEmpty()) {
                query += ' WHERE ' + String.join(conditions, ' AND ');
            }
            query += ' ORDER BY Priority__c ASC';
            
            List<Territory_Rule__c> rules = Database.query(query);
            return new ResultWrapper(true, 'Rules retrieved successfully', rules);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled
    public static ResultWrapper saveRule(Territory_Rule__c rule) {
        try {
            if (String.isNotBlank(rule.Assigned_User_Id__c)) {
                User u = [SELECT Name FROM User WHERE Id = :rule.Assigned_User_Id__c LIMIT 1];
                rule.Assigned_User_Name__c = u.Name;
            }
            upsert rule;
            return new ResultWrapper(true, 'Rule saved successfully', rule);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled
    public static ResultWrapper deleteRule(Id ruleId) {
        try {
            Territory_Rule__c rule = [SELECT Id FROM Territory_Rule__c WHERE Id = :ruleId LIMIT 1];
            delete rule;
            return new ResultWrapper(true, 'Rule deleted successfully', null);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled(cacheable=false)
    public static ResultWrapper getRoundRobinStates() {
        try {
            if (forceException) { throw new IllegalArgumentException('Forced exception'); }
            List<Round_Robin_State__c> states = [
                SELECT Id, Business_Line__c, User_Ids__c, Last_Index__c 
                FROM Round_Robin_State__c 
                ORDER BY Business_Line__c ASC
            ];
            return new ResultWrapper(true, 'Round robin states retrieved successfully', states);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled
    public static ResultWrapper saveRoundRobinState(Round_Robin_State__c state) {
        try {
            if (state.Id != null) {
                Round_Robin_State__c oldState = [SELECT User_Ids__c FROM Round_Robin_State__c WHERE Id = :state.Id LIMIT 1];
                if (state.User_Ids__c != oldState.User_Ids__c) {
                    state.Last_Index__c = -1;
                }
            } else {
                state.Last_Index__c = -1;
            }
            upsert state;
            return new ResultWrapper(true, 'Round robin state saved successfully', state);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled
    public static ResultWrapper manualAssign(Id accountId, Id userId) {
        try {
            TerritoryAssignmentService.manualAssign(accountId, userId);
            return new ResultWrapper(true, 'Account manual reassignment completed successfully', null);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled(cacheable=false)
    public static ResultWrapper getAssignmentLog(Id accountId) {
        try {
            if (forceException) { throw new IllegalArgumentException('Forced exception'); }
            List<Territory_Assignment_Log__c> logs = [
                SELECT Id, Name, Account__c, Account__r.Name, Assigned_To__r.Name, Assignment_Method__c, 
                       Matched_Rule__c, Business_Line__c, Triggered_By__c, Notes__c, CreatedDate 
                FROM Territory_Assignment_Log__c 
                WHERE Account__c = :accountId 
                ORDER BY CreatedDate DESC 
                LIMIT 20
            ];
            return new ResultWrapper(true, 'Logs retrieved successfully', logs);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled(cacheable=true)
    public static ResultWrapper searchAccounts(String searchKey) {
        try {
            if (forceException) { throw new IllegalArgumentException('Forced exception'); }
            String key = '%' + searchKey + '%';
            List<Account> accounts = [
                SELECT Id, Name, Owner.Name, Account_Segment__c 
                FROM Account 
                WHERE Name LIKE :key 
                LIMIT 10
            ];
            return new ResultWrapper(true, 'Accounts found', accounts);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled(cacheable=false)
    public static ResultWrapper getUsersForBusinessLine(String businessLine) {
        try {
            if (forceException) { throw new IllegalArgumentException('Forced exception'); }
            List<Round_Robin_State__c> states = [
                SELECT User_Ids__c 
                FROM Round_Robin_State__c 
                WHERE Business_Line__c = :businessLine 
                LIMIT 1
            ];
            if (states.isEmpty() || String.isBlank(states[0].User_Ids__c)) {
                return new ResultWrapper(true, 'No users found in rotation', new List<User>());
            }
            List<String> userIds = new List<String>();
            for (String line : states[0].User_Ids__c.split('\n')) {
                String trimmed = line.trim();
                if (String.isNotBlank(trimmed)) {
                    userIds.add(trimmed);
                }
            }
            if (userIds.isEmpty()) {
                return new ResultWrapper(true, 'No users found in rotation', new List<User>());
            }
            List<User> users = [SELECT Id, Name FROM User WHERE Id IN :userIds AND IsActive = true];
            return new ResultWrapper(true, 'Users retrieved successfully', users);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }

    @AuraEnabled(cacheable=true)
    public static ResultWrapper getActiveUsers() {
        try {
            if (forceException) { throw new IllegalArgumentException('Forced exception'); }
            List<User> users = [
                SELECT Id, Name 
                FROM User 
                WHERE IsActive = true 
                ORDER BY Name ASC 
                LIMIT 200
            ];
            return new ResultWrapper(true, 'Users retrieved successfully', users);
        } catch (Exception e) {
            return new ResultWrapper(false, e.getMessage(), null);
        }
    }
}
