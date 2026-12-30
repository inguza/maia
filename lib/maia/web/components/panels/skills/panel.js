/* Skills panel behavior. */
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

    let mutationRefreshNeeded = false;
    const api = (path, ...args) => {
        const options = args[0] || { cache: 'no-store' };
        if (String(options.method || 'GET').toUpperCase() === 'POST') mutationRefreshNeeded = true;
        return window.maiaApi.request(path, ...(args.length ? args : [options]));
    };
    const contextUrl = (scope) => `/api/skill/context?scope=${encodeURIComponent(scope)}`;
    const jsonOptions = (body) => ({
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
    });
    let loaded = false;
    let allowedScope = currentContextScope();
    let allowedSourceScope = 'default';
    let memoryScope = 'default';
    let memoryTargetScope = currentContextScope();
    const selectedPatterns = new Set();
    const selectedMemoryPatterns = new Set();
    const pendingListOperations = new Set();
    const completedListOperations = [];
    let finalizingListOperations = false;

    function globMatches(pattern, value) {
        let p = 0, v = 0, star = -1, match = 0;
        while (v < value.length) {
            if (pattern[p] === '?' || pattern[p] === value[v]) { p++; v++; }
            else if (pattern[p] === '*') { star = p++; match = v; }
            else if (star >= 0) { p = star + 1; v = ++match; }
            else return false;
        }
        while (pattern[p] === '*') p++;
        return p === pattern.length;
    }
    function matchingRows(type, targetDisabled = null) {
        const input = byId(type === 'memory' ? 'skill-memory-pattern' : 'skill-pattern');
        const query = input.value.trim().replace(/^!\s+/, '');
        if (!query) return [];
        const list = byId(type === 'memory' ? 'skill-memory-patterns' : 'skill-pattern-list');
        return [...list.children].filter((row) => row.dataset.pattern !== undefined && row.dataset.commented !== 'true' &&
            (targetDisabled === null || (row.dataset.disabled === 'true') === targetDisabled) &&
            globMatches(query, row.dataset.pattern.replace(/^!\s+/, '')));
    }
    function syncInputActions(type) {
        const prefix = type === 'memory' ? 'skill-memory' : 'skill';
        byId(`${prefix}-enable-input`).hidden = matchingRows(type, true).length === 0;
        byId(`${prefix}-disable-input`).hidden = matchingRows(type, false).length === 0;
        byId(`${prefix}-remove-input`).hidden = matchingRows(type).length === 0;
    }
    function prepareInputMatches(type, action) {
        const rows = matchingRows(type, action === 'enable' ? true : action === 'disable' ? false : null);
        if (!rows.length) return null;
        const patterns = rows.map((row) => row.dataset.pattern);
        const replacements = patterns.map((pattern) => action === 'enable' ? pattern.replace(/^!\s+/, '') : `! ${pattern}`);
        const operation = beginListOperation(action === 'remove' ? 'remove' : 'edit', `${patterns.length} ${type} patterns`, rows, patterns.length);
        rows.forEach((row, index) => action === 'remove' ? row.remove() : optimisticallySetPattern(row, replacements[index]));
        syncInputActions(type);
        return { patterns, replacements, operation };
    }
    async function updateInputMatches(type, action, batch = null) {
        batch = batch || prepareInputMatches(type, action);
        if (!batch) return;
        const { patterns, replacements, operation } = batch;
        const failures = [];
        for (let index = 0; index < patterns.length; index++) {
            try {
                await requestSkill(action === 'remove' ? (type === 'memory' ? 'forget' : 'disable') : 'change',
                    patterns[index], action === 'remove' ? '' : replacements[index], type);
            } catch (error) { failures.push(`${patterns[index]}: ${error.message || error}`); }
        }
        await finishListOperation(operation, failures.length ? new Error(failures.join('; ')) : null,
            `${action === 'remove' ? 'Removed' : action === 'enable' ? 'Enabled' : 'Disabled'} ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}.`);
    }

    function syncSelectionActions() {
        const rows = [...byId('skill-pattern-list').children];
        const present = new Set(rows.map((row) => row.dataset.pattern));
        for (const pattern of selectedPatterns) if (!present.has(pattern)) selectedPatterns.delete(pattern);
        const selectedRows = rows.filter((row) => selectedPatterns.has(row.dataset.pattern));
        const selectAll = byId('skill-select-all');
        selectAll.checked = rows.length > 0 && selectedRows.length === rows.length;
        selectAll.indeterminate = selectedRows.length > 0 && selectedRows.length < rows.length;
        byId('skill-remove-selected').hidden = selectedRows.length === 0;
        byId('skill-enable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'true');
        byId('skill-disable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'false');
    }

    function beginListOperation(type, label, rows = [], count = 1) {
        const operation = { type, label, count, error: '', success: '' };
        pendingListOperations.add(operation);
        if (type === 'edit') {
            selectedPatterns.delete(label);
            syncSelectionActions();
        }
        for (const row of rows) row.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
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
        if (pendingListOperations.size > 0) syncPendingStatus();
    }

    function setStatus(message, isError = false) {
        window.maiaUi.setStatus('skills-status', message, { error: isError });
    }

    function setLoadingStatus(message) {
        window.maiaUi.setLoadingStatus('skills-status', message);
    }

    const panelMutationQueue = window.maiaPanelMutationQueue.create({
        setLoadingStatus,
        onIdle: async () => {
            if (!mutationRefreshNeeded) return;
            mutationRefreshNeeded = false;
            finalizingListOperations = true;
            loaded = false;
            const refreshed = await loadSkills();
            finalizingListOperations = false;
            const results = completedListOperations.splice(0);
            const errors = results.filter((result) => result.error).map((result) => result.error);
            if (errors.length) setStatus(`Unable to complete: ${errors.join('; ')}`, true);
            else if (refreshed && results.length) setStatus(results.at(-1).success || '');
        }
    });
    function enqueuePanelAction(run, label, clearQueue = false) {
        return panelMutationQueue.enqueue(async () => {
            try { return await run(); }
            catch (error) {
                completedListOperations.push({ error: error.message || String(error), success: '' });
                throw error;
            }
        }, { label, clear: clearQueue });
    }
    window.maiaUi = { ...window.maiaUi };
    const originalBindBusyClick = window.maiaUi.bindBusyClick;
    window.maiaUi.bindBusyClick = function (button, handler, options = {}) {
        const { clearQueue = false, optimistic, ...uiOptions } = options;
        return originalBindBusyClick.call(this, button,
            () => {
                const prepared = typeof optimistic === 'function' ? optimistic() : undefined;
                return enqueuePanelAction(() => handler(prepared), uiOptions.busyText || button?.textContent || 'Updating skills', clearQueue);
            }, uiOptions);
    };

    function updateBatchStatus(action, type, total, completed) {
        setLoadingStatus(`${action} selected ${type} patterns: ${Math.max(0, total - completed)} remaining...`);
    }

    function optimisticallySetPattern(row, replacement) {
        const disabled = /^!\s+/.test(replacement);
        row.dataset.pattern = replacement;
        row.dataset.disabled = String(disabled);
        row.classList.toggle('is-inactive', disabled || row.dataset.commented === 'true');
        const label = row.querySelector('.item-label');
        if (label) label.textContent = replacement;
        const toggle = row.querySelector('.item-state-toggle');
        if (toggle) {
            toggle.textContent = disabled ? '\u25B6' : '\u23F8';
            toggle.title = `${disabled ? 'Enable' : 'Disable'} ${replacement}`;
            toggle.setAttribute('aria-label', toggle.title);
        }
    }

    function syncMemorySelectionActions() {
        const rows = [...byId('skill-memory-patterns').children].filter((row) => row.dataset.pattern !== undefined);
        const present = new Set(rows.map((row) => row.dataset.pattern));
        for (const pattern of selectedMemoryPatterns) if (!present.has(pattern)) selectedMemoryPatterns.delete(pattern);
        const selectedRows = rows.filter((row) => selectedMemoryPatterns.has(row.dataset.pattern));
        const selectAll = byId('skill-memory-select-all');
        selectAll.checked = rows.length > 0 && selectedRows.length === rows.length;
        selectAll.indeterminate = selectedRows.length > 0 && selectedRows.length < rows.length;
        byId('skill-memory-remove-selected').hidden = selectedRows.length === 0;
        byId('skill-memory-enable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'true');
        byId('skill-memory-disable-selected').hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'false');
    }

    function renderMemoryPatterns(patterns) {
        const list = byId('skill-memory-patterns');
        list.replaceChildren();
        if (patterns.length === 0) {
            const empty = document.createElement('li');
            empty.className = 'muted';
            empty.textContent = 'No skills explicitly loaded.';
            list.appendChild(empty);
            syncMemorySelectionActions();
            return;
        }
        for (const pattern of patterns) {
            const item = document.createElement('li');
            item.dataset.pattern = pattern;
            const commented = /^\s*#/.test(pattern);
            const disabled = !commented && /^!\s+/.test(pattern);
            item.dataset.disabled = String(disabled);
            item.dataset.commented = String(commented);
            item.classList.toggle('is-inactive', commented || disabled);
            const checkbox = document.createElement('input');
            checkbox.type = 'checkbox';
            checkbox.className = 'item-selector';
            checkbox.checked = selectedMemoryPatterns.has(pattern);
            checkbox.setAttribute('aria-label', `Select ${pattern}`);
            checkbox.addEventListener('change', () => {
                if (checkbox.checked) selectedMemoryPatterns.add(pattern);
                else selectedMemoryPatterns.delete(pattern);
                syncMemorySelectionActions();
            });
            const label = document.createElement('span');
            label.className = 'item-label';
            label.textContent = pattern;
            item.append(checkbox, label);
            if (!commented) {
                const replacement = disabled ? pattern.replace(/^!\s+/, '') : `! ${pattern}`;
                const toggle = makeButton(disabled ? '\u25B6' : '\u23F8',
                    disabled ? `Enable ${pattern}` : `Disable ${pattern}`,
                    () => updateSkill('change', pattern, replacement, 'memory'), () => {
                        optimisticallySetPattern(item, replacement);
                        item.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
                    });
                toggle.classList.add('item-state-toggle');
                item.appendChild(toggle);
            }
            let editInput = null;
            let editButton;
            let saveButton;
            const restoreEdit = () => {
                editInput?.remove(); editInput = null;
                item.classList.remove('is-editing');
                checkbox.hidden = false; label.hidden = false;
                editButton.textContent = '\u270E';
                editButton.title = `Edit ${pattern}`;
                editButton.setAttribute('aria-label', `Edit ${pattern}`);
                saveButton.textContent = '\u00D7';
                saveButton.title = `Remove ${pattern} from memory`;
                saveButton.setAttribute('aria-label', `Remove ${pattern} from memory`);
            };
            editButton = makeButton('\u270E', `Edit ${pattern}`, () => {
                if (editInput) return restoreEdit();
                selectedMemoryPatterns.delete(pattern);
                checkbox.checked = false; checkbox.hidden = true;
                syncMemorySelectionActions();
                editInput = document.createElement('input');
                editInput.type = 'text'; editInput.className = 'item-edit-input'; editInput.value = pattern;
                editInput.setAttribute('aria-label', `Edit ${pattern}`);
                editInput.addEventListener('keydown', (event) => {
                    if (event.key === 'Enter') { event.preventDefault(); saveButton.click(); }
                    if (event.key === 'Escape') { event.preventDefault(); editButton.click(); }
                });
                label.hidden = true; item.insertBefore(editInput, label); item.classList.add('is-editing');
                editButton.textContent = '\u21B6';
                editButton.title = `Cancel editing ${pattern}`;
                editButton.setAttribute('aria-label', `Cancel editing ${pattern}`);
                saveButton.textContent = '\u2713';
                saveButton.title = `Save ${pattern}`;
                saveButton.setAttribute('aria-label', `Save ${pattern}`);
                editInput.focus(); editInput.select();
            });
            saveButton = makeButton('\u00D7', `Remove ${pattern} from memory`, async () => {
                if (!editInput) return updateSkill('forget', pattern, '', 'memory');
                const replacement = editInput.value.trim();
                if (!replacement) return editInput.focus();
                if (replacement === pattern) return restoreEdit();
                const updated = await updateSkill('change', pattern, replacement, 'memory');
                if (updated) setStatus(`Updated ${pattern}.`);
            }, () => {
                if (editInput) {
                    const replacement = editInput.value.trim();
                    if (replacement && replacement !== pattern) optimisticallySetPattern(item, replacement);
                } else {
                    item.remove();
                    selectedMemoryPatterns.delete(pattern);
                    syncMemorySelectionActions();
                }
                item.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
            });
            item.append(editButton, saveButton);
            list.appendChild(item);
        }
        syncMemorySelectionActions();
    }

    function makeSpinner(label) {
        const spinner = document.createElement('span');
        spinner.className = 'spinner';
        spinner.setAttribute('role', 'status');
        spinner.setAttribute('aria-label', label);
        spinner.title = label;
        return spinner;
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
            let editButton;
            let removeButton;
            editButton = makeButton('\u270E', `Edit ${pattern}`, () => {
                if (editInput) {
                    editInput.remove(); editInput = null;
                    item.classList.remove('is-editing');
                    checkbox.hidden = false; text.hidden = false;
                    editButton.textContent = '\u270E';
                    editButton.title = `Edit ${pattern}`;
                    editButton.setAttribute('aria-label', `Edit ${pattern}`);
                    removeButton.textContent = '\u00D7';
                    removeButton.title = `Remove ${pattern}`;
                    removeButton.setAttribute('aria-label', `Remove ${pattern}`);
                    return;
                }
                selectedPatterns.delete(pattern);
                checkbox.checked = false; checkbox.hidden = true; syncSelectionActions();
                editInput = document.createElement('input');
                editInput.type = 'text'; editInput.className = 'item-edit-input'; editInput.value = pattern;
                editInput.setAttribute('aria-label', `Edit ${pattern}`);
                editInput.addEventListener('keydown', (event) => {
                    if (event.key === 'Enter') { event.preventDefault(); removeButton.click(); }
                    if (event.key === 'Escape') { event.preventDefault(); editButton.click(); }
                });
                text.hidden = true; item.insertBefore(editInput, text); item.classList.add('is-editing');
                editButton.textContent = '\u21B6';
                editButton.title = `Cancel editing ${pattern}`;
                editButton.setAttribute('aria-label', `Cancel editing ${pattern}`);
                removeButton.textContent = '\u2713';
                removeButton.title = `Save ${pattern}`;
                removeButton.setAttribute('aria-label', `Save ${pattern}`);
                editInput.focus(); editInput.select();
            });
            removeButton = makeButton('\u00D7', `Remove ${pattern}`, () => {
                if (editInput) {
                    const replacement = editInput.value.trim();
                    if (!replacement) { editInput.focus(); return; }
                    if (replacement === pattern) { editButton.click(); return; }
                    return onChange(pattern, replacement, item);
                }
                return onRemove(pattern, item);
            }, () => {
                if (editInput) {
                    const replacement = editInput.value.trim();
                    if (replacement && replacement !== pattern) optimisticallySetPattern(item, replacement);
                } else {
                    item.remove();
                    selectedPatterns.delete(pattern);
                    syncSelectionActions();
                }
                item.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
                syncInputActions('allow');
            });
            item.append(checkbox, text);
            if (!commented) {
                const replacement = disabled ? pattern.replace(/^!\s+/, '') : `! ${pattern}`;
                const toggleButton = makeButton(disabled ? '\u25B6' : '\u23F8',
                    disabled ? `Enable ${pattern}` : `Disable ${pattern}`,
                    () => onChange(pattern, replacement, item),
                    () => {
                        optimisticallySetPattern(item, replacement);
                        item.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
                    });
                toggleButton.classList.add('item-state-toggle');
                item.appendChild(toggleButton);
            }
            item.append(editButton, removeButton);
            list.appendChild(item);
        }
        syncSelectionActions();
    }

    async function requestSkill(action, pattern = '', replacement = '', type = 'allow') {
        // Allow-list edits belong to the page's scope, even when the effective
        // allowed definition is inherited from a parent scope.
        return api(contextUrl(currentContextScope()), jsonOptions({ action, ...(pattern ? { pattern } : {}), ...(replacement ? { replacement } : {}), ...(type !== 'allow' ? { type } : {}) }));
    }

    function optimisticallyClearPatterns(type = 'allow') {
        if (type === 'memory') {
            selectedMemoryPatterns.clear();
            renderMemoryPatterns([]);
        } else {
            selectedPatterns.clear();
            renderPatterns(byId('skill-pattern-list'), [], removeSkill, editSkill);
        }
        syncInputActions(type);
    }

    async function updateSkill(action, pattern = '', replacement = '', type = 'allow') {
        try {
            await requestSkill(action, pattern, replacement, type);
            return true;
        } catch (error) {
            completedListOperations.push({ error: error.message || String(error), success: '' });
            return false;
        }
    }

    async function removeSkill(pattern, item) {
        item.remove();
        selectedPatterns.delete(pattern);
        syncSelectionActions();
        const operation = beginListOperation('remove', pattern);
        try {
            await requestSkill('disable', pattern);
            await finishListOperation(operation, null, `Removed ${pattern}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    async function editSkill(pattern, replacement, item) {
        const operation = beginListOperation('edit', pattern, [item]);
        try {
            await requestSkill('change', pattern, replacement.trim());
            await finishListOperation(operation, null, `Updated ${pattern}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    async function removeSelectedSkills() {
        const patterns = [...selectedPatterns];
        [...byId('skill-pattern-list').children]
            .filter((row) => selectedPatterns.has(row.dataset.pattern))
            .forEach((row) => row.remove());
        selectedPatterns.clear();
        syncSelectionActions();
        const operation = beginListOperation('remove', `${patterns.length} patterns`, [], patterns.length);
        for (let index = 0; index < patterns.length; index++) {
            const pattern = patterns[index];
            updateBatchStatus('Removing', 'skill', patterns.length, index);
            try { await requestSkill('disable', pattern); }
            catch (error) { operation.error += `${operation.error ? '; ' : ''}${pattern}: ${error.message || error}`; }
            updateBatchStatus('Removing', 'skill', patterns.length, index + 1);
        }
        await finishListOperation(operation, operation.error ? new Error(operation.error) : null,
            `Removed ${patterns.length} pattern${patterns.length === 1 ? '' : 's'}.`);
    }

    async function changeSelectedSkills(disabled, type = 'allow') {
        const selected = type === 'memory' ? selectedMemoryPatterns : selectedPatterns;
        const list = byId(type === 'memory' ? 'skill-memory-patterns' : 'skill-pattern-list');
        const rows = [...list.children].filter((row) => selected.has(row.dataset.pattern) &&
            row.dataset.commented !== 'true' && (row.dataset.disabled === 'true') !== disabled);
        if (!rows.length) return;
        const patterns = rows.map((row) => row.dataset.pattern);
        const replacements = patterns.map((pattern) => disabled ? `! ${pattern}` : pattern.replace(/^!\s+/, ''));
        const operation = beginListOperation('edit', `${patterns.length} ${type} patterns`, rows, patterns.length);
        selected.clear();
        rows.forEach((row, index) => optimisticallySetPattern(row, replacements[index]));
        if (type === 'memory') syncMemorySelectionActions(); else syncSelectionActions();
        for (let index = 0; index < patterns.length; index++) {
            const pattern = patterns[index];
            const replacement = replacements[index];
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', type, patterns.length, index);
            try { await requestSkill('change', pattern, replacement, type); }
            catch (error) { operation.error += `${operation.error ? '; ' : ''}${pattern}: ${error.message || error}`; }
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', type, patterns.length, index + 1);
        }
        await finishListOperation(operation, operation.error ? new Error(operation.error) : null,
            `${disabled ? 'Disabled' : 'Enabled'} ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}.`);
    }

    async function removeSelectedSkillMemory() {
        const list = byId('skill-memory-patterns');
        const rows = [...list.children].filter((row) => selectedMemoryPatterns.has(row.dataset.pattern));
        const patterns = rows.map((row) => row.dataset.pattern);
        if (!patterns.length) return;
        rows.forEach((row) => row.remove());
        selectedMemoryPatterns.clear();
        syncMemorySelectionActions();
        const operation = beginListOperation('remove', `${patterns.length} memory patterns`, [], patterns.length);
        for (let index = 0; index < patterns.length; index++) {
            const pattern = patterns[index];
            updateBatchStatus('Removing', 'skill memory', patterns.length, index);
            try { await requestSkill('forget', pattern, '', 'memory'); }
            catch (error) { operation.error += `${operation.error ? '; ' : ''}${pattern}: ${error.message || error}`; }
            updateBatchStatus('Removing', 'skill memory', patterns.length, index + 1);
        }
        await finishListOperation(operation, operation.error ? new Error(operation.error) : null,
            `Removed ${patterns.length} memory pattern${patterns.length === 1 ? '' : 's'}.`);
    }

    async function updateMemory(name, remember, availableRow = null) {
        const operation = availableRow ? beginListOperation('available', name, [availableRow]) : null;
        try {
            await api(contextUrl(memoryTargetScope), jsonOptions({ action: 'memory', name, remember }));
            if (operation) await finishListOperation(operation, null, `${remember ? 'Loaded' : 'Removed'} ${name} ${remember ? 'into' : 'from'} memory.`);
            else {
                loaded = false;
            }
        } catch (error) {
            if (operation) await finishListOperation(operation, error);
            else setStatus(error.message, true);
        }
    }

    function prepareSkillAdd() {
        const input = byId('skill-pattern');
        const value = input.value.trim();
        if (!value) return null;
        const patterns = [...byId('skill-pattern-list').children].map((row) => row.dataset.pattern).filter(Boolean);
        if (!patterns.includes(value)) renderPatterns(byId('skill-pattern-list'), [...patterns, value], removeSkill, editSkill);
        input.value = '';
        syncInputActions('allow');
        return value;
    }

    async function addSkill(pattern = null, availableRow = null) {
        const input = byId('skill-pattern');
        const value = (pattern || input.value).trim();
        if (!value) return;
        if (availableRow) {
            const operation = beginListOperation('available', value, [availableRow]);
            try {
                await requestSkill('append', value);
                await finishListOperation(operation, null, `Allowed ${value}.`);
            } catch (error) { await finishListOperation(operation, error); }
        } else {
            try { await requestSkill('append', value); }
            catch (error) { setStatus(error.message || String(error), true); throw error; }
        }
        if (input) input.value = '';
    }

    async function loadSkills() {
        if ((pendingListOperations.size > 0 || panelMutationQueue.isBusy()) && !finalizingListOperations) return false;
            byId('skill-delete').hidden = true;
            byId('skill-memory-delete').hidden = true;
            setLoadingStatus('Loading skills\u2026');
        try {
            const result = await api(contextUrl(currentContextScope()));
            allowedScope = result.allowedScope || result.scope || currentContextScope();
            allowedSourceScope = result.allowedSourceScope || allowedScope;
            memoryScope = result.memorySourceScope || result.memoryScope || 'default';
            memoryTargetScope = result.memoryTargetScope || currentContextScope();
            byId('skills-scope').textContent = `Allowed scope '${allowedSourceScope}' | Memory scope '${memoryScope}'`;
            const pageScope = currentContextScope();
            byId('skill-delete').hidden = allowedSourceScope !== pageScope;
            byId('skill-memory-delete').hidden = memoryScope !== pageScope;
            renderPatterns(byId('skill-pattern-list'), result.patterns || [], removeSkill, editSkill);
            const memoryPatterns = result.memoryPatterns || [];
            renderMemoryPatterns(memoryPatterns);
            const list = byId('available-skills-list');
            const heading = list.querySelector('.available-resource-heading');
            list.replaceChildren();
            if (heading) list.appendChild(heading);
            for (const skill of result.skills || []) {
                const item = document.createElement('li');
                const label = document.createElement('span');
                label.className = 'available-resource-name';
                label.textContent = skill.description ? `${skill.name} — ${skill.description}` : skill.name;
                const effect = Object.assign(document.createElement('span'), { textContent: '—' });
                const allowed = skill.allowed
                    ? Object.assign(document.createElement('span'), { textContent: 'Yes' })
                    : makeButton('No', `Allow ${skill.name}`, () => addSkill(skill.name, item), () => {
                        allowedCell?.setAttribute('aria-busy', 'true');
                        allowedCell?.replaceChildren(Object.assign(document.createElement('span'), { textContent: 'Yes' }), makeSpinner(`Allowing ${skill.name}`));
                    });
                const allowedCell = document.createElement('span');
                allowedCell.className = 'available-resource-state';
                allowedCell.appendChild(allowed);
                const memory = makeButton(skill.memory ? 'Yes' : 'No',
                    skill.memory ? `Remove ${skill.name} from memory` : `Load ${skill.name} into memory`,
                    () => updateMemory(skill.name, !skill.memory, item), () => {
                        memoryCell?.setAttribute('aria-busy', 'true');
                        memoryCell?.replaceChildren(Object.assign(document.createElement('span'), { textContent: skill.memory ? 'No' : 'Yes' }), makeSpinner(`${skill.memory ? 'Removing' : 'Loading'} ${skill.name}`));
                    });
                // Allow disabling a stale memory entry even if its skill is no longer allowed.
                memory.disabled = !skill.allowed && !skill.memory;
                const memoryCell = document.createElement('span');
                memoryCell.className = 'available-resource-state';
                memoryCell.appendChild(memory);
                item.append(label, allowedCell, memoryCell);
                list.appendChild(item);
            }
            if (list.children.length === (heading ? 1 : 0)) {
                const empty = document.createElement('li');
                empty.className = 'available-resource-empty';
                empty.textContent = 'No available skills.';
                list.appendChild(empty);
            }
            syncInputActions('allow');
            syncInputActions('memory');
            setStatus(result.patterns?.length ? '' : 'No skill patterns configured.');
            loaded = true;
            return true;
        } catch (error) { setStatus(error.message, true); return false; }
    }

    document.addEventListener('maia:panel-open', (event) => {
        if (event.detail?.id === 'skills' && !loaded) loadSkills();
    });
    for (const [type, prefix] of [['allow', 'skill'], ['memory', 'skill-memory']]) {
        byId(`${prefix}-pattern`)?.addEventListener('input', () => syncInputActions(type));
        for (const [action, suffix] of [['enable', 'enable-input'], ['disable', 'disable-input'], ['remove', 'remove-input']]) {
            window.maiaUi.bindBusyClick(byId(`${prefix}-${suffix}`), (batch) => updateInputMatches(type, action, batch), {
                optimistic: () => prepareInputMatches(type, action),
                busyText: `${action === 'remove' ? 'Removing' : action === 'enable' ? 'Enabling' : 'Disabling'} matching ${type} patterns…`,
                onError: (error) => setStatus(error.message, true)
            });
        }
    }
    window.maiaUi.bindBusyClick(byId('skill-pattern-add'), (pattern) => addSkill(pattern), {
        optimistic: prepareSkillAdd,
        busyText: 'Adding skill pattern\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    byId('skill-pattern')?.addEventListener('keydown', (event) => {
        if (event.key === 'Enter') { event.preventDefault(); const pattern = prepareSkillAdd(); if (pattern) void enqueuePanelAction(() => addSkill(pattern), 'Adding skill pattern'); }
    });
    byId('skill-select-all')?.addEventListener('change', (event) => {
        for (const row of byId('skill-pattern-list').children) {
            const checkbox = row.querySelector('.item-selector');
            if (!checkbox) continue;
            checkbox.checked = event.currentTarget.checked;
            if (checkbox.checked) selectedPatterns.add(row.dataset.pattern);
            else selectedPatterns.delete(row.dataset.pattern);
        }
        syncSelectionActions();
    });
    byId('skill-memory-select-all')?.addEventListener('change', (event) => {
        for (const row of byId('skill-memory-patterns').children) {
            const checkbox = row.querySelector('.item-selector');
            if (!checkbox) continue;
            checkbox.checked = event.currentTarget.checked;
            if (checkbox.checked) selectedMemoryPatterns.add(row.dataset.pattern);
            else selectedMemoryPatterns.delete(row.dataset.pattern);
        }
        syncMemorySelectionActions();
    });
    window.maiaUi.bindBusyClick(byId('skill-memory-enable-selected'), () => changeSelectedSkills(false, 'memory'), {
        busyText: 'Enabling selected skill memory patterns…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-memory-disable-selected'), () => changeSelectedSkills(true, 'memory'), {
        busyText: 'Disabling selected skill memory patterns…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-memory-remove-selected'), removeSelectedSkillMemory, {
        busyText: 'Removing selected skill memory patterns…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-enable-selected'), () => changeSelectedSkills(false), {
        busyText: 'Enabling selected skill patterns…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-disable-selected'), () => changeSelectedSkills(true), {
        busyText: 'Disabling selected skill patterns…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-remove-selected'), removeSelectedSkills, {
        busyText: 'Removing selected skill patterns…',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-clear'), () => updateSkill('clear'), {
        optimistic: () => optimisticallyClearPatterns('allow'),
        busyText: 'Clearing skill patterns\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-delete'), () => updateSkill('delete'), {
        optimistic: () => optimisticallyClearPatterns('allow'),
        busyText: 'Deleting skill patterns\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    const prepareMemorySkillAdd = () => {
        const input = byId('skill-memory-pattern');
        const pattern = input.value.trim();
        if (!pattern) return null;
        const patterns = [...byId('skill-memory-patterns').children].map((row) => row.dataset.pattern).filter(Boolean);
        if (!patterns.includes(pattern)) renderMemoryPatterns([...patterns, pattern]);
        input.value = '';
        syncInputActions('memory');
        return pattern;
    };
    const addMemorySkill = async (preparedPattern = null) => {
        const input = byId('skill-memory-pattern');
        const pattern = (preparedPattern || input.value).trim();
        if (!pattern) return;
        try { await requestSkill('append', pattern, '', 'memory'); }
        catch (error) { setStatus(error.message || String(error), true); throw error; }
        input.value = '';
    };
    window.maiaUi.bindBusyClick(byId('skill-memory-add'), addMemorySkill, {
        optimistic: prepareMemorySkillAdd,
        busyText: 'Adding skill memory pattern…', onError: (error) => setStatus(error.message, true)
    });
    byId('skill-memory-pattern')?.addEventListener('keydown', (event) => {
        if (event.key === 'Enter') { event.preventDefault(); const pattern = prepareMemorySkillAdd(); if (pattern) void enqueuePanelAction(() => addMemorySkill(pattern), 'Adding skill memory pattern'); }
    });
    window.maiaUi.bindBusyClick(byId('skill-memory-clear'), () => updateSkill('clear', '', '', 'memory'), {
        optimistic: () => optimisticallyClearPatterns('memory'),
        busyText: 'Clearing skill memory…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skill-memory-delete'), () => updateSkill('delete', '', '', 'memory'), {
        optimistic: () => optimisticallyClearPatterns('memory'),
        busyText: 'Deleting skill memory…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('skills-refresh'), async () => {
        await api(contextUrl(memoryTargetScope), jsonOptions({ action: 'refresh' }));
        mutationRefreshNeeded = false;
        loaded = false;
        finalizingListOperations = true;
        try { await loadSkills(); } finally { finalizingListOperations = false; }
    }, {
        busyText: 'Refreshing skills\u2026',
        onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick = originalBindBusyClick;
})();
