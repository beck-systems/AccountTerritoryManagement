import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getDashboardData from '@salesforce/apex/CaseFlowController.getDashboardData';
import resolveCase from '@salesforce/apex/CaseFlowController.resolveCase';
import escalateCase from '@salesforce/apex/CaseFlowController.escalateCase';
import saveCaseReport from '@salesforce/apex/CaseFlowController.saveCaseReport';

export default class CaseFlowConsole extends LightningElement {
    @track openCases = [];
    @track resolvedToday = 0;
    @track highPriorityClosed = 0;
    @track selectedCase = null;
    @track reportText = '';
    @track streakCount = 0;
    @track isLoading = false;

    // Timer tracking
    timerInterval;

    // Gamification popup states
    @track xpAnimText = '';
    @track xpAnimActive = false;
    @track levelUpActive = false;
    previousLevel = 1;

    // Confetti canvas animation context
    canvas;
    ctx;
    confettiParticles = [];
    animationFrameId;

    connectedCallback() {
        this.fetchData();
        // Load streak count from session storage
        const savedStreak = sessionStorage.getItem('caseflow_streak');
        if (savedStreak) {
            this.streakCount = parseInt(savedStreak, 10);
        }
        
        // Start the real-time timer update loop (every second)
        this.timerInterval = setInterval(() => {
            this.updateTimers();
        }, 1000);
    }

    disconnectedCallback() {
        if (this.timerInterval) {
            clearInterval(this.timerInterval);
        }
        if (this.animationFrameId) {
            cancelAnimationFrame(this.animationFrameId);
        }
    }

    renderedCallback() {
        const fillEl = this.template.querySelector('.xp-progress-fill');
        if (fillEl) {
            fillEl.style.width = this.xpProgressPercent;
        }
    }

    // Process case results to establish timer limits and safe references
    processCases(cases) {
        const now = Date.now();
        return cases.map(c => {
            let targetMinutes = 30; // Medium default
            if (c.Priority === 'High') targetMinutes = 15;
            if (c.Priority === 'Low') targetMinutes = 60;
            
            let createdTime = new Date(c.CreatedDate).getTime();
            let targetTime;
            
            if (now - createdTime < 2 * 60 * 60 * 1000) {
                targetTime = createdTime + (targetMinutes * 60 * 1000);
            } else {
                const idHash = c.Id.charCodeAt(c.Id.length - 1) + c.Id.charCodeAt(c.Id.length - 2);
                const minsRemaining = (idHash % (targetMinutes - 2)) + 3; // e.g. 3 to 13 minutes
                targetTime = now + (minsRemaining * 60 * 1000);
            }
            
            // Check if there is an existing timer target to keep countdown steady on refresh
            const existing = this.openCases.find(o => o.Id === c.Id);
            
            return {
                ...c,
                targetTime: existing ? existing.targetTime : targetTime,
                isHigh: c.Priority === 'High',
                isMedium: c.Priority === 'Medium',
                isLow: c.Priority === 'Low',
                createdFormatted: new Date(c.CreatedDate).toLocaleString(),
                accountName: c.Account ? c.Account.Name : 'N/A',
                contactName: c.Contact ? c.Contact.Name : 'N/A',
                priorityBarClass: `case-priority-bar ${c.Priority}`,
                priorityPillClass: `case-priority-pill ${c.Priority}`,
                priorityDetailClass: `detail-val detail-priority ${c.Priority}`
            };
        });
    }

    fetchData() {
        this.isLoading = true;
        getDashboardData()
            .then(result => {
                this.openCases = this.processCases(result.openCases || []);
                this.resolvedToday = result.resolvedTodayCount || 0;
                this.highPriorityClosed = result.highPriorityClosedToday || 0;
                
                // Track levels to detect level ups
                const currentLevel = this.level;
                if (this.resolvedToday > 0 && currentLevel > this.previousLevel) {
                    this.triggerLevelUp();
                }
                this.previousLevel = currentLevel;

                // Sync selected case reference if still in the list
                if (this.selectedCase) {
                    const updatedSelected = this.openCases.find(c => c.Id === this.selectedCase.Id);
                    this.selectedCase = updatedSelected ? updatedSelected : null;
                }
                
                this.updateTimers();
                this.isLoading = false;
            })
            .catch(error => {
                this.isLoading = false;
                this.showToast('Error', 'Failed to retrieve cases: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    // Timer Update Loop
    updateTimers() {
        const now = Date.now();
        
        this.openCases = this.openCases.map(c => {
            const diff = c.targetTime - now;
            let timerText, isOverdue, timerClass;
            
            if (diff <= 0) {
                timerText = '00:00';
                isOverdue = true;
                timerClass = 'timer overdue pulsing';
            } else {
                const totalSecs = Math.floor(diff / 1000);
                const mins = Math.floor(totalSecs / 60);
                const secs = totalSecs % 60;
                const formattedMins = mins.toString().padStart(2, '0');
                const formattedSecs = secs.toString().padStart(2, '0');
                
                let isWarning = mins < 5;
                timerText = `${formattedMins}:${formattedSecs}`;
                isOverdue = false;
                timerClass = `timer ${isWarning ? 'warning pulsing' : 'normal'}`;
            }
            
            return {
                ...c,
                timerText: timerText,
                timerOverdue: isOverdue,
                timerClass: timerClass
            };
        });
        
        // Sync selected case timer details
        if (this.selectedCase) {
            const match = this.openCases.find(c => c.Id === this.selectedCase.Id);
            if (match) {
                this.selectedCase = match;
            }
        }
    }

    // Gamified Level System Calculations
    get totalXP() {
        return (this.resolvedToday * 100) + (this.highPriorityClosed * 50);
    }

    get level() {
        return Math.floor(this.totalXP / 300) + 1;
    }

    get currentLevelTitle() {
        const lvl = this.level;
        if (lvl === 1) return 'Queue Trainee';
        if (lvl === 2) return 'SLA Sentinel';
        if (lvl === 3) return 'Queue Crusader';
        if (lvl === 4) return 'Ticket Overlord';
        if (lvl === 5) return 'Incident Master';
        return 'Omnichannel Legend';
    }

    get xpInCurrentLevel() {
        return this.totalXP % 300;
    }

    get xpProgressPercent() {
        const percent = (this.xpInCurrentLevel / 300) * 100;
        return `${percent}%`;
    }

    get xpProgressStyle() {
        return `width: ${this.xpProgressPercent};`;
    }

    // Selection & Inputs
    handleSelectCase(event) {
        const caseId = event.currentTarget.dataset.id;
        this.selectedCase = this.openCases.find(c => c.Id === caseId);
        this.reportText = ''; // Reset report
    }

    handleReportChange(event) {
        this.reportText = event.target.value;
    }

    // Complete Mission Action
    handleCompleteMission() {
        if (!this.selectedCase) return;
        
        const caseId = this.selectedCase.Id;
        const wasWithinSLA = this.selectedCase.timerText !== '00:00' && !this.selectedCase.timerOverdue;
        
        this.isLoading = true;
        
        // Compute streak additions
        if (wasWithinSLA) {
            this.streakCount += 1;
            sessionStorage.setItem('caseflow_streak', this.streakCount.toString());
        } else {
            this.streakCount = 0;
            sessionStorage.setItem('caseflow_streak', '0');
        }

        resolveCase({ caseId: caseId })
            .then(result => {
                // Play animations before updating UI state fully
                const xpGain = this.selectedCase.Priority === 'High' ? 150 : 100;
                this.triggerXpPopup(`+${xpGain} XP`);
                this.triggerConfetti();
                
                // Refresh dashboard data
                this.openCases = this.processCases(result.openCases || []);
                this.resolvedToday = result.resolvedTodayCount || 0;
                this.highPriorityClosed = result.highPriorityClosedToday || 0;
                
                const currentLevel = this.level;
                if (currentLevel > this.previousLevel) {
                    this.triggerLevelUp();
                }
                this.previousLevel = currentLevel;

                this.selectedCase = null;
                this.reportText = '';
                this.isLoading = false;
                
                this.showToast('Mission Accomplished!', `Case successfully resolved. Streak: ${this.streakCount}`, 'success');
            })
            .catch(error => {
                this.isLoading = false;
                this.showToast('Error', 'Failed to resolve Case: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    // Request Reinforcements (Escalate)
    handleEscalate() {
        if (!this.selectedCase) return;
        
        this.isLoading = true;
        const caseId = this.selectedCase.Id;
        
        // Reset streak upon escalation
        this.streakCount = 0;
        sessionStorage.setItem('caseflow_streak', '0');

        escalateCase({ caseId: caseId })
            .then(result => {
                this.openCases = this.processCases(result.openCases || []);
                this.resolvedToday = result.resolvedTodayCount || 0;
                this.highPriorityClosed = result.highPriorityClosedToday || 0;
                
                this.selectedCase = null;
                this.reportText = '';
                this.isLoading = false;
                
                this.showToast('Reinforcements Summoned', 'Case escalated to standard support queue.', 'info');
            })
            .catch(error => {
                this.isLoading = false;
                this.showToast('Error', 'Failed to escalate Case: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    // Save Mission Report (Save comment updates)
    handleSaveReport() {
        if (!this.selectedCase || !this.reportText) return;
        
        this.isLoading = true;
        saveCaseReport({ caseId: this.selectedCase.Id, reportText: this.reportText })
            .then(result => {
                this.openCases = this.processCases(result.openCases || []);
                
                // Update description field locally on selectedCase to display immediately
                this.selectedCase.Description = (this.selectedCase.Description ? this.selectedCase.Description + '\n\n' : '') 
                    + `--- MISSION REPORT ---\n` + this.reportText;
                
                this.reportText = '';
                this.isLoading = false;
                this.showToast('Report Logged', 'Case log description successfully appended.', 'success');
            })
            .catch(error => {
                this.isLoading = false;
                this.showToast('Error', 'Failed to update case log: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    // XP Animation Trigger
    triggerXpPopup(text) {
        this.xpAnimText = text;
        this.xpAnimActive = true;
        
        // Hide after animation finishes
        setTimeout(() => {
            this.xpAnimActive = false;
        }, 1500);
    }

    // Level Up Screen Trigger
    triggerLevelUp() {
        this.levelUpActive = true;
    }

    closeLevelUpModal() {
        this.levelUpActive = false;
    }

    // Confetti Engine (Pure LWC Canvas Particle System)
    triggerConfetti() {
        const canvasEl = this.template.querySelector('.confetti-canvas');
        if (!canvasEl) return;
        
        this.canvas = canvasEl;
        this.ctx = this.canvas.getContext('2d');
        
        // Fit canvas to screen
        this.canvas.width = window.innerWidth;
        this.canvas.height = window.innerHeight;
        
        // Spawn particles
        this.confettiParticles = [];
        const colors = ['#00F5FF', '#10B981', '#F59E0B', '#EF4444', '#EC4899', '#8B5CF6'];
        
        for (let i = 0; i < 120; i++) {
            this.confettiParticles.push({
                x: window.innerWidth / 2,
                y: window.innerHeight + 10,
                radius: Math.random() * 6 + 4,
                color: colors[Math.floor(Math.random() * colors.length)],
                vx: Math.random() * 14 - 7,
                vy: -Math.random() * 12 - 12,
                gravity: 0.4,
                rotation: Math.random() * 360,
                rotationSpeed: Math.random() * 10 - 5,
                opacity: 1,
                decay: Math.random() * 0.015 + 0.005
            });
        }
        
        // Start animation loop
        if (this.animationFrameId) {
            cancelAnimationFrame(this.animationFrameId);
        }
        this.animateConfetti();
    }

    animateConfetti() {
        this.ctx.clearRect(0, 0, this.canvas.width, this.canvas.height);
        
        let activeParticles = 0;
        this.confettiParticles.forEach(p => {
            if (p.opacity > 0) {
                activeParticles++;
                
                // Apply physics
                p.vy += p.gravity;
                p.x += p.vx;
                p.y += p.vy;
                p.rotation += p.rotationSpeed;
                p.opacity -= p.decay;
                
                // Draw particle
                this.ctx.save();
                this.ctx.translate(p.x, p.y);
                this.ctx.rotate((p.rotation * Math.PI) / 180);
                this.ctx.globalAlpha = p.opacity;
                this.ctx.fillStyle = p.color;
                
                // Draw square / diamond
                this.ctx.fillRect(-p.radius, -p.radius, p.radius * 2, p.radius * 2);
                this.ctx.restore();
            }
        });
        
        if (activeParticles > 0) {
            this.animationFrameId = requestAnimationFrame(() => this.animateConfetti());
        } else {
            this.ctx.clearRect(0, 0, this.canvas.width, this.canvas.height);
        }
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
