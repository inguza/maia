/* Instructions panel behavior. */
(() => {
    'use strict';

    const byId = (id) => document.getElementById(id);
    const currentContextScope = () => {
        const context = document.body?.dataset || {};
        if (context.maiaProfile) return 'profile';
        if (context.maiaSession) return 'session';
        if (context.maiaWorkspace) return 'workspace';
        if (context.maiaHome) return 'home';
        return 'session';
    };
    const contextUrl = () => `/api/instruction/context?scope=${encodeURIComponent(currentContextScope())}`;
    const api = (options) => {
        if (String(options?.method || 'GET').toUpperCase() === 'POST') mutationRefreshNeeded = true;
        return window.maiaApi.request(contextUrl(), ...(options ? [options] : [{ cache: 'no-store' }]));
    };
    const jsonOptions = (body) => ({
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
    });

    let loaded = false;
    let mutationRefreshNeeded = false;
    let finalizingQueueRefresh = false;
    let instructions = [];
    let memoryPatterns = [];
    const completedMutations = [];
    const selectedPatterns = { allow: new Set(), memory: new Set() };

    function setStatus(message, isError = false) {
        window.maiaUi.setStatus('instructions-status', message, { error: isError });
    }
    function setLoadingStatus(message) {
        window.maiaUi.setLoadingStatus('instructions-status', message);
    }

    const panelMutationQueue = window.maiaPanelMutationQueue.create({
        setLoadingStatus,
        onIdle: async () => {
            if (!mutationRefreshNeeded) return;
            mutationRefreshNeeded = false;
            finalizingQueueRefresh = true;
            loaded = false;
            const refreshed = await loadInstructions();
            finalizingQueueRefresh = false;
            const results = completedMutations.splice(0);
            const errors = results.filter((result) => result.error).map((result) => result.error);
            if (errors.length) setStatus(`Unable to complete: ${errors.join('; ')}`, true);
            else if (refreshed && results.length) setStatus(results.at(-1).success || '');
        }
    });
    function enqueuePanelAction(run, label, clearQueue = false) {
        return panelMutationQueue.enqueue(run, { label, clear: clearQueue });
    }
    window.maiaUi = { ...window.maiaUi };
    const originalBindBusyClick = window.maiaUi.bindBusyClick;
    window.maiaUi.bindBusyClick = function (button, handler, options = {}) {
        const { clearQueue = false, optimistic, ...uiOptions } = options;
        return originalBindBusyClick.call(this, button, (event) => {
            const prepared = typeof optimistic === 'function' ? optimistic(event) : undefined;
            return enqueuePanelAction(() => handler(prepared), uiOptions.busyText || button?.textContent || 'Updating instructions', clearQueue);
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
        const toggle = [...row.querySelectorAll('button')].find((button) =>
            button.title.startsWith('Enable ') || button.title.startsWith('Disable '));
        if (toggle) {
            toggle.textContent = disabled ? String.fromCharCode(0x25B6) : String.fromCharCode(0x23F8);
            toggle.title = `${disabled ? 'Enable' : 'Disable'} ${replacement}`;
            toggle.setAttribute('aria-label', toggle.title);
        }
    }
    function syncSelectionActions(type) {
        const prefix = type === 'memory' ? 'instruction-memory' : 'instruction';
        const rows = [...byId(type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list').children]
            .filter((row) => row.dataset.pattern !== undefined);
        const selected = selectedPatterns[type];
        const present = new Set(rows.map((row) => row.dataset.pattern));
        for (const pattern of selected) if (!present.has(pattern)) selected.delete(pattern);
        const selectedRows = rows.filter((row) => selected.has(row.dataset.pattern));
        const selectAll = byId(`${prefix}-select-all`);
        selectAll.checked = rows.length > 0 && selectedRows.length === rows.length;
        selectAll.indeterminate = selectedRows.length > 0 && selectedRows.length < rows.length;
        byId(`${prefix}-remove-selected`).hidden = selectedRows.length === 0;
        byId(`${prefix}-enable-selected`).hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'true');
        byId(`${prefix}-disable-selected`).hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'false');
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
    async function request(action, values = {}) {
        return api(jsonOptions({ action, ...values }));
    }
    async function reloadAfter(action, values = {}, success = '') {
        let operationError = null;
        try {
            await request(action, values);
        } catch (error) {
            operationError = error;
        }
        loaded = false;
        completedMutations.push({ error: operationError ? operationError.message || String(operationError) : '', success });
        return !operationError;
    }

    function renderPatterns(list, patterns, type) {
        list.replaceChildren();
        selectedPatterns[type].clear();
        if (patterns.length === 0) {
            const empty = document.createElement('li');
            empty.className = 'muted';
            empty.textContent = type === 'memory' ? 'No instructions explicitly loaded.' : 'No allowed instruction patterns configured.';
            list.appendChild(empty);
            syncSelectionActions(type);
            return;
        }
        for (const pattern of patterns) {
            const row = document.createElement('li');
            row.dataset.pattern = pattern;
            const commented = /^\s*#/.test(pattern);
            const disabled = !commented && /^!\s+/.test(pattern);
            row.dataset.disabled = String(disabled);
            row.dataset.commented = String(commented);
            row.classList.toggle('is-inactive', commented || disabled);

            const checkbox = document.createElement('input');
            checkbox.type = 'checkbox';
            checkbox.className = 'item-selector';
            checkbox.checked = selectedPatterns[type].has(pattern);
            checkbox.setAttribute('aria-label', `Select ${pattern}`);
            checkbox.addEventListener('change', () => {
                if (checkbox.checked) selectedPatterns[type].add(pattern);
                else selectedPatterns[type].delete(pattern);
                syncSelectionActions(type);
            });
            row.appendChild(checkbox);

            const label = document.createElement('span');
            label.className = 'item-label';
            label.textContent = pattern;
            row.appendChild(label);

            let editInput = null;
            let editButton;
            let saveOrRemoveButton;
            const restoreEdit = () => {
                editInput?.remove();
                editInput = null;
                row.classList.remove('is-editing');
                label.hidden = false;
                const checkbox = row.querySelector('.item-selector');
                if (checkbox) checkbox.hidden = false;
                editButton.textContent = '\u270E';
                editButton.title = `Edit ${pattern}`;
                editButton.setAttribute('aria-label', `Edit ${pattern}`);
                saveOrRemoveButton.textContent = '\u00D7';
                saveOrRemoveButton.title = `Remove ${pattern}`;
                saveOrRemoveButton.setAttribute('aria-label', `Remove ${pattern}`);
            };
            editButton = makeButton('\u270E', `Edit ${pattern}`, () => {
                if (editInput) return restoreEdit();
                selectedPatterns[type].delete(pattern);
                syncSelectionActions(type);
                const checkbox = row.querySelector('.item-selector');
                if (checkbox) { checkbox.checked = false; checkbox.hidden = true; }
                editInput = document.createElement('input');
                editInput.type = 'text';
                editInput.className = 'item-edit-input';
                editInput.value = pattern;
                editInput.setAttribute('aria-label', `Edit ${pattern}`);
                editInput.addEventListener('keydown', (event) => {
                    if (event.key === 'Enter') { event.preventDefault(); saveOrRemoveButton.click(); }
                    if (event.key === 'Escape') { event.preventDefault(); editButton.click(); }
                });
                label.hidden = true;
                row.insertBefore(editInput, label);
                row.classList.add('is-editing');
                editButton.textContent = '\u21B6';
                editButton.title = `Cancel editing ${pattern}`;
                editButton.setAttribute('aria-label', `Cancel editing ${pattern}`);
                saveOrRemoveButton.textContent = '\u2713';
                saveOrRemoveButton.title = `Save ${pattern}`;
                saveOrRemoveButton.setAttribute('aria-label', `Save ${pattern}`);
                editInput.focus();
                editInput.select();
            });
            saveOrRemoveButton = makeButton('\u00D7', `Remove ${pattern}`, () => {
                if (editInput) {
                    const replacement = editInput.value.trim();
                    if (!replacement) return editInput.focus();
                    if (replacement === pattern) return restoreEdit();
                    return reloadAfter('change', { type, pattern, replacement }, `Updated ${pattern}.`);
                }
                return reloadAfter(type === 'allow' ? 'disable' : 'forget', { type, pattern }, `Removed ${pattern}.`);
            }, () => {
                if (editInput) {
                    const replacement = editInput.value.trim();
                    if (replacement && replacement !== pattern) {
                        optimisticallySetPattern(row, replacement);
                        editInput.value = replacement;
                    }
                } else {
                    row.remove();
                    selectedPatterns[type].delete(pattern);
                    syncSelectionActions(type);
                }
                row.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
                syncInputActions(type);
            });
            if (!commented) {
                const replacement = disabled ? pattern.replace(/^!\s+/, '') : `! ${pattern}`;
                row.appendChild(makeButton(disabled ? '\u25B6' : '\u23F8',
                    disabled ? `Enable ${pattern}` : `Disable ${pattern}`,
                    () => reloadAfter('change', { type, pattern, replacement }, `${disabled ? 'Enabled' : 'Disabled'} ${pattern}.`),
                    () => {
                        optimisticallySetPattern(row, replacement);
                        selectedPatterns[type].delete(pattern);
                        row.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
                        syncSelectionActions(type);
                        syncInputActions(type);
                    }));
            }
            row.append(editButton, saveOrRemoveButton);
            list.appendChild(row);
        }
        syncSelectionActions(type);
    }

    function renderAvailable() {
        const list = byId('available-instructions-list');
        const heading = list.querySelector('.available-resource-heading');
        list.replaceChildren();
        if (heading) list.appendChild(heading);
        const visibleInstructions = instructions.filter((instruction) => instruction.loadable !== false);
        for (const instruction of visibleInstructions) {
            const row = document.createElement('li');
            const detail = document.createElement('span');
            detail.className = 'available-resource-name';
            detail.textContent = instruction.description
                ? `${instruction.name} \u2014 ${instruction.description}`
                : instruction.name;

            const allow = instruction.pendingAllowed
                ? Object.assign(document.createElement('span'), { textContent: 'Yes' })
                : instruction.allowed
                    ? Object.assign(document.createElement('span'), { textContent: 'Yes' })
                    : makeButton('No', `Allow ${instruction.name}`, () => reloadAfter('append', {
                        type: 'allow', pattern: instruction.name
                    }, `Allowed ${instruction.name}.`), () => {
                        instruction.allowed = true;
                        instruction.pendingAllowed = true;
                        renderAvailable();
                    });
            const allowedCell = document.createElement('span');
            allowedCell.className = 'available-resource-state';
            if (instruction.pendingAllowed) {
                const spinner = document.createElement('span'); spinner.className = 'spinner';
                spinner.setAttribute('role', 'status'); spinner.setAttribute('aria-label', `Allowing ${instruction.name}`);
                allowedCell.setAttribute('aria-busy', 'true'); allowedCell.appendChild(allow); allowedCell.appendChild(spinner);
            } else allowedCell.appendChild(allow);

            const remember = !instruction.memory;
            const memory = instruction.pendingMemory
                ? Object.assign(document.createElement('span'), { textContent: instruction.memory ? 'Yes' : 'No' })
                : makeButton(instruction.memory ? 'Yes' : 'No',
                    instruction.memory ? `Remove ${instruction.name} from memory` : `Load ${instruction.name} into memory`,
                    () => reloadAfter('memory', { name: instruction.name, remember },
                        `${remember ? 'Loaded' : 'Removed'} ${instruction.name} ${remember ? 'into' : 'from'} memory.`), () => {
                        instruction.memory = remember;
                        instruction.pendingMemory = true;
                        renderAvailable();
                    });
            if (memory instanceof HTMLButtonElement) memory.disabled = !instruction.allowed || instruction.pendingAllowed;
            const memoryCell = document.createElement('span');
            memoryCell.className = 'available-resource-state';
            if (instruction.pendingMemory) {
                const spinner = document.createElement('span'); spinner.className = 'spinner';
                spinner.setAttribute('role', 'status'); spinner.setAttribute('aria-label', `Updating memory for ${instruction.name}`);
                memoryCell.setAttribute('aria-busy', 'true'); memoryCell.appendChild(memory); memoryCell.appendChild(spinner);
            } else memoryCell.appendChild(memory);
            row.append(detail, allowedCell, memoryCell);
            list.appendChild(row);
        }
        if (visibleInstructions.length === 0) {
            const empty = document.createElement('li');
            empty.className = 'available-resource-empty';
            empty.textContent = 'No loadable instructions available.';
            list.appendChild(empty);
        }
    }

    async function loadInstructions() {
        if (panelMutationQueue.isBusy() && !finalizingQueueRefresh) return false;
        setLoadingStatus('Loading instructions\u2026');
        try {
            const result = await api();
            const allowedScope = result.allowedScope || result.targetScope || currentContextScope();
            const memoryScope = result.memoryScope || result.targetScope || currentContextScope();
            byId('instructions-scope').textContent = `Allowed scope '${allowedScope}' | Memory scope '${memoryScope}'`;
            renderPatterns(byId('instruction-pattern-list'), result.patterns || [], 'allow');
            memoryPatterns = result.memoryPatterns || [];
            renderPatterns(byId('instruction-memory-pattern-list'), memoryPatterns, 'memory');
            instructions = Array.isArray(result.instructions) ? result.instructions : [];
            renderAvailable();
            byId('instruction-select-all').checked = false;
            setStatus('');
            loaded = true;
            return true;
        } catch (error) {
            setStatus(error.message || 'Unable to load instructions.', true);
            return false;
        }
    }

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
    function matchingInputRows(type, targetDisabled = null) {
        const prefix = type === 'memory' ? 'instruction-memory' : 'instruction';
        const query = byId(`${prefix}-pattern`).value.trim().replace(/^!\s+/, '');
        if (!query) return [];
        const list = byId(type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list');
        return [...list.children].filter((row) => row.dataset.pattern !== undefined && row.dataset.commented !== 'true' &&
            (targetDisabled === null || (row.dataset.disabled === 'true') === targetDisabled) &&
            globMatches(query, row.dataset.pattern.replace(/^!\s+/, '')));
    }
    function syncInputActions(type) {
        const prefix = type === 'memory' ? 'instruction-memory' : 'instruction';
        byId(`${prefix}-enable-input`).hidden = matchingInputRows(type, true).length === 0;
        byId(`${prefix}-disable-input`).hidden = matchingInputRows(type, false).length === 0;
        byId(`${prefix}-remove-input`).hidden = matchingInputRows(type).length === 0;
    }
    function prepareInputMatches(type, action) {
        const rows = matchingInputRows(type, action === 'enable' ? true : action === 'disable' ? false : null);
        if (!rows.length) return null;
        const patterns = rows.map((row) => row.dataset.pattern);
        const replacements = patterns.map((pattern) => action === 'enable' ? pattern.replace(/^!\s+/, '') : `! ${pattern}`);
        rows.forEach((row, index) => {
            if (action === 'remove') row.remove();
            else {
                optimisticallySetPattern(row, replacements[index]);
                row.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
            }
        });
        selectedPatterns[type].clear();
        syncSelectionActions(type);
        syncInputActions(type);
        return { patterns, replacements };
    }
    async function updateInputMatches(type, action, batch = null) {
        batch = batch || prepareInputMatches(type, action);
        if (!batch) return;
        const { patterns, replacements } = batch;
        const failures = [];
        for (let index = 0; index < patterns.length; index++) {
            try {
                await request(action === 'remove' ? (type === 'allow' ? 'disable' : 'forget') : 'change',
                    { type, pattern: patterns[index], ...(action === 'remove' ? {} : { replacement: replacements[index] }) });
            } catch (error) { failures.push(`${patterns[index]}: ${error.message || error}`); }
        }
        loaded = false;
        completedMutations.push({ error: failures.join('; '), success: `${action === 'remove' ? 'Removed' : action === 'enable' ? 'Enabled' : 'Disabled'} ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}.` });
    }

    function optimisticallyClearPatterns(type) {
        selectedPatterns[type].clear();
        const list = byId(type === 'allow' ? 'instruction-pattern-list' : 'instruction-memory-pattern-list');
        renderPatterns(list, [], type);
        syncInputActions(type);
    }

    function preparePatternAdd(type) {
        const input = byId(type === 'allow' ? 'instruction-pattern' : 'instruction-memory-pattern');
        const list = byId(type === 'allow' ? 'instruction-pattern-list' : 'instruction-memory-pattern-list');
        const pattern = input.value.trim();
        if (!pattern) return null;
        const existing = [...list.children].map((row) => row.dataset.pattern).filter(Boolean);
        if (!existing.includes(pattern)) renderPatterns(list, [...existing, pattern], type);
        input.value = '';
        syncInputActions(type);
        return pattern;
    }
    async function addPattern(type, preparedPattern = null) {
        const input = byId(type === 'allow' ? 'instruction-pattern' : 'instruction-memory-pattern');
        const pattern = (preparedPattern || input.value).trim();
        if (!pattern) return;
        await reloadAfter('append', { type, pattern }, `Added ${pattern} to ${type === 'allow' ? 'allow list' : 'memory'}.`);
        input.value = '';
    }
    async function changeSelectedPatterns(disabled, type) {
        const selected = selectedPatterns[type];
        const listId = type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list';
        const rows = [...byId(listId).children].filter((row) =>
            selected.has(row.dataset.pattern) && row.dataset.commented !== 'true' &&
            (row.dataset.disabled === 'true') !== disabled);
        if (!rows.length) return;
        const patterns = rows.map((row) => row.dataset.pattern);
        const failures = [];
        rows.forEach((row) => row.querySelectorAll('input, button').forEach((control) => { control.disabled = true; }));
        setLoadingStatus(`${disabled ? 'Disabling' : 'Enabling'} ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}\u2026`);
        const replacements = patterns.map((pattern) => disabled ? `! ${pattern}` : pattern.replace(/^!\s+/, ''));
        selected.clear();
        rows.forEach((row, index) => optimisticallySetPattern(row, replacements[index]));
        syncSelectionActions(type);
        for (let index = 0; index < patterns.length; index++) {
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', type, patterns.length, index);
            try { await request('change', { type, pattern: patterns[index], replacement: replacements[index] }); }
            catch (error) { failures.push(`${patterns[index]}: ${error.message || error}`); }
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', type, patterns.length, index + 1);
        }
        loaded = false;
        completedMutations.push({ error: failures.join('; '), success: `${disabled ? 'Disabled' : 'Enabled'} ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}.` });
    }
    async function removeSelectedPatterns(type) {
        const selected = selectedPatterns[type];
        const patterns = [...selected];
        if (!patterns.length) return;
        const list = byId(type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list');
        [...list.children].filter((row) => selected.has(row.dataset.pattern)).forEach((row) => row.remove());
        selected.clear();
        syncSelectionActions(type);
        const failures = [];
        for (let index = 0; index < patterns.length; index++) {
            updateBatchStatus('Removing', type, patterns.length, index);
            try { await request(type === 'allow' ? 'disable' : 'forget', { type, pattern: patterns[index] }); }
            catch (error) { failures.push(`${patterns[index]}: ${error.message || error}`); }
            updateBatchStatus('Removing', type, patterns.length, index + 1);
        }
        loaded = false;
        completedMutations.push({ error: failures.join('; '), success: `Removed ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}.` });
    }

    document.addEventListener('maia:panel-open', (event) => {
        if (event.detail?.id === 'instructions' && !loaded) void loadInstructions();
    });
    for (const [type, prefix] of [['allow', 'instruction'], ['memory', 'instruction-memory']]) {
        byId(`${prefix}-pattern`)?.addEventListener('input', () => syncInputActions(type));
        for (const action of ['enable', 'disable', 'remove']) {
            window.maiaUi.bindBusyClick(byId(`${prefix}-${action}-input`), (batch) => updateInputMatches(type, action, batch), {
                optimistic: () => prepareInputMatches(type, action),
                busyText: `${action === 'remove' ? 'Removing' : action === 'enable' ? 'Enabling' : 'Disabling'} matching ${type} patterns6`,
                onError: (error) => setStatus(error.message, true)
            });
        }
    }
    window.maiaUi.bindBusyClick(byId('instruction-pattern-add'), (pattern) => addPattern('allow', pattern), {
        optimistic: () => preparePatternAdd('allow'),
        busyText: 'Adding allow pattern…', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('instruction-memory-add'), (pattern) => addPattern('memory', pattern), {
        optimistic: () => preparePatternAdd('memory'),
        busyText: 'Adding memory pattern…', onError: (error) => setStatus(error.message, true)
    });
    for (const [id, type] of [['instruction-pattern', 'allow'], ['instruction-memory-pattern', 'memory']]) {
        byId(id)?.addEventListener('keydown', (event) => {
            if (event.key === 'Enter') {
                event.preventDefault();
                const pattern = preparePatternAdd(type);
                if (pattern) void enqueuePanelAction(() => addPattern(type, pattern), `Adding ${type} pattern`);
            }
        });
    }
    for (const type of ['allow', 'memory']) {
        const prefix = type === 'memory' ? 'instruction-memory' : 'instruction';
        const listId = type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list';
        byId(`${prefix}-select-all`)?.addEventListener('change', (event) => {
            for (const row of byId(listId).children) {
                const checkbox = row.querySelector('.item-selector');
                if (!checkbox || checkbox.disabled) continue;
                checkbox.checked = event.currentTarget.checked;
                if (checkbox.checked) selectedPatterns[type].add(row.dataset.pattern);
                else selectedPatterns[type].delete(row.dataset.pattern);
            }
            syncSelectionActions(type);
        });
        window.maiaUi.bindBusyClick(byId(`${prefix}-enable-selected`), () => changeSelectedPatterns(false, type), {
            busyText: `Enabling selected ${type} patterns\u2026`, onError: (error) => setStatus(error.message, true)
        });
        window.maiaUi.bindBusyClick(byId(`${prefix}-disable-selected`), () => changeSelectedPatterns(true, type), {
            busyText: `Disabling selected ${type} patterns\u2026`, onError: (error) => setStatus(error.message, true)
        });
        window.maiaUi.bindBusyClick(byId(`${prefix}-remove-selected`), () => removeSelectedPatterns(type), {
            busyText: `Removing selected ${type} patterns\u2026`, onError: (error) => setStatus(error.message, true)
        });
    }
    for (const [id, action, type, label] of [
        ['instruction-clear', 'clear', 'allow', 'Cleared allow list for this scope.'],
        ['instruction-delete', 'delete', 'allow', 'Deleted allow list for this scope.'],
        ['instruction-memory-clear', 'clear', 'memory', 'Cleared memory for this scope.'],
        ['instruction-memory-delete', 'delete', 'memory', 'Deleted memory for this scope.'],
    ]) {
        window.maiaUi.bindBusyClick(byId(id), () => reloadAfter(action, { type }, label), {
            optimistic: () => optimisticallyClearPatterns(type),
            busyText: `Updating ${type} settings\u2026`, onError: (error) => setStatus(error.message, true)
        });
    }
    window.maiaUi.bindBusyClick(byId('instructions-refresh'), async () => {
        await request('refresh');
        mutationRefreshNeeded = false;
        loaded = false;
        finalizingQueueRefresh = true;
        try { await loadInstructions(); } finally { finalizingQueueRefresh = false; }
    }, { busyText: 'Refreshing instructions\u2026', onError: (error) => setStatus(error.message, true) });
    window.maiaUi.bindBusyClick = originalBindBusyClick;
})();
