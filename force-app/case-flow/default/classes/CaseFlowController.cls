public with sharing class CaseFlowController {
    
    public class DashboardWrapper {
        @AuraEnabled public List<Case> openCases {get; set;}
        @AuraEnabled public Integer resolvedTodayCount {get; set;}
        @AuraEnabled public Integer highPriorityClosedToday {get; set;}
    }
    
    @AuraEnabled(cacheable=false)
    public static DashboardWrapper getDashboardData() {
        DashboardWrapper data = new DashboardWrapper();
        Id currentUserId = UserInfo.getUserId();
        
        // Fetch open cases owned by current user
        data.openCases = [
            SELECT Id, CaseNumber, Subject, Description, Status, Priority, CreatedDate, 
                   Contact.Name, Account.Name
            FROM Case
            WHERE OwnerId = :currentUserId AND IsClosed = false
            ORDER BY Priority DESC, CreatedDate ASC
            LIMIT 50
        ];
        
        // Count cases closed today by this user
        data.resolvedTodayCount = [
            SELECT count()
            FROM Case
            WHERE OwnerId = :currentUserId AND IsClosed = true AND ClosedDate = TODAY
        ];
        
        data.highPriorityClosedToday = [
            SELECT count()
            FROM Case
            WHERE OwnerId = :currentUserId AND IsClosed = true AND ClosedDate = TODAY AND Priority = 'High'
        ];
        
        return data;
    }
    
    @AuraEnabled
    public static DashboardWrapper resolveCase(Id caseId) {
        Case c = new Case(Id = caseId, Status = 'Closed');
        update c;
        return getDashboardData();
    }
    
    @AuraEnabled
    public static DashboardWrapper escalateCase(Id caseId) {
        Case c = new Case(Id = caseId, Status = 'Escalated');
        update c;
        return getDashboardData();
    }
    
    @AuraEnabled
    public static DashboardWrapper saveCaseReport(Id caseId, String reportText) {
        Case c = [SELECT Id, Description FROM Case WHERE Id = :caseId LIMIT 1];
        String currentDesc = String.isNotBlank(c.Description) ? c.Description + '\n\n' : '';
        c.Description = currentDesc + '--- MISSION REPORT BY ' + UserInfo.getName() + ' (' + System.now() + ') ---\n' + reportText;
        update c;
        return getDashboardData();
    }
}
