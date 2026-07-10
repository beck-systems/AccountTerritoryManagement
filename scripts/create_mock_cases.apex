Id currentUserId = UserInfo.getUserId();
List<Case> casesToCreate = new List<Case>();

casesToCreate.add(new Case(
    Subject = '⚠️ SLA Alert: High Priority threat in core mainframe database',
    Description = 'Scylla energy signatures are spiking in sector 7. Database mainframe reports CPU usage at 98%. Immediate mitigation required.',
    Priority = 'High',
    Status = 'New',
    OwnerId = currentUserId
));

casesToCreate.add(new Case(
    Subject = '⚙️ Database Cooling Valve Malfunction',
    Description = 'Mainframe coolant level dropped by 15%. Warning status reported by telemetry nodes. Valve controls need to be recalibrated manually.',
    Priority = 'Medium',
    Status = 'New',
    OwnerId = currentUserId
));

casesToCreate.add(new Case(
    Subject = '🔧 Subsystem Telemetry Sync Calibration',
    Description = 'Subsystem telemetry feeds require a minor database index update to sync active reporting consoles. Non-blocking operation.',
    Priority = 'Low',
    Status = 'New',
    OwnerId = currentUserId
));

insert casesToCreate;
System.debug('Mock cases successfully deployed: ' + casesToCreate.size() + ' records.');
