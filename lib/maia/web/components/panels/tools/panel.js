/* Tools panel behavior. */
(() => {
    'use strict';

    const byId = (id) => document.getElementById(id);
    function currentContextScope() {
        const context = document.body?.dataset || {};
        if (context.maiaProfile) return 'profile';
        if (context.maiaSession) return 'session';
        if (context.maiaWorkspace) return 'workspace';
        if (context.maiaHome) return 'home';
        return 'session';
    }

    const api = (path, ...args) => {
        const scopedPath = typeof path === 'string' && path.startsWith('/api/tool/')
            ? path.replace(/([?&])scope=[^&]*/, `$1scope=${encodeURIComponent(currentContextScope())}`)
            : path;
        return window.maiaApi.request(scopedPath, ...args);
    };
    const jsonOptions = (body) => ({
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
    });
    let loaded = false;
    const selectedPatterns = new Set();
    const pendingListOperations = new Set();
    const completedListOperations = [];
    let finalizingListOperations = false;

    function syncSelectionActions() {
        const rows = [...byId('tool-pattern-list').children];
        const present = new Set(rows.map((row) => row.dataset.pattern));
        for (const pattern of selectedPatterns) if (!present.has(pattern)) selectedPatterns.delete(pattern);
        const selectedRows = rows.filter((row) => selectedPatterns.has(row.dataset.pattern));
        const selectAll = byId('tool-select-all');
        selectAll.checked = rows.length > 0 && selectedRows.length === rows.length;
        selectAll.indeterminate = selectedRows.length > 0 && selectedRows.length < rows.length;
        byId('tool-remove-selected').hidden = selectedRows.length === 0;
        byId('tool-enable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'true');
        byId('tool-disable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'false');
    }

    function beginListOperation(type, label, rows = [], count = 1) {
        const operation = { type, label, count, error: '', success: '' };
        pendingListOperations.add(operation);
        if (type === 'edit') {
            selectedPatterns.delete(label);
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
        const availableCount = operations.filter((operation) => operation.type === 'available')
            .reduce((total, operation) => total + operation.count, 0);
        if (removeCount > 1) setLoadingStatus(`Removing ${removeCount} entries...`);
        else if (removeCount === 1) setLoadingStatus(`Removing ${removing[0].label}.`);
        else if (editCount === 1) setLoadingStatus(`Updating ${editing[0].label}...`);
        else if (editCount > 1) setLoadingStatus(`Updating ${editCount} entries...`);
        else if (availableCount === 1) setLoadingStatus(`Updating ${operations.find((operation) => operation.type === 'available').label}...`);
        else if (availableCount > 1) setLoadingStatus(`Updating ${availableCount} entries...`);
    }

    async function finishListOperation(operation, error = null, success = '') {
        operation.error = error ? `${operation.label}: ${error.message || error}` : '';
        operation.success = success;
        pendingListOperations.delete(operation);
        completedListOperations.push(operation);
        if (pendingListOperations.size > 0) {
            syncPendingStatus();
            return;
        }
        finalizingListOperations = true;
        loaded = false;
        const refreshed = await loadTools();
        const results = completedListOperations.splice(0);
        finalizingListOperations = false;
        const errors = results.filter((result) => result.error).map((result) => result.error);
        if (errors.length) setStatus(`Unable to complete: ${errors.join('; ')}`, true);
        else if (refreshed) setStatus(results.at(-1)?.success || '');
    }

    function setStatus(message, isError = false) {
        window.maiaUi.setStatus('tools-status', message, { error: isError });
    }

    function setLoadingStatus(message) {
        window.maiaUi.setLoadingStatus('tools-status', message);
    }

    const panelMutationQueue = window.maiaPanelMutationQueue.create({ setLoadingStatus });
    function enqueuePanelAction(run, label, clearQueue = false) {
        return panelMutationQueue.enqueue(run, { label, clear: clearQueue });
    }
    window.maiaUi = { ...window.maiaUi };
    const originalBindBusyClick = window.maiaUi.bindBusyClick;
    window.maiaUi.bindBusyClick = function (button, handler, options = {}) {
        const { clearQueue = false, ...uiOptions } = options;
        return originalBindBusyClick.call(this, button,
            () => enqueuePanelAction(handler, uiOptions.busyText || button?.textContent || 'Updating tools', clearQueue),
            uiOptions);
    };

    function updateBatchStatus(action, total, completed) {
        setLoadingStatus(`${action} selected tool patterns: ${Math.max(0, total - completed)} remaining...`);
    }

    function optimisticallySetPattern(row, replacement) {
        const disabled = /^!\s+/.test(replacement);
        row.dataset.pattern = replacement;
        row.dataset.disabled = String(disabled);
        row.classList.toggle('is-inactive', disabled || row.dataset.commented === 'true');
        const label = row.querySelector('.item-label');
        if (label) label.textContent = replacement;
        const toggle = [...row.querySelectorAll('button')].find((button) =>
            button.title.startsWith('Enable ') || button.title.startsWith('Disable '));
        if (toggle) {
            toggle.textContent = disabled ? '▶' : '⏸';
            toggle.title = `${disabled ? 'Enable' : 'Disable'} ${replacement}`;
            toggle.textContent = String.fromCharCode(disabled ? 0x25B6 : 0x23F8);
            toggle.setAttribute('aria-label', toggle.title);
        }
    }

    function makeButton(label, title, handler) {
        const button = document.createElement('button');
        button.type = 'button';
        button.textContent = label;
        button.title = title;
        button.setAttribute('aria-label', title);
        button.className = 'small-action';
        button.addEventListener('click', () => {
            void enqueuePanelAction(handler, title).catch((error) => setStatus(error.message || String(error), true));
        });
        return button;
    }

    function renderPatterns(list, patterns, onRemove, onChange) {
        list.replaceChildren();
        for (const pattern of patterns) {
            const item = document.createElement('li');
            item.dataset.pattern = pattern;
            const checkbox = document.createElement('input');
            checkbox.type = 'checkbox';
            checkbox.className = 'item-selector';
            checkbox.checked = selectedPatterns.has(pattern);
            checkbox.setAttribute('aria-label', `Select ${pattern}`);
            checkbox.addEventListener('change', () => {
                if (checkbox.disabled) return;
                if (checkbox.checked) selectedPatterns.add(pattern);
                else selectedPatterns.delete(pattern);
                syncSelectionActions();
            });
            const commented = /^\s*#/.test(pattern);
            const disabled = !commented && /^!\s+/.test(pattern);
            item.dataset.disabled = String(disabled);
            item.dataset.commented = String(commented);
            item.classList.toggle('is-inactive', commented || disabled);
            const text = document.createElement('span');
            text.className = 'item-label';
            text.textContent = pattern;
            let editInput = null;
            const editButton = makeButton('\u270E', `Edit ${pattern}`, () => {
                if (editInput) {
                    editInput.remove();
                    editInput = null;
                    item.classList.remove('is-editing');
                    checkbox.hidden = false;
                    text.hidden = false;
                    editButton.textContent = '\u270E';
                    editButton.title = `Edit ${pattern}`;
                    editButton.setAttribute('aria-label', `Edit ${pattern}`);
                    removeButton.textContent = '\u00D7';
                    removeButton.title = `Remove ${pattern}`;
                    removeButton.setAttribute('aria-label', `Remove ${pattern}`);
                    return;
                }
                selectedPatterns.delete(pattern);
                checkbox.checked = false;
                checkbox.hidden = true;
                syncSelectionActions();
                editInput = document.createElement('input');
                editInput.type = 'text';
                editInput.className = 'item-edit-input';
                editInput.value = pattern;
                editInput.setAttribute('aria-label', `Edit ${pattern}`);
                editInput.addEventListener('keydown', (event) => {
                    if (event.key === 'Enter') { event.preventDefault(); removeButton.click(); }
                    if (event.key === 'Escape') { event.preventDefault(); editButton.click(); }
                });
                text.hidden = true;
                item.insertBefore(editInput, text);
                item.classList.add('is-editing');
                editButton.textContent = '\u21B6';
                editButton.title = `Cancel editing ${pattern}`;
                editButton.setAttribute('aria-label', `Cancel editing ${pattern}`);
                removeButton.textContent = '\u2713';
                removeButton.title = `Save ${pattern}`;
                removeButton.setAttribute('aria-label', `Save ${pattern}`);
                editInput.focus();
                editInput.select();
            });
            const removeButton = makeButton('\u00D7', `Remove ${pattern}`, () => {
                if (editInput) {
                    const replacement = editInput.value.trim();
                    if (!replacement) { editInput.focus(); return; }
                    if (replacement === pattern) { editButton.click(); return; }
                    return onChange(pattern, replacement, item);
                }
                return onRemove(pattern, item);
            });
            item.append(checkbox, text);
            if (!commented) {
                const toggleButton = makeButton(disabled ? '\u25B6' : '\u23F8',
                    disabled ? `Enable ${pattern}` : `Disable ${pattern}`,
                    () => onChange(pattern, disabled ? pattern.replace(/^!\s+/, '') : `! ${pattern}`, item));
                item.appendChild(toggleButton);
            }
            item.append(editButton, removeButton);
            list.appendChild(item);
        }
        syncSelectionActions();
    }

    async function requestTool(action, pattern = '', replacement = '') {
        if (action === 'change') {
            return api('/api/tool/context?scope=home', jsonOptions({ action, pattern, replacement }));
        }
        const options = pattern
            ? { method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: pattern }
            : { method: 'POST' };
        return api(`/api/tool/${action}?scope=home`, options);
    }

    async function updateTool(action, pattern = '', replacement = '') {
        try {
            await requestTool(action, pattern, replacement);
            loaded = false;
            await loadTools();
        } catch (error) {
            loaded = false;
            await loadTools();
            setStatus(error.message, true);
        }
    }

    async function removeTool(pattern, item) {
        item.remove();
        selectedPatterns.delete(pattern);
        syncSelectionActions();
        const operation = beginListOperation('remove', pattern);
        try {
            await requestTool('disable', pattern);
            await finishListOperation(operation, null, `Removed ${pattern}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    async function editTool(pattern, replacement, item) {
        const operation = beginListOperation('edit', pattern, [item]);
        try {
            await requestTool('change', pattern, replacement.trim());
            await finishListOperation(operation, null, `Updated ${pattern}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    async function removeSelectedTools() {
        const patterns = [...selectedPatterns];
        const rows = [...byId('tool-pattern-list').children];
        rows.filter((row) => selectedPatterns.has(row.dataset.pattern))
            .forEach((row) => row.remove());
        selectedPatterns.clear();
        syncSelectionActions();
        const operation = beginListOperation('remove', `${patterns.length} tool patterns`, [], patterns.length);
        for (let index = 0; index < patterns.length; index++) {
            const pattern = patterns[index];
            updateBatchStatus('Removing', patterns.length, index);
            try { await requestTool('disable', pattern); }
            catch (error) { operation.error += `${operation.error ? '; ' : ''}${pattern}: ${error.message || error}`; }
            updateBatchStatus('Removing', patterns.length, index + 1);
        }
        await finishListOperation(operation, operation.error ? new Error(operation.error) : null,
            `Removed ${patterns.length} pattern${patterns.length === 1 ? '' : 's'}.`);
    }

    async function changeSelectedTools(disabled) {
        const rows = [...byId('tool-pattern-list').children].filter((row) =>
            selectedPatterns.has(row.dataset.pattern) && row.dataset.commented !== 'true' &&
            (row.dataset.disabled === 'true') !== disabled);
        if (!rows.length) return;
        const patterns = rows.map((row) => row.dataset.pattern);
        const replacements = patterns.map((pattern) => disabled ? `! ${pattern}` : pattern.replace(/^!\s+/, ''));
        const operation = beginListOperation('edit', `${patterns.length} tool patterns`, rows, patterns.length);
        selectedPatterns.clear();
        rows.forEach((row, index) => optimisticallySetPattern(row, replacements[index]));
        syncSelectionActions();
        for (let index = 0; index < patterns.length; index++) {
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', patterns.length, index);
            try { await requestTool('change', patterns[index], replacements[index]); }
            catch (error) { operation.error += `${operation.error ? '; ' : ''}${patterns[index]}: ${error.message || error}`; }
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', patterns.length, index + 1);
        }
        await finishListOperation(operation, operation.error ? new Error(operation.error) : null,
            `${disabled ? 'Disabled' : 'Enabled'} ${patterns.length} tool pattern${patterns.length === 1 ? '' : 's'}.`);
    }

    async function addTool(pattern, availableRow = null) {
        const input = byId('tool-pattern');
        const value = (pattern || input.value).trim();
        if (!value) return;
        if (availableRow) {
            const operation = beginListOperation('available', value, [availableRow]);
            try {
                await requestTool('append', value);
                await finishListOperation(operation, null, `Allowed ${value}.`);
            } catch (error) { await finishListOperation(operation, error); }
        } else {
            await updateTool('append', value);
        }
        if (input) input.value = '';
    }

    async function loadTools() {
        if (pendingListOperations.size > 0 && !finalizingListOperations) return false;
        byId('tool-delete').hidden = true;
        setLoadingStatus('Loading tools…');
        try {
            const result = await api('/api/tool/context?scope=home');
            const scopeLabel = byId('tools-scope');
            scopeLabel.textContent = `Tool scope '${result.scope || 'home'}'`;
            const displayedScope = scopeLabel.textContent.match(/^Tool scope '(.+)'$/)?.[1] || '';
            byId('tool-delete').hidden = displayedScope !== currentContextScope();
            renderPatterns(byId('tool-pattern-list'), result.patterns || [], removeTool, editTool);
            const list = byId('available-tools-list');
            const heading = list.querySelector('.available-resource-heading');
            list.replaceChildren();
            if (heading) list.appendChild(heading);
            for (const tool of result.tools || []) {
                const item = document.createElement('li');
                const label = document.createElement('span');
                label.textContent = tool.description ? `${tool.name} — ${tool.description}` : tool.name;
                const effects = document.createElement('span');
                effects.textContent = (tool.effects || []).join(', ') || '—';
                const pattern = tool.effects?.length ? `${tool.name}:${tool.effects.join('+')}` : tool.name;
                const allowed = tool.allowed || (result.patterns || []).includes(pattern) || (result.patterns || []).includes(tool.name);
                const state = document.createElement('span');
                state.className = 'available-resource-state';
                state.append(allowed
                    ? Object.assign(document.createElement('span'), { textContent: 'Yes' })
                    : makeButton('No', `Allow ${tool.name}`, () => addTool(pattern, item)));
                const missingExecutables = Array.isArray(tool.execDependenciesMissing)
                    ? tool.execDependenciesMissing.filter((executable) => typeof executable === 'string' && executable)
                    : [];
                const missingTools = Array.isArray(tool.toolDependenciesMissing)
                    ? tool.toolDependenciesMissing.filter((dependency) => typeof dependency === 'string' && dependency)
                    : [];
                if (missingExecutables.length || missingTools.length) {
                    const reasons = [];
                    if (missingExecutables.length) {
                        reasons.push(`Missing executable${missingExecutables.length === 1 ? '' : 's'}: ${missingExecutables.join(', ')}`);
                    }
                    if (missingTools.length) {
                        reasons.push(`Unavailable tool dependenc${missingTools.length === 1 ? 'y' : 'ies'}: ${missingTools.join(', ')}`);
                    }
                    const explanationText = reasons.join('; ');
                    const warning = document.createElement('details');
                    warning.className = 'tool-dependency-warning';
                    const summary = document.createElement('summary');
                    summary.textContent = '\u26A0';
                    summary.title = `Unavailable: ${explanationText}`;
                    summary.setAttribute('aria-label', `Unavailable: ${explanationText}`);
                    const explanation = document.createElement('span');
                    explanation.textContent = explanationText;
                    warning.append(summary, explanation);
                    state.appendChild(warning);
                }
                const memory = Object.assign(document.createElement('span'), { textContent: '—' });
                item.append(label, effects, state, memory);
                list.appendChild(item);
            }
            if (list.children.length === (heading ? 1 : 0)) {
                const empty = document.createElement('li');
                empty.className = 'available-resource-empty';
                empty.textContent = 'No available tools.';
                list.appendChild(empty);
            }
            setStatus(result.patterns?.length ? '' : 'No tool patterns configured.');
            loaded = true;
            return true;
        } catch (error) { setStatus(error.message, true); return false; }
    }

    document.addEventListener('maia:panel-open', (event) => {
        if (event.detail?.id === 'tools' && !loaded) loadTools();
    });
    byId('tool-select-all')?.addEventListener('change', (event) => {
        for (const row of byId('tool-pattern-list').children) {
            const checkbox = row.querySelector('.item-selector');
            checkbox.checked = event.currentTarget.checked;
            if (checkbox.checked) selectedPatterns.add(row.dataset.pattern);
            else selectedPatterns.delete(row.dataset.pattern);
        }
        syncSelectionActions();
    });
    window.maiaUi.bindBusyClick(byId('tool-enable-selected'), () => changeSelectedTools(false), {
        busyText: 'Enabling selected tool patterns…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('tool-disable-selected'), () => changeSelectedTools(true), {
        busyText: 'Disabling selected tool patterns…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('tool-remove-selected'), removeSelectedTools, {
        busyText: 'Removing selected tool patterns…',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('tool-pattern-add'), () => addTool(), {
        busyText: 'Adding tool pattern\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    byId('tool-pattern')?.addEventListener('keydown', (event) => {
        if (event.key === 'Enter') { event.preventDefault(); void enqueuePanelAction(addTool, 'Adding tool pattern'); }
    });
    window.maiaUi.bindBusyClick(byId('tool-clear'), () => updateTool('clear'), {
        clearQueue: true,
        busyText: 'Clearing tool patterns\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('tool-delete'), () => updateTool('delete'), {
        clearQueue: true,
        busyText: 'Deleting tool patterns\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('tools-refresh'), async () => {
        await api('/api/tool/context?scope=home', jsonOptions({ action: 'refresh', scope: 'home' }));
        loaded = false;
        await loadTools();
    }, {
        busyText: 'Refreshing tools\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick = originalBindBusyClick;
})();
