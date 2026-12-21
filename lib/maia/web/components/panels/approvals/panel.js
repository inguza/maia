/* Approvals panel behavior. */
(() => {
    'use strict';

    const byId = (id) => document.getElementById(id);
    function currentContextScope() {
        const context = document.body?.dataset || {};
        // File tools resolve approvals from the active session and inherit from
        // its parent scopes. Prefer session when both session and profile are
        // present, so the panel reads/edits the same effective rule file.
        if (context.maiaSession) return 'session';
        if (context.maiaProfile) return 'profile';
        if (context.maiaWorkspace) return 'workspace';
        if (context.maiaHome) return 'home';
        return 'session';
    }

    let currentApprovalType = 'file';
    let queuedApprovalType = null;
    let approvalRefreshNeeded = false;
    let finalizingQueueRefresh = false;
    const approvalTypes = [
        { name: 'file', label: 'File', tab: 'approval-file-tab' },
        { name: 'exec', label: 'Exec', tab: 'approval-exec-tab' }
    ];
    const api = (path, ...args) => {
        if (typeof path === 'string' && path.startsWith('/api/approval/')) {
            const url = new URL(path, window.location.origin);
            url.searchParams.set('scope', currentContextScope());
            url.searchParams.set('type', queuedApprovalType || currentApprovalType);
            path = `${url.pathname}${url.search}`;
        }
        if (String(args[0]?.method || 'GET').toUpperCase() === 'POST') approvalRefreshNeeded = true;
        return window.maiaApi.request(path, ...args);
    };
    let loaded = false;
    let loadGeneration = 0;
    const selectedRules = new Set();
    const pendingListOperations = new Set();
    const completedListOperations = [];

    function syncSelectionActions() {
        const rows = [...byId('approval-rule-list').children];
        const present = new Set(rows.map((row) => row.dataset.rule));
        for (const rule of selectedRules) if (!present.has(rule)) selectedRules.delete(rule);
        const selectedRows = rows.filter((row) => selectedRules.has(row.dataset.rule));
        const selectAll = byId('approval-select-all');
        selectAll.checked = rows.length > 0 && selectedRows.length === rows.length;
        selectAll.indeterminate = selectedRows.length > 0 && selectedRows.length < rows.length;
        byId('approval-remove-selected').hidden = selectedRows.length === 0;
        byId('approval-enable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'true');
        byId('approval-disable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'false');
    }

    function setStatus(message, isError = false) {
        window.maiaUi.setStatus('approvals-status', message, { error: isError });
    }

    function setLoadingStatus(message) {
        window.maiaUi.setLoadingStatus('approvals-status', message);
    }

    const panelMutationQueue = window.maiaPanelMutationQueue.create({
        setLoadingStatus,
        onIdle: async () => {
            if (!approvalRefreshNeeded) return;
            approvalRefreshNeeded = false;
            finalizingQueueRefresh = true;
            loaded = false;
            const refreshed = await loadApprovals();
            finalizingQueueRefresh = false;
            const results = completedListOperations.splice(0);
            const errors = results.filter((result) => result.error).map((result) => result.error);
            if (errors.length) setStatus(`Unable to complete: ${errors.join('; ')}`, true);
            else if (refreshed && results.length) setStatus(results.at(-1).success || '');
        }
    });
    function enqueuePanelAction(run, label, clearQueue = false) {
        const typeAtEnqueue = currentApprovalType;
        return panelMutationQueue.enqueue(async () => {
            queuedApprovalType = typeAtEnqueue;
            try { return await run(); }
            finally { queuedApprovalType = null; }
        }, { label, clear: clearQueue });
    }
    window.maiaUi = { ...window.maiaUi };
    const originalBindBusyClick = window.maiaUi.bindBusyClick;
    window.maiaUi.bindBusyClick = function (button, handler, options = {}) {
        const { clearQueue = false, optimistic, ...uiOptions } = options;
        return originalBindBusyClick.call(this, button, (event) => {
            const prepared = typeof optimistic === 'function' ? optimistic(event) : undefined;
            return enqueuePanelAction(() => handler(prepared), uiOptions.busyText || button?.textContent || 'Updating approvals', clearQueue);
        }, uiOptions);
    };

    function updateBatchStatus(action, total, completed) {
        setLoadingStatus(`${action} selected approval rules: ${Math.max(0, total - completed)} remaining...`);
    }

    function optimisticallySetRule(row, replacement, profiles = []) {
        const disabled = /^!\s+/.test(replacement);
        const previousRule = row.dataset.rule;
        selectedRules.delete(previousRule);
        const checkbox = row.querySelector('.item-selector');
        if (checkbox) checkbox.checked = false;
        row.dataset.rule = replacement;
        row.dataset.disabled = String(disabled);
        row.classList.toggle('is-inactive', disabled || row.dataset.commented === 'true');
        const displayRule = displayApprovalRule(replacement, profiles);
        const label = row.querySelector('.item-label');
        if (label) label.textContent = displayRule;
        const toggle = [...row.querySelectorAll('button')].find((button) =>
            button.title.startsWith('Enable ') || button.title.startsWith('Disable '));
        if (toggle) {
            toggle.textContent = disabled ? '\u25B6' : '\u23F8';
            toggle.title = `${disabled ? 'Enable' : 'Disable'} ${displayRule}`;
            toggle.setAttribute('aria-label', toggle.title);
        }
        syncSelectionActions();
    }

    function optimisticallyRemoveRule(row, rule) {
        row.remove();
        selectedRules.delete(rule);
        syncSelectionActions();
    }

    function optimisticallyClearRules() {
        selectedRules.clear();
        byId('approval-rule-list').replaceChildren();
        syncSelectionActions();
    }

    function resizeApprovalInput() {
        const input = byId('approval-rule');
        if (!input) return;
        input.style.height = 'auto';
        const styles = window.getComputedStyle(input);
        const borders = (parseFloat(styles.borderTopWidth) || 0) + (parseFloat(styles.borderBottomWidth) || 0);
        input.style.height = `${input.scrollHeight + borders}px`;
    }

    function makeButton(label, title, handler, optimistic = null) {
        const button = document.createElement('button');
        button.type = 'button';
        button.textContent = label;
        button.title = title;
        button.setAttribute('aria-label', title);
        button.className = 'small-action';
        button.addEventListener('click', () => {
            if (typeof optimistic === 'function') optimistic();
            void enqueuePanelAction(handler, title).catch((error) => setStatus(error.message || String(error), true));
        });
        return button;
    }

    function beginListOperation(type, label, rows = [], count = 1) {
        const operation = { type, label, count, error: '', success: '' };
        pendingListOperations.add(operation);
        if (type === 'edit') {
            selectedRules.delete(label);
            syncSelectionActions();
        }
        for (const row of rows) {
            row.dataset.listOperationPending = 'true';
            row.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
        }
        syncPendingStatus();
        return operation;
    }

    function syncPendingStatus() {
        const operations = [...pendingListOperations];
        const removing = operations.filter((operation) => operation.type === 'remove');
        const editing = operations.filter((operation) => operation.type === 'edit');
        const removeCount = removing.reduce((total, operation) => total + operation.count, 0);
        const editCount = editing.reduce((total, operation) => total + operation.count, 0);
        const available = operations.filter((operation) => operation.type === 'available');
        if (removeCount > 1) setLoadingStatus(`Removing ${removeCount} entries...`);
        else if (removeCount === 1) setLoadingStatus(`Removing ${removing[0].label}.`);
        else if (editCount === 1) setLoadingStatus(`Updating ${editing[0].label}...`);
        else if (editCount > 1) setLoadingStatus(`Updating ${editCount} entries...`);
        else if (available.length === 1) setLoadingStatus(`Allowing ${available[0].label}...`);
        else if (available.length > 1) setLoadingStatus(`Allowing ${available.length} commands...`);
    }

    async function finishListOperation(operation, error = null, success = '') {
        operation.error = error ? `${operation.label}: ${error.message || error}` : '';
        operation.success = success;
        pendingListOperations.delete(operation);
        completedListOperations.push(operation);
        if (pendingListOperations.size > 0) syncPendingStatus();
    }

    function displayApprovalRule(rule, profiles) {
        if (!rule.endsWith(':exec')) return rule;
        const pattern = rule.slice(0, -':exec'.length);
        const isProfileGrant = profiles.some((profile) => {
            if (pattern === profile.name) return true;
            return pattern.endsWith('*') && pattern.indexOf('*') === pattern.length - 1 &&
                profile.name.startsWith(pattern.slice(0, -1));
        });
        return isProfileGrant ? pattern : rule;
    }

    function renderRules(rules, profiles = []) {
        const list = byId('approval-rule-list');
        list.replaceChildren();
        for (const rule of rules) {
            const commented = /^\s*#/.test(rule);
            const disabled = !commented && /^!\s+/.test(rule);
            const displayRule = displayApprovalRule(rule, profiles);
            const item = document.createElement('li');
            item.dataset.rule = rule;
            item.dataset.disabled = String(disabled);
            item.dataset.commented = String(commented);
            item.classList.toggle('is-inactive', commented || disabled);
            const checkbox = document.createElement('input');
            checkbox.type = 'checkbox';
            checkbox.className = 'item-selector';
            checkbox.checked = selectedRules.has(rule);
            checkbox.setAttribute('aria-label', `Select ${displayRule}`);
            checkbox.addEventListener('change', () => {
                if (checkbox.disabled) return;
                if (checkbox.checked) selectedRules.add(rule);
                else selectedRules.delete(rule);
                syncSelectionActions();
            });
            const text = document.createElement('span');
            text.className = 'item-label';
            text.textContent = displayRule;
            let editInput = null;
            let editButton;
            let removeButton;
            editButton = makeButton('\u270E', `Edit ${displayRule}`, () => {
                if (editInput) {
                    editInput.remove(); editInput = null;
                    item.classList.remove('is-editing');
                    checkbox.hidden = false; text.hidden = false;
                    editButton.textContent = '\u270E';
                    editButton.title = `Edit ${displayRule}`;
                    editButton.setAttribute('aria-label', `Edit ${displayRule}`);
                    removeButton.textContent = '\u00D7';
                    removeButton.title = `Remove ${displayRule}`;
                    removeButton.setAttribute('aria-label', `Remove ${displayRule}`);
                    return;
                }
                selectedRules.delete(rule);
                checkbox.checked = false; checkbox.hidden = true; syncSelectionActions();
                editInput = document.createElement('input');
                editInput.type = 'text'; editInput.className = 'item-edit-input'; editInput.value = displayRule;
                editInput.setAttribute('aria-label', `Edit ${displayRule}`);
                editInput.addEventListener('keydown', (event) => {
                    if (event.key === 'Enter') { event.preventDefault(); removeButton.click(); }
                    if (event.key === 'Escape') { event.preventDefault(); editButton.click(); }
                });
                text.hidden = true; item.insertBefore(editInput, text); item.classList.add('is-editing');
                editButton.textContent = '\u21B6';
                editButton.title = `Cancel editing ${displayRule}`;
                editButton.setAttribute('aria-label', `Cancel editing ${displayRule}`);
                removeButton.textContent = '\u2713';
                removeButton.title = `Save ${displayRule}`;
                removeButton.setAttribute('aria-label', `Save ${displayRule}`);
                editInput.focus(); editInput.select();
            });
            removeButton = makeButton('\u00D7', `Remove ${displayRule}`, () => {
                if (editInput) {
                    const replacement = editInput.value.trim();
                    if (!replacement) { editInput.focus(); return; }
                    if (replacement === displayRule) { editButton.click(); return; }
                    return editRule(rule, replacement, item);
                }
                return removeRule(rule, item);
            }, () => {
                if (!editInput) optimisticallyRemoveRule(item, rule);
                else {
                    const replacement = editInput.value.trim();
                    if (replacement && replacement !== displayRule) optimisticallySetRule(item, replacement, profiles);
                }
            });
            item.append(checkbox, text);
            if (!commented) {
                const replacement = disabled ? rule.replace(/^!\s+/, '') : `! ${rule}`;
                const toggleButton = makeButton(disabled ? '\u25B6' : '\u23F8',
                    disabled ? `Enable ${displayRule}` : `Disable ${displayRule}`,
                    () => editRule(rule, replacement, item),
                    () => optimisticallySetRule(item, replacement, profiles));
                item.appendChild(toggleButton);
            }
            item.append(editButton, removeButton);
            list.appendChild(item);
        }
        syncSelectionActions();
    }

    function renderCommandProfiles(profiles) {
        const section = byId('approval-commands');
        const list = byId('approval-command-list');
        section.hidden = currentApprovalType !== 'exec';
        const heading = list.querySelector('.available-resource-heading');
        list.replaceChildren();
        if (heading) list.appendChild(heading);
        if (section.hidden) return;

        if (!Array.isArray(profiles) || profiles.length === 0) {
            const empty = document.createElement('li');
            empty.textContent = 'No available commands.';
            list.appendChild(empty);
            return;
        }

        for (const profile of profiles) {
            const item = document.createElement('li');
            const name = document.createElement('span');
            name.className = 'available-resource-name';
            const unavailable = profile.available === false || profile.available === 'false';
            name.textContent = profile.name || '(unnamed)';
            const effect = document.createElement('span');
            effect.className = 'available-resource-effects';
            effect.textContent = profile.effect || '—';
            const state = document.createElement('span');
            state.className = 'available-resource-state';
            if (profile.allowed === true) {
                state.appendChild(Object.assign(document.createElement('span'), { textContent: 'Yes' }));
            } else {
                const approvalEntry = profile.effect && profile.effect !== '-'
                    ? `${profile.name}:${profile.effect}`
                    : profile.name;
                state.appendChild(makeButton('No', `Allow ${approvalEntry}`, async () => {
                    const operation = beginListOperation('available', approvalEntry, [item]);
                    try {
                        await api('/api/approval/append?scope=home', {
                            method: 'POST',
                            headers: { 'Content-Type': 'text/plain; charset=utf-8' },
                            body: approvalEntry
                        });
                        await finishListOperation(operation, null, `Allowed ${approvalEntry}.`);
                    } catch (error) {
                        await finishListOperation(operation, error);
                    }
                }, () => {
                    setLoadingStatus(`Allowing ${approvalEntry}...`);
                    state.setAttribute('aria-busy', 'true');
                    const yes = Object.assign(document.createElement('span'), { textContent: 'Yes' });
                    const spinner = document.createElement('span');
                    spinner.className = 'spinner';
                    spinner.setAttribute('role', 'status');
                    spinner.setAttribute('aria-label', `Allowing ${approvalEntry}`);
                    spinner.title = `Allowing ${approvalEntry}`;
                    state.replaceChildren(yes, spinner);
                }));
            }
            if (unavailable) {
                const warning = document.createElement('details');
                warning.className = 'tool-dependency-warning';
                const summary = document.createElement('summary');
                summary.textContent = '\u26A0';
                summary.title = 'Unavailable: command executable not found';
                summary.setAttribute('aria-label', `Unavailable: ${profile.name || 'command'}; command executable not found`);
                const explanation = document.createElement('span');
                explanation.textContent = 'Command executable not found';
                warning.append(summary, explanation);
                state.appendChild(warning);
            }
            item.append(name, effect, state);
            list.appendChild(item);
        }
    }

    async function updateApproval(action, rule = '', replacement = '') {
        const options = action === 'change'
            ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ rule, replacement }) }
            : rule
                ? { method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: rule }
                : { method: 'POST' };
        try {
            await api(`/api/approval/${action === 'change' ? 'change' : action}?scope=home`, options);
            loaded = false;
            await loadApprovals();
        } catch (error) {
            loaded = false;
            await loadApprovals();
            setStatus(error.message, true);
        }
    }

    async function editRule(rule, replacement, item) {
        const operation = beginListOperation('edit', rule, [item]);
        try {
            await api('/api/approval/change?scope=home', {
                method: 'POST', headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ rule, replacement: replacement.trim() })
            });
            await finishListOperation(operation, null, `Updated ${rule}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    async function removeRule(rule, item) {
        item.remove();
        selectedRules.delete(rule);
        syncSelectionActions();
        const operation = beginListOperation('remove', rule);
        try {
            await api('/api/approval/disable?scope=home', { method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: rule });
            await finishListOperation(operation, null, `Removed ${rule}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    function prepareSelectedRuleRemoval() {
        const rows = [...byId('approval-rule-list').children].filter((row) => selectedRules.has(row.dataset.rule));
        const rules = rows.map((row) => row.dataset.rule);
        if (!rules.length) return null;
        const operation = beginListOperation('remove', `${rules.length} rules`, [], rules.length);
        rows.forEach((row) => row.remove());
        selectedRules.clear();
        syncSelectionActions();
        return { rules, operation };
    }

    async function removeSelectedRules(batch = null) {
        batch = batch || prepareSelectedRuleRemoval();
        if (!batch) return;
        const { rules, operation } = batch;
        for (let index = 0; index < rules.length; index++) {
            const rule = rules[index];
            updateBatchStatus('Removing', rules.length, index);
            try {
                await api('/api/approval/disable?scope=home', { method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: rule });
            } catch (error) {
                operation.error = operation.error ? `${operation.error}; ${rule}: ${error.message || error}` : `${rule}: ${error.message || error}`;
            }
            updateBatchStatus('Removing', rules.length, index + 1);
        }
        const error = operation.error ? new Error(operation.error) : null;
        await finishListOperation(operation, error, `Removed ${rules.length} rule${rules.length === 1 ? '' : 's'}.`);
    }

    function prepareSelectedRuleChange(disabled) {
        const rows = [...byId('approval-rule-list').children].filter((row) =>
            selectedRules.has(row.dataset.rule) && row.dataset.commented !== 'true' &&
            (row.dataset.disabled === 'true') !== disabled);
        if (!rows.length) return null;
        const rules = rows.map((row) => row.dataset.rule);
        const replacements = rules.map((rule) => disabled ? `! ${rule}` : rule.replace(/^!\s+/, ''));
        const operation = beginListOperation('edit', `${rules.length} rules`, rows, rules.length);
        selectedRules.clear();
        rows.forEach((row, index) => optimisticallySetRule(row, replacements[index]));
        syncSelectionActions();
        return { rules, replacements, operation };
    }

    async function changeSelectedRules(disabled, batch = null) {
        batch = batch || prepareSelectedRuleChange(disabled);
        if (!batch) return;
        const { rules, replacements, operation } = batch;
        const failures = [];
        for (let index = 0; index < rules.length; index++) {
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', rules.length, index);
            try {
                await api('/api/approval/change?scope=home', {
                    method: 'POST', headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ rule: rules[index], replacement: replacements[index] })
                });
            } catch (error) { failures.push(`${rules[index]}: ${error.message || error}`); }
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', rules.length, index + 1);
        }
        await finishListOperation(operation, failures.length ? new Error(failures.join('; ')) : null,
            `${disabled ? 'Disabled' : 'Enabled'} ${rules.length} approval rule${rules.length === 1 ? '' : 's'}.`);
    }

    async function addRule() {
        const input = byId('approval-rule');
        const rules = input.value.split(/\r?\n/).map((rule) => rule.trim()).filter(Boolean);
        if (!rules.length) return;
        await api('/api/approval/append?scope=home', {
            method: 'POST',
            headers: { 'Content-Type': 'text/plain; charset=utf-8' },
            body: rules.join('\n')
        });
        input.value = '';
        resizeApprovalInput();
        loaded = false;
        await loadApprovals();
        setStatus(`Added ${rules.length} approval rule${rules.length === 1 ? '' : 's'}.`);
    }

    async function refreshApprovals() {
        await api('/api/approval/refresh', { method: 'POST' });
        loaded = false;
        return loadApprovals();
    }

    async function loadApprovals() {
        if (pendingListOperations.size > 0) return false;
        if (panelMutationQueue.isBusy() && !finalizingQueueRefresh) return false;
        const requestType = currentApprovalType;
        const generation = ++loadGeneration;
        setLoadingStatus('Loading approvals…');
        try {
            const result = await api('/api/approval/context?scope=home');
            if (generation !== loadGeneration || requestType !== currentApprovalType) return false;
            const effectiveScope = result.scope || 'default';
            const pageScope = result.targetScope || currentContextScope();
            const typeLabel = approvalTypes.find((type) => type.name === currentApprovalType)?.label || 'File';
            byId('approvals-scope').textContent = `${typeLabel} approval scope '${effectiveScope}'`;
            byId('approval-delete').hidden = effectiveScope !== pageScope;
            const rules = Array.isArray(result.rules) ? result.rules : [];
            renderCommandProfiles(result.commands);
            renderRules(rules, Array.isArray(result.commands) ? result.commands : []);
            setStatus(rules.length > 0 ? '' : 'No approval rules configured.');
            loaded = true;
            return true;
        } catch (error) {
            if (generation !== loadGeneration || requestType !== currentApprovalType) return false;
            setStatus(error.message || 'Unable to load approval rules.', true);
            return false;
        }
    }
    const approvalTabs = approvalTypes.map((type) => ({ ...type, button: byId(type.tab) }));
    function selectApprovalType(typeName, focus = false) {
        currentApprovalType = typeName;
        const active = approvalTabs.find((type) => type.name === typeName);
        for (const type of approvalTabs) {
            const selected = type.name === typeName;
            type.button.setAttribute('aria-selected', String(selected));
            type.button.tabIndex = selected ? 0 : -1;
        }
        byId('approval-content').setAttribute('aria-labelledby', active.tab);
        byId('approval-commands').hidden = typeName !== 'exec';
        const input = byId('approval-rule');
        if (typeName === 'file') input.placeholder = 'Rule, e.g. logs/*:append';
        else if (typeName === 'exec') input.placeholder = 'Execution rule, e.g. grep ...:exec';
        else input.placeholder = 'Execution definition, e.g. ...:define util-grep';
        selectedRules.clear();
        loaded = false;
        syncSelectionActions();
        if (focus) active.button.focus();
        void loadApprovals();
    }
    for (const [index, type] of approvalTabs.entries()) {
        type.button.addEventListener('click', () => {
            if (currentApprovalType !== type.name) selectApprovalType(type.name);
        });
        type.button.addEventListener('keydown', (event) => {
            let next = null;
            if (event.key === 'ArrowRight' || event.key === 'ArrowDown') next = (index + 1) % approvalTabs.length;
            if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') next = (index + approvalTabs.length - 1) % approvalTabs.length;
            if (event.key === 'Home') next = 0;
            if (event.key === 'End') next = approvalTabs.length - 1;
            if (next !== null) {
                event.preventDefault();
                selectApprovalType(approvalTabs[next].name, true);
            }
        });
    }
    document.addEventListener('maia:panel-open', (event) => {
        if (event.detail?.id === 'approvals') {
            requestAnimationFrame(resizeApprovalInput);
            if (!loaded) void loadApprovals();
        }
    });
    byId('approval-select-all')?.addEventListener('change', (event) => {
        for (const row of byId('approval-rule-list').children) {
            const checkbox = row.querySelector('.item-selector');
            checkbox.checked = event.currentTarget.checked;
            if (checkbox.checked) selectedRules.add(row.dataset.rule);
            else selectedRules.delete(row.dataset.rule);
        }
        syncSelectionActions();
    });
    window.maiaUi.bindBusyClick(byId('approval-enable-selected'), (batch) => changeSelectedRules(false, batch), {
        optimistic: () => prepareSelectedRuleChange(false),
        busyText: 'Enabling selected approval rules…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('approval-disable-selected'), (batch) => changeSelectedRules(true, batch), {
        optimistic: () => prepareSelectedRuleChange(true),
        busyText: 'Disabling selected approval rules…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('approval-remove-selected'), removeSelectedRules, {
        optimistic: prepareSelectedRuleRemoval,
        busyText: 'Removing selected approval rules…',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('approval-rule-add'), addRule, {
        busyText: 'Adding approval rules…',
        onError: (error) => setStatus(error.message, true)
    });
    byId('approval-rule')?.addEventListener('input', resizeApprovalInput);
    byId('approval-rule')?.addEventListener('keydown', (event) => {
        if (event.key === 'Enter' && (event.ctrlKey || event.metaKey)) {
            event.preventDefault();
            void enqueuePanelAction(addRule, 'Adding approval rules').catch((error) => setStatus(error.message, true));
        }
    });
    resizeApprovalInput();
    window.maiaUi.bindBusyClick(byId('approval-clear'), () => updateApproval('clear'), {
        clearQueue: true,
        optimistic: optimisticallyClearRules,
        busyText: 'Clearing approval rules…',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('approval-delete'), () => updateApproval('delete'), {
        clearQueue: true,
        optimistic: optimisticallyClearRules,
        busyText: 'Deleting approval rules…',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('approvals-refresh'), refreshApprovals, {
        busyText: 'Refreshing approvals…',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick = originalBindBusyClick;
})();
