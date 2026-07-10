import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

import getRules from '@salesforce/apex/TerritoryRuleController.getRules';
import saveRule from '@salesforce/apex/TerritoryRuleController.saveRule';
import deleteRule from '@salesforce/apex/TerritoryRuleController.deleteRule';
import getRoundRobinStates from '@salesforce/apex/TerritoryRuleController.getRoundRobinStates';
import saveRoundRobinState from '@salesforce/apex/TerritoryRuleController.saveRoundRobinState';
import manualAssign from '@salesforce/apex/TerritoryRuleController.manualAssign';
import getAssignmentLog from '@salesforce/apex/TerritoryRuleController.getAssignmentLog';
import searchAccounts from '@salesforce/apex/TerritoryRuleController.searchAccounts';
import getUsersForBusinessLine from '@salesforce/apex/TerritoryRuleController.getUsersForBusinessLine';
import getActiveUsers from '@salesforce/apex/TerritoryRuleController.getActiveUsers';

const RULE_COLUMNS = [
    { label: 'Priority', fieldName: 'Priority__c', type: 'number', sortable: true, cellAttributes: { alignment: 'left' } },
    { label: 'Business Line', fieldName: 'Business_Line__c', type: 'text' },
    { label: 'Address Type', fieldName: 'Address_Type__c', type: 'text' },
    { label: 'Country', fieldName: 'Country__c', type: 'text' },
    { label: 'State', fieldName: 'State__c', type: 'text' },
    { label: 'Assigned User', fieldName: 'Assigned_User_Name__c', type: 'text' },
    { label: 'Active', fieldName: 'Is_Active__c', type: 'boolean' },
    {
        type: 'action',
        typeAttributes: {
            rowActions: [
                { label: 'Edit', name: 'edit' },
                { label: 'Delete', name: 'delete' }
            ]
        }
    }
];

const LOG_COLUMNS = [
    { label: 'Date', fieldName: 'CreatedDate', type: 'date', typeAttributes: { year: 'numeric', month: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit' } },
    { label: 'Assigned To', fieldName: 'AssignedToName', type: 'text' },
    { label: 'Method', fieldName: 'Assignment_Method__c', type: 'text' },
    { label: 'Matched Rule', fieldName: 'Matched_Rule__c', type: 'text' },
    { label: 'Business Line', fieldName: 'Business_Line__c', type: 'text' },
    { label: 'Triggered By', fieldName: 'Triggered_By__c', type: 'text' },
    { label: 'Notes', fieldName: 'Notes__c', type: 'text', wrapText: true }
];

export default class TerritoryRuleManager extends LightningElement {
    @track activeTab = 'rules';

    // Rules Tab States
    @track rules = [];
    @track filteredRules = [];
    @track ruleColumns = RULE_COLUMNS;
    @track isRuleModalOpen = false;
    @track currentRule = {};
    @track filterBusinessLine = '';
    @track filterActiveOnly = false;
    @track ruleModalTitle = 'New Territory Rule';
    @track sortedBy = 'Priority__c';
    @track sortedDirection = 'asc';

    // Round Robin Tab States
    @track rrStates = [];
    @track isRRModalOpen = false;
    @track currentRRState = {};

    // Manual Reassignment Tab States
    @track searchTerm = '';
    @track foundAccounts = [];
    @track selectedAccount = null;
    @track userOptions = [];
    @track selectedUserId = '';
    @track recentLogs = [];
    @track isAccountSelected = false;
    @track logColumns = LOG_COLUMNS;

    @track isLoading = false;
    @track activeUserOptions = [];

    get businessLineOptions() {
        return [
            { label: 'All Business Lines', value: '' },
            { label: 'Commercial', value: 'Commercial' },
            { label: 'Small Business', value: 'Small Business' },
            { label: 'Partners', value: 'Partners' }
        ];
    }

    get modalBusinessLineOptions() {
        return [
            { label: 'Commercial', value: 'Commercial' },
            { label: 'Small Business', value: 'Small Business' },
            { label: 'Partners', value: 'Partners' }
        ];
    }

    get addressTypeOptions() {
        return [
            { label: 'Billing', value: 'Billing' },
            { label: 'Shipping', value: 'Shipping' },
            { label: 'Either', value: 'Either' }
        ];
    }

    connectedCallback() {
        this.loadRules();
        this.loadRRStates();
        this.loadActiveUsers();
    }

    handleTabSelect(event) {
        this.activeTab = event.target.value;
    }

    // Rules Logic
    loadRules() {
        this.isLoading = true;
        getRules({ businessLine: '', activeOnly: false })
            .then(result => {
                if (result.success) {
                    this.rules = result.data;
                    this.applyFiltersAndSort();
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    loadActiveUsers() {
        getActiveUsers()
            .then(result => {
                if (result.success) {
                    this.activeUserOptions = result.data.map(u => {
                        return { label: u.Name, value: u.Id };
                    });
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            });
    }

    applyFiltersAndSort() {
        let tempRules = [...this.rules];

        if (this.filterBusinessLine) {
            tempRules = tempRules.filter(r => r.Business_Line__c === this.filterBusinessLine);
        }
        if (this.filterActiveOnly) {
            tempRules = tempRules.filter(r => r.Is_Active__c === true);
        }

        const key = this.sortedBy;
        const reverse = this.sortedDirection === 'asc' ? 1 : -1;
        tempRules.sort((a, b) => {
            const valA = a[key] !== undefined ? a[key] : 0;
            const valB = b[key] !== undefined ? b[key] : 0;
            return valA > valB ? 1 * reverse : valA < valB ? -1 * reverse : 0;
        });

        this.filteredRules = tempRules;
    }

    handleFilterBusinessLine(event) {
        this.filterBusinessLine = event.detail.value;
        this.applyFiltersAndSort();
    }

    handleFilterActiveOnly(event) {
        this.filterActiveOnly = event.target.checked;
        this.applyFiltersAndSort();
    }

    handleSort(event) {
        this.sortedBy = event.detail.fieldName;
        this.sortedDirection = event.detail.sortDirection;
        this.applyFiltersAndSort();
    }

    handleRowAction(event) {
        const actionName = event.detail.action.name;
        const row = event.detail.row;
        if (actionName === 'edit') {
            this.openEditRuleModal(row);
        } else if (actionName === 'delete') {
            this.deleteRuleRecord(row.Id);
        }
    }

    openNewRuleModal() {
        this.ruleModalTitle = 'New Territory Rule';
        let maxPriority = 0;
        if (this.rules.length > 0) {
            maxPriority = Math.max(...this.rules.map(r => r.Priority__c || 0));
        }
        this.currentRule = {
            Business_Line__c: 'Commercial',
            Address_Type__c: 'Either',
            Priority__c: maxPriority + 10,
            Is_Active__c: true,
            Country__c: '',
            State__c: '',
            Assigned_User_Id__c: '',
            Assigned_User_Name__c: ''
        };
        this.isRuleModalOpen = true;
    }

    openEditRuleModal(row) {
        this.ruleModalTitle = 'Edit Territory Rule';
        this.currentRule = { ...row };
        this.isRuleModalOpen = true;
    }

    closeRuleModal() {
        this.isRuleModalOpen = false;
    }

    handleRuleFieldChange(event) {
        const fieldName = event.target.name;
        let value = event.target.type === 'checkbox' ? event.target.checked : event.target.value;
        this.currentRule[fieldName] = value;
    }

    handleUserChange(event) {
        this.currentRule.Assigned_User_Id__c = event.detail.value;
    }

    saveRuleRecord() {
        if (!this.currentRule.Assigned_User_Id__c) {
            this.showToast('Validation Error', 'Please assign a User to this rule.', 'warning');
            return;
        }

        this.isLoading = true;
        saveRule({ rule: this.currentRule })
            .then(result => {
                if (result.success) {
                    this.showToast('Success', 'Rule saved successfully.', 'success');
                    this.isRuleModalOpen = false;
                    this.loadRules();
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    deleteRuleRecord(ruleId) {
        if (confirm('Are you sure you want to delete this rule?')) {
            this.isLoading = true;
            deleteRule({ ruleId: ruleId })
                .then(result => {
                    if (result.success) {
                        this.showToast('Success', 'Rule deleted successfully.', 'success');
                        this.loadRules();
                    } else {
                        this.showToast('Error', result.message, 'error');
                    }
                })
                .catch(error => {
                    this.showToast('Error', error.body?.message || error.message, 'error');
                })
                .finally(() => {
                    this.isLoading = false;
                });
        }
    }

    // Round Robin Logic
    loadRRStates() {
        this.isLoading = true;
        getRoundRobinStates()
            .then(result => {
                if (result.success) {
                    this.rrStates = result.data;
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    openEditRRModal(event) {
        const index = event.currentTarget.dataset.index;
        this.currentRRState = { ...this.rrStates[index] };
        this.isRRModalOpen = true;
    }

    closeRRModal() {
        this.isRRModalOpen = false;
    }

    handleRRFieldChange(event) {
        const fieldName = event.target.name;
        this.currentRRState[fieldName] = event.target.value;
    }

    saveRRState() {
        this.isLoading = true;
        saveRoundRobinState({ state: this.currentRRState })
            .then(result => {
                if (result.success) {
                    this.showToast('Success', 'Round Robin settings updated.', 'success');
                    this.isRRModalOpen = false;
                    this.loadRRStates();
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    resetRRCounter(event) {
        const index = event.currentTarget.dataset.index;
        const stateToReset = { ...this.rrStates[index], Last_Index__c: -1 };
        
        this.isLoading = true;
        saveRoundRobinState({ state: stateToReset })
            .then(result => {
                if (result.success) {
                    this.showToast('Success', 'Counter reset successfully.', 'success');
                    this.loadRRStates();
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    // Manual Reassignment & Search Logic
    handleAccountSearchChange(event) {
        this.searchTerm = event.target.value;
    }

    handleSearch() {
        if (!this.searchTerm) {
            this.foundAccounts = [];
            return;
        }
        this.isLoading = true;
        searchAccounts({ searchKey: this.searchTerm })
            .then(result => {
                if (result.success) {
                    this.foundAccounts = result.data;
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    selectAccountRecord(event) {
        const accId = event.currentTarget.dataset.id;
        const acc = this.foundAccounts.find(a => a.Id === accId);
        if (acc) {
            this.selectedAccount = acc;
            this.isAccountSelected = true;
            this.selectedUserId = '';
            this.userOptions = [];
            this.foundAccounts = [];
            this.searchTerm = '';
            this.loadUserOptions(acc.Account_Segment__c);
            this.loadAssignmentLogs(acc.Id);
        }
    }

    loadUserOptions(businessLine) {
        getUsersForBusinessLine({ businessLine: businessLine })
            .then(result => {
                if (result.success) {
                    this.userOptions = result.data.map(u => {
                        return { label: u.Name, value: u.Id };
                    });
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            });
    }

    loadAssignmentLogs(accountId) {
        getAssignmentLog({ accountId: accountId })
            .then(result => {
                if (result.success) {
                    this.recentLogs = result.data.map(l => {
                        return {
                            ...l,
                            AssignedToName: l.Assigned_To__r ? l.Assigned_To__r.Name : 'N/A'
                        };
                    });
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            });
    }

    handleUserDropdownChange(event) {
        this.selectedUserId = event.detail.value;
    }

    reassignAccountOwner() {
        if (!this.selectedUserId) {
            this.showToast('Validation Error', 'Please select a new owner from the pool.', 'warning');
            return;
        }

        this.isLoading = true;
        manualAssign({ accountId: this.selectedAccount.Id, userId: this.selectedUserId })
            .then(result => {
                if (result.success) {
                    this.showToast('Success', 'Account reassigned successfully.', 'success');
                    const selectedUser = this.userOptions.find(o => o.value === this.selectedUserId);
                    this.selectedAccount.Owner = { Name: selectedUser.label };
                    this.selectedUserId = '';
                    this.loadAssignmentLogs(this.selectedAccount.Id);
                } else {
                    this.showToast('Error', result.message, 'error');
                }
            })
            .catch(error => {
                this.showToast('Error', error.body?.message || error.message, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    clearSelectedAccount() {
        this.selectedAccount = null;
        this.isAccountSelected = false;
        this.recentLogs = [];
        this.userOptions = [];
    }

    showToast(title, message, variant) {
        this.dispatchEvent(
            new ShowToastEvent({
                title: title,
                message: message,
                variant: variant
            })
        );
    }
}
