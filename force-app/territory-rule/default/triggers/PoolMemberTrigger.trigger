trigger PoolMemberTrigger on Pool_Member__c(before insert) {
  TerritoryPoolAllocator.seedNewMembers(Trigger.new);
}
