trigger AccountTerritoryTrigger on Account(
  before insert,
  before update,
  after insert,
  after update
) {
  TerritoryTriggerHandler.run();
}
