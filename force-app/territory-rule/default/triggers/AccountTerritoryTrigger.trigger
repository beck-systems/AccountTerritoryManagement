trigger AccountTerritoryTrigger on Account (after insert, after update) {
    if (Trigger.isAfter) {
        if (Trigger.isInsert) {
            TerritoryTriggerHandler.onAfterInsert(Trigger.new);
        } else if (Trigger.isUpdate) {
            TerritoryTriggerHandler.onAfterUpdate(Trigger.new, Trigger.oldMap);
        }
    }
}
