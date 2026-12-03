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
    const api = (options) => window.maiaApi.request(contextUrl(), ...(options ? [options] : [{ cache: 'no-store' }]));
    const jsonOptions = (body) => ({
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
    });

    let loaded = false;
    let busy = false;
    let instructions = [];
    const selectedPatterns = { allow: new Set(), memory: new Set() };

    function setStatus(message, isError = false) {
        window.maiaUi.setStatus('instructions-status', message, { error: isError });
    }
    function setLoadingStatus(message) {
        window.maiaUi.setLoadingStatus('instructions-status', message);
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
            () => enqueuePanelAction(handler, uiOptions.busyText || button?.textContent || 'Updating instructions', clearQueue),
            uiOptions);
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
    function makeButton(label, title, handler) {
        const button = document.createElement('button');
        button.type = 'button';
        button.textContent = label;
        button.title = title;
        button.setAttribute('aria-label', title);
        button.className = 'small-action';
        button.addEventListener('click', () => void enqueuePanelAction(handler, title).catch((error) => setStatus(error.message || String(error), true)));
        return button;
    }
    async function request(action, values = {}) {
        return api(jsonOptions({ action, ...values }));
    }
    async function reloadAfter(action, values = {}, success = '') {
        if (busy) return false;
        busy = true;
        renderAvailable();
        let operationError = null;
        try {
            const result = await request(action, values);
            // The memory mutation endpoint returns the post-write pattern list.
            // Apply it immediately so the Memory section and state buttons do not
            // depend on a second request completing (or a browser cache refresh).
            if (action === 'memory' && Array.isArray(result.memoryPatterns)) {
                renderPatterns(byId('instruction-memory-pattern-list'), result.memoryPatterns, 'memory');
                instructions = instructions.map((instruction) => instruction.name === values.name
                    ? { ...instruction, memory: Boolean(values.remember) }
                    : instruction);
                renderAvailable();
            }
        } catch (error) {
            operationError = error;
        }
        // Release the mutation lock before loading; loadInstructions refuses
        // to run while busy, so refreshing inside the locked section would
        // leave the UI showing stale state after every successful update.
        busy = false;
        loaded = false;
        const refreshed = await loadInstructions();
        if (operationError) {
            setStatus(operationError.message || String(operationError), true);
            return false;
        }
        if (refreshed && success) setStatus(success);
        return refreshed;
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
            });
            if (!commented) {
                row.appendChild(makeButton(disabled ? '\u25B6' : '\u23F8',
                    disabled ? `Enable ${pattern}` : `Disable ${pattern}`,
                    () => reloadAfter('change', {
                        type,
                        pattern,
                        replacement: disabled ? pattern.replace(/^!\s+/, '') : `! ${pattern}`
                    }, `${disabled ? 'Enabled' : 'Disabled'} ${pattern}.`)));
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

            const allow = instruction.allowed
                ? Object.assign(document.createElement('span'), { textContent: 'Yes' })
                : makeButton('No', `Allow ${instruction.name}`, () => reloadAfter('append', {
                    type: 'allow', pattern: instruction.name
                }, `Allowed ${instruction.name}.`));
            const allowedCell = document.createElement('span');
            allowedCell.className = 'available-resource-state';
            allowedCell.appendChild(allow);

            const memory = makeButton(instruction.memory ? 'Yes' : 'No',
                instruction.memory ? `Remove ${instruction.name} from memory` : `Load ${instruction.name} into memory`,
                () => reloadAfter('memory', { name: instruction.name, remember: !instruction.memory },
                    `${instruction.memory ? 'Removed' : 'Loaded'} ${instruction.name} ${instruction.memory ? 'from' : 'into'} memory.`));
            memory.disabled = busy || !instruction.allowed;
            const memoryCell = document.createElement('span');
            memoryCell.className = 'available-resource-state';
            memoryCell.appendChild(memory);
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
        if (busy) return false;
        setLoadingStatus('Loading instructions\u2026');
        try {
            const result = await api();
            const allowedScope = result.allowedScope || result.targetScope || currentContextScope();
            const memoryScope = result.memoryScope || result.targetScope || currentContextScope();
            byId('instructions-scope').textContent = `Allowed scope '${allowedScope}' | Memory scope '${memoryScope}'`;
            renderPatterns(byId('instruction-pattern-list'), result.patterns || [], 'allow');
            renderPatterns(byId('instruction-memory-pattern-list'), result.memoryPatterns || [], 'memory');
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

    async function addPattern(type) {
        const input = byId(type === 'allow' ? 'instruction-pattern' : 'instruction-memory-pattern');
        const pattern = input.value.trim();
        if (!pattern) return;
        if (await reloadAfter('append', { type, pattern }, `Added ${pattern} to ${type === 'allow' ? 'allow list' : 'memory'}.`)) {
            input.value = '';
        }
    }
    async function changeSelectedPatterns(disabled, type) {
        const selected = selectedPatterns[type];
        const listId = type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list';
        const rows = [...byId(listId).children].filter((row) =>
            selected.has(row.dataset.pattern) && row.dataset.commented !== 'true' &&
            (row.dataset.disabled === 'true') !== disabled);
        if (!rows.length || busy) return;
        const patterns = rows.map((row) => row.dataset.pattern);
        const failures = [];
        busy = true;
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
        busy = false;
        loaded = false;
        await loadInstructions();
        if (failures.length) setStatus(`Unable to update patterns: ${failures.join('; ')}`, true);
        else setStatus(`${disabled ? 'Disabled' : 'Enabled'} ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}.`);
    }
    async function removeSelectedPatterns(type) {
        const selected = selectedPatterns[type];
        const patterns = [...selected];
        if (!patterns.length || busy) return;
        const list = byId(type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list');
        [...list.children].filter((row) => selected.has(row.dataset.pattern)).forEach((row) => row.remove());
        selected.clear();
        syncSelectionActions(type);
        busy = true;
        const failures = [];
        for (let index = 0; index < patterns.length; index++) {
            updateBatchStatus('Removing', type, patterns.length, index);
            try { await request(type === 'allow' ? 'disable' : 'forget', { type, pattern: patterns[index] }); }
            catch (error) { failures.push(`${patterns[index]}: ${error.message || error}`); }
            updateBatchStatus('Removing', type, patterns.length, index + 1);
        }
        busy = false;
        loaded = false;
        await loadInstructions();
        if (failures.length) setStatus(`Unable to remove patterns: ${failures.join('; ')}`, true);
        else setStatus(`Removed ${patterns.length} ${type} pattern${patterns.length === 1 ? '' : 's'}.`);
    }

    document.addEventListener('maia:panel-open', (event) => {
        if (event.detail?.id === 'instructions' && !loaded) void loadInstructions();
    });
    window.maiaUi.bindBusyClick(byId('instruction-pattern-add'), () => addPattern('allow'), {
        busyText: 'Adding allow pattern\u2026', onError: (error) => setStatus(error.message, true)
    });
    window.maiaUi.bindBusyClick(byId('instruction-memory-add'), () => addPattern('memory'), {
        busyText: 'Adding memory pattern\u2026', onError: (error) => setStatus(error.message, true)
    });
    for (const [id, type] of [['instruction-pattern', 'allow'], ['instruction-memory-pattern', 'memory']]) {
        byId(id)?.addEventListener('keydown', (event) => {
            if (event.key === 'Enter') { event.preventDefault(); void enqueuePanelAction(() => addPattern(type), `Adding ${type} pattern`); }
        });
    }
    for (const type of ['allow', 'memory']) {
        const prefix = type === 'memory' ? 'instruction-memory' : 'instruction';
        const listId = type === 'memory' ? 'instruction-memory-pattern-list' : 'instruction-pattern-list';
        byId(`${prefix}-select-all`)?.addEventListener('change', (event) => {
            for (const row of byId(listId).children) {
                const checkbox = row.querySelector('.item-selector');
                if (!checkbox) continue;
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
            clearQueue: action === 'clear' || action === 'delete',
            busyText: `Updating ${type} settings\u2026`, onError: (error) => setStatus(error.message, true)
        });
    }
    window.maiaUi.bindBusyClick(byId('instructions-refresh'), async () => {
        await request('refresh');
        loaded = false;
        await loadInstructions();
    }, { busyText: 'Refreshing instructions\u2026', onError: (error) => setStatus(error.message, true) });
    window.maiaUi.bindBusyClick = originalBindBusyClick;
})();
