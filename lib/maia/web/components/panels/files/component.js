/* Session-scoped known-file management. */
(() => {
    'use strict';

    const root = document.querySelector('.known-files-panel');
    if (!root || !window.maiaApi || !window.maiaUi) return;

    const input = root.querySelector('#known-file-path');
    const form = root.querySelector('[data-known-files-form]');
    const status = root.querySelector('[data-known-files-role="status"]');
    const list = root.querySelector('[data-known-files-role="list"]');
    const completion = root.querySelector('[data-known-files-role="completion"]');
    const addButton = form?.querySelector('[data-known-files-action="add"]');
    const enableInputButton = form?.querySelector('[data-known-files-action="enable-input"]');
    const disableInputButton = form?.querySelector('[data-known-files-action="disable-input"]');
    const removePatternButton = form?.querySelector('[data-known-files-action="remove-pattern"]');
    const refreshButton = root.querySelector('[data-known-files-action="refresh"]');
    const clearButton = root.querySelector('[data-known-files-action="clear"]');
    const selectAllCheckbox = root.querySelector('[data-known-files-role="select-all"]');
    const enableSelectedButton = root.querySelector('[data-known-files-action="enable-selected"]');
    const disableSelectedButton = root.querySelector('[data-known-files-action="disable-selected"]');
    const removeSelectedButton = root.querySelector('[data-known-files-action="remove-selected"]');

    let candidates = [];
    let completionQuery = '';
    let completionRequest = 0;
    let completionTimer = null;
    let completionPending = false;
    const selectedFiles = new Set();
    const pendingListOperations = new Set();
    const completedListOperations = [];
    const pendingFileEffects = new Set();
    const pendingFileWarnings = new Set();
    const pendingRemovedLines = new Set();
    let finalizingListOperations = false;
    let removalRefreshTimer = null;
    let filesRefreshInProgress = false;
    let fileRefreshNeeded = false;

    function escapeRegexCharacter(character) {
        return '.^$+?()|{}[]\\'.includes(character) ? `\\${character}` : character;
    }

    function globMatches(pattern, value) {
        let expression = '^';
        for (let index = 0; index < pattern.length; index++) {
            const character = pattern[index];
            if (character === '\\' && index + 1 < pattern.length) {
                expression += escapeRegexCharacter(pattern[++index]);
            } else if (character === '*') {
                expression += '.*';
            } else if (character === '?') {
                expression += '.';
            } else if (character === '[') {
                const end = pattern.indexOf(']', index + 1);
                if (end < 0) {
                    expression += '\\[';
                    continue;
                }
                let characterClass = pattern.slice(index + 1, end);
                const negated = characterClass.startsWith('!') || characterClass.startsWith('^');
                if (negated) characterClass = characterClass.slice(1);
                if (characterClass.length === 0) {
                    expression += '\\[';
                    continue;
                }
                let classExpression = '';
                for (const member of characterClass) {
                    classExpression += member === '\\' || member === ']' || member === '^' ? `\\${member}` : member;
                }
                expression += `[${negated ? '^' : ''}${classExpression}]`;
                index = end;
            } else {
                expression += escapeRegexCharacter(character);
            }
        }
        try {
            return new RegExp(`${expression}$`).test(value);
        } catch (_) {
            return false;
        }
    }

    function filePatternMatches(path, rawPattern) {
        let pattern = rawPattern.startsWith('! ') ? rawPattern.slice(2) : rawPattern;
        pattern = pattern.split('**').join('*');
        const value = rawPattern.includes(':') || rawPattern.includes('|')
            ? path
            : path.split(/[:|]/, 1)[0];
        return globMatches(pattern, value);
    }

    function matchingInputRows(targetDisabled = null) {
        const patterns = parsePaths(input.value);
        return [...list.children].filter((row) => {
            if (row.hidden || row.classList.contains('is-pending') || row.dataset.commented === 'true' ||
                (targetDisabled !== null && (row.dataset.disabled === 'true') === targetDisabled)) return false;
            return patterns.some((pattern) => filePatternMatches(row.dataset.file, pattern));
        });
    }

    function matchingInputPaths(targetDisabled) {
        return [...new Set(matchingInputRows(targetDisabled).map((row) => row.dataset.file))];
    }

    function syncInputActions() {
        enableInputButton.hidden = matchingInputRows(false).length === 0;
        disableInputButton.hidden = matchingInputRows(true).length === 0;
        removePatternButton.hidden = matchingInputRows().length === 0;
    }

    function syncSelectionActions() {
        const rows = [...list.children];
        const present = new Set(rows.map((row) => row.dataset.sourceLine));
        for (const sourceLine of selectedFiles) if (!present.has(sourceLine)) selectedFiles.delete(sourceLine);
        const selectableRows = rows.filter((row) => !row.classList.contains('is-pending'));
        const selectedRows = selectableRows.filter((row) => selectedFiles.has(row.dataset.sourceLine));
        selectAllCheckbox.checked = selectableRows.length > 0 && selectedRows.length === selectableRows.length;
        selectAllCheckbox.indeterminate = selectedRows.length > 0 && selectedRows.length < selectableRows.length;
        root.querySelector('[data-known-files-action="remove-selected"]').hidden = selectedRows.length === 0;
        const visibleRows = rows.filter((row) => !row.hidden);
        const activeRows = visibleRows.filter((row) => row.dataset.commented !== 'true');
        enableInputButton.hidden = !activeRows.some((row) => row.dataset.disabled === 'true');
        disableInputButton.hidden = !activeRows.some((row) => row.dataset.disabled !== 'true');
        removePatternButton.hidden = matchingInputRows().length === 0;
        enableSelectedButton.hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled === 'true');
        disableSelectedButton.hidden = !selectedRows.some((row) => row.dataset.commented !== 'true' && row.dataset.disabled !== 'true');
        syncInputActions();
    }

    function beginListOperation(type, label, row = null, count = 1) {
        const operation = { type, label, count, error: '', success: '' };
        pendingListOperations.add(operation);
        if (type === 'edit') {
            if (!Array.isArray(row)) selectedFiles.delete(row?.dataset.sourceLine || label);
            syncSelectionActions();
        }
        if (row) (Array.isArray(row) ? row : [row]).forEach((item) => {
            item.classList.add('is-pending');
            item.querySelectorAll('input, button').forEach((control) => { control.disabled = true; });
        });
        syncPendingStatus();
        return operation;
    }

    function syncPendingStatus() {
        const operations = [...pendingListOperations];
        const removing = operations.filter((operation) => operation.type === 'remove');
        const editing = operations.filter((operation) => operation.type === 'edit');
        const removeCount = removing.reduce((total, operation) => total + operation.count, 0);
        const editCount = editing.reduce((total, operation) => total + operation.count, 0);
        if (removeCount > 1) setLoading(`Removing ${removeCount} entries...`);
        else if (removeCount === 1) setLoading(`Removing ${removing[0].label}.`);
        else if (editCount === 1) setLoading(`Updating ${editing[0].label}...`);
        else if (editCount > 1) setLoading(`Updating ${editCount} entries...`);
    }

    async function finishListOperation(operation, error = null, success = '') {
        operation.error = error ? `${operation.label}: ${error.message || error}` : '';
        operation.success = success;
        pendingListOperations.delete(operation);
        completedListOperations.push(operation);
        fileRefreshNeeded = true;
        if (pendingListOperations.size > 0) syncPendingStatus();
    }

    function setStatus(message, error = false, warning = false) {
        window.maiaUi.setStatus(status, message, { error, warning });
        if (warning && !error) {
            const dismiss = document.createElement('button');
            dismiss.type = 'button';
            dismiss.className = 'known-files-status-dismiss';
            dismiss.textContent = '\u00D7';
            dismiss.setAttribute('aria-label', 'Dismiss warning');
            dismiss.title = 'Dismiss warning';
            dismiss.addEventListener('click', () => setStatus(''));
            status.appendChild(dismiss);
        }
    }

    function setLoading(message) {
        window.maiaUi.setLoadingStatus(status, message);
    }

    const panelMutationQueue = window.maiaPanelMutationQueue.create({
        setLoadingStatus: setLoading,
        onIdle: async () => {
            if (!fileRefreshNeeded || pendingListOperations.size > 0) return;
            fileRefreshNeeded = false;
            finalizingListOperations = true;
            const refreshed = await loadFiles();
            finalizingListOperations = false;
            const results = completedListOperations.splice(0);
            const errors = results.filter((result) => result.error).map((result) => result.error);
            if (errors.length) setStatus(`Unable to complete: ${errors.join('; ')}`, true);
            else if (pendingFileWarnings.size > 0) {
                setStatus([...pendingFileWarnings].join('\n'), false, true);
                pendingFileWarnings.clear();
            } else if (refreshed && results.length) setStatus(results.at(-1).success || '');
        }
    });
    function enqueuePanelAction(run, label, clearQueue = false) {
        return panelMutationQueue.enqueue(run, { label, clear: clearQueue });
    }
    const originalBindBusyClick = window.maiaUi.bindBusyClick;
    function bindBusyClick(button, handler, options = {}) {
        const { clearQueue = false, ...uiOptions } = options;
        return originalBindBusyClick.call(this, button,
            () => enqueuePanelAction(handler, uiOptions.busyText || button?.textContent || 'Updating tools', clearQueue),
            uiOptions);
    }

    function updateBatchStatus(action, total, completed) {
        setLoading(`${action} selected files: ${Math.max(0, total - completed)} remaining...`);
    }

    function resizeInput() {
        input.style.height = 'auto';
        const styles = window.getComputedStyle(input);
        const borders = (parseFloat(styles.borderTopWidth) || 0) + (parseFloat(styles.borderBottomWidth) || 0);
        input.style.height = `${input.scrollHeight + borders}px`;
    }

    function currentLine() {
        const value = input.value;
        const cursor = input.selectionStart ?? value.length;
        const previousNewline = cursor > 0 ? value.lastIndexOf('\n', cursor - 1) : -1;
        const start = previousNewline + 1;
        const nextNewline = value.indexOf('\n', cursor);
        const end = nextNewline < 0 ? value.length : nextNewline;
        return { value: value.slice(start, end), start, end };
    }

    function replaceCurrentLine(value) {
        const line = currentLine();
        input.value = `${input.value.slice(0, line.start)}${value}${input.value.slice(line.end)}`;
        const cursor = line.start + value.length;
        input.setSelectionRange(cursor, cursor);
        resizeInput();
        syncInputActions();
    }

    function formatFileSize(sizeBytes) {
        if (!Number.isFinite(sizeBytes) || sizeBytes < 0) return '—';
        if (sizeBytes < 1024) return `${sizeBytes} B`;
        const units = ['KB', 'MB', 'GB', 'TB'];
        let size = sizeBytes / 1024;
        let unit = units[0];
        for (let index = 1; size >= 1024 && index < units.length; index++) {
            size /= 1024;
            unit = units[index];
        }
        return `${size.toFixed(size >= 10 ? 0 : 1)} ${unit}`;
    }

    function renderFiles(entries) {
        list.replaceChildren();
        for (const entry of entries) {
            const file = typeof entry === 'string' ? entry : entry.path;
            const commented = typeof entry !== 'string' && entry.comment === true;
            const disabled = typeof entry !== 'string' && entry.disabled === true;
            const sourceLine = typeof entry === 'string'
                ? entry
                : (typeof entry.sourceLine === 'string' ? entry.sourceLine : (disabled ? `! ${file}` : file));
            const displayFile = commented ? sourceLine.replace(/^\s*#\s?/, '') : file;
            const sizeBytes = typeof entry === 'string' ? null : entry.sizeBytes;
            const row = document.createElement('li');
            row.dataset.sourceLine = sourceLine;
            row.dataset.file = displayFile;
            row.dataset.disabled = String(disabled);
            row.dataset.commented = String(commented);
            row.classList.toggle('is-inactive', commented || disabled);
            const checkbox = document.createElement('input');
            checkbox.type = 'checkbox';
            checkbox.className = 'known-files-selector';
            checkbox.checked = selectedFiles.has(sourceLine);
            checkbox.setAttribute('aria-label', `Select ${file}`);
            checkbox.addEventListener('change', () => {
                if (checkbox.disabled) return;
                if (checkbox.checked) selectedFiles.add(sourceLine);
                else selectedFiles.delete(sourceLine);
                syncSelectionActions();
            });
            const path = document.createElement('span');
            path.className = 'known-files-path';
            path.textContent = sourceLine;
            let fileLink = null;
            if (!commented && typeof entry !== 'string' && typeof entry.url === 'string') {
                fileLink = document.createElement('a');
                fileLink.className = 'known-files-open-link';
                fileLink.href = entry.url;
                fileLink.textContent = '\u2197';
                fileLink.title = `Open ${displayFile} in the workspace`;
                fileLink.setAttribute('aria-label', `Open ${displayFile} in the workspace`);
            }

            let commentStatus = null;
            if (commented) {
                commentStatus = document.createElement('span');
                commentStatus.className = 'known-files-comment-status';
                commentStatus.textContent = 'Commented out';
            }

            const size = document.createElement('span');
            size.className = 'known-files-size';
            size.textContent = formatFileSize(sizeBytes);
            size.setAttribute('aria-label', sizeBytes === null ? 'Size unavailable' : `File size ${size.textContent}`);
            const selectedLines = file.match(/:(\d+(?:-\d*)?)(?=\||$)/);
            if (selectedLines) {
                size.title = `Full-file size; not just selected lines ${selectedLines[1]}.`;
            }

            let editInput = null;
            const edit = document.createElement('button');
            edit.type = 'button';
            edit.textContent = '\u270E';
            edit.title = `Edit ${file}`;
            edit.setAttribute('aria-label', `Edit ${file}`);
            edit.hidden = commented;

            const remove = document.createElement('button');
            remove.type = 'button';
            remove.textContent = '\u00D7';
            remove.setAttribute('aria-label', `Remove pattern ${file}`);
            remove.title = `Remove pattern ${file}`;

            function cancelEditing() {
                editInput?.remove();
                editInput = null;
                row.classList.remove('is-editing');
                checkbox.hidden = false;
                path.hidden = false;
                size.hidden = false;
                edit.textContent = '\u270E';
                edit.title = `Edit ${file}`;
                edit.setAttribute('aria-label', `Edit ${file}`);
                remove.textContent = '\u00D7';
                remove.title = `Remove pattern ${file}`;
                remove.setAttribute('aria-label', `Remove pattern ${file}`);
            }

            edit.addEventListener('click', () => {
                void enqueuePanelAction(() => {
                    if (editInput) { cancelEditing(); return; }
                    selectedFiles.delete(sourceLine);
                checkbox.checked = false;
                checkbox.hidden = true;
                syncSelectionActions();
                editInput = document.createElement('input');
                editInput.type = 'text';
                editInput.className = 'item-edit-input';
                editInput.value = sourceLine;
                editInput.setAttribute('aria-label', `Edit ${file}`);
                editInput.addEventListener('keydown', (event) => {
                    if (event.key === 'Enter') { event.preventDefault(); remove.click(); }
                    if (event.key === 'Escape') { event.preventDefault(); cancelEditing(); }
                });
                path.hidden = true;
                size.hidden = true;
                row.insertBefore(editInput, path);
                row.classList.add('is-editing');
                edit.textContent = '\u21B6';
                edit.title = `Cancel editing ${file}`;
                edit.setAttribute('aria-label', `Cancel editing ${file}`);
                remove.textContent = '\u2713';
                remove.title = `Save ${file}`;
                remove.setAttribute('aria-label', `Save ${file}`);
                    editInput.focus();
                    editInput.select();
                }, `Edit ${file}`).catch((error) => setStatus(error.message || String(error), true));
            });
            remove.addEventListener('click', () => {
                if (!editInput) {
                    removeKnownFile(file, sourceLine, row);
                    return;
                }
                void enqueuePanelAction(async () => {
                    const replacement = editInput.value.trim();
                    if (!replacement) { editInput.focus(); return; }
                    if (replacement === sourceLine) { cancelEditing(); return; }
                    await editKnownFile(file, sourceLine, replacement, row);
                }, `Saving ${file}`).catch((error) => setStatus(error.message || String(error), true));
            });

            row.append(checkbox, path);
            if (fileLink) row.appendChild(fileLink);
            if (commentStatus) row.appendChild(commentStatus);
            const rowActions = document.createElement('div');
            rowActions.className = 'known-files-row-actions';
            let toggle = null;
            let uncomment = null;
            if (!commented) {
                row.appendChild(size);
                toggle = document.createElement('button');
                toggle.type = 'button';
                toggle.textContent = disabled ? '\u25B6' : '\u23F8';
                toggle.title = disabled ? `Enable ${file}` : `Disable ${file}`;
                toggle.setAttribute('aria-label', toggle.title);
                toggle.classList.add('known-files-state-toggle');
                toggle.addEventListener('click', () => toggleKnownFile(file, row.dataset.sourceLine, row.dataset.disabled === 'true', row));
                rowActions.appendChild(toggle);
            } else {
                uncomment = document.createElement('button');
                uncomment.type = 'button';
                uncomment.textContent = 'Uncomment';
                uncomment.title = `Uncomment ${displayFile}`;
                uncomment.setAttribute('aria-label', `Uncomment ${displayFile}`);
                uncomment.addEventListener('click', () => {
                    void enqueuePanelAction(() => uncommentKnownFile(displayFile, row.dataset.sourceLine, row), `Uncommenting ${displayFile}`)
                        .catch((error) => setStatus(error.message || String(error), true));
                });
                rowActions.appendChild(uncomment);
            }
            rowActions.append(edit, remove);
            row.appendChild(rowActions);
            if (window.maiaActionMenu) {
                const overflowMenu = window.maiaActionMenu.create({
                    wrapperClassName: 'known-files-overflow-menu',
                    triggerClassName: 'known-files-overflow-trigger',
                    triggerIcon: '\u2630',
                    ariaLabel: `Actions for ${displayFile}`,
                    menuLabel: `Actions for ${displayFile}`,
                    items: () => {
                        const currentDisabled = row.dataset.disabled === 'true';
                        const actions = [];
                        if (!commented) {
                            actions.push({
                                label: currentDisabled ? 'Enable' : 'Disable',
                                icon: currentDisabled ? '\u25B6' : '\u23F8',
                                run: () => toggleKnownFile(file, row.dataset.sourceLine, currentDisabled, row)
                            });
                        } else {
                            actions.push({ label: 'Uncomment', run: () => uncomment.click() });
                        }
                        actions.push(
                            { label: 'Edit', icon: '\u270E', disabled: commented, run: () => edit.click() },
                            { label: 'Remove', icon: '\u00D7', danger: true, run: () => remove.click() }
                        );
                        return actions;
                    }
                });
                row.appendChild(overflowMenu);
            }
            list.appendChild(row);
        }
        syncSelectionActions();
    }

    function collectFileEffects(result) {
        if (Array.isArray(result?.effects)) {
            for (const effect of result.effects) pendingFileEffects.add(effect);
        }
        if (Array.isArray(result?.warnings)) {
            for (const warning of result.warnings) {
                if (typeof warning === 'string' && warning.trim() !== '') pendingFileWarnings.add(warning.trim());
            }
        }
    }

    async function flushFileEffects() {
        if (pendingFileEffects.size === 0) return;
        const effects = [...pendingFileEffects];
        await window.maiaApi.request('/api/file/event', {
            method: 'POST',
            headers: { 'Content-Type': 'text/plain; charset=utf-8' },
            body: effects.join('\n')
        });
        for (const effect of effects) pendingFileEffects.delete(effect);
    }

    async function forgetRequest(patterns) {
        const result = await window.maiaApi.request('/api/file/forget', {
            method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' },
            body: Array.isArray(patterns) ? patterns.join('\n') : patterns
        });
        collectFileEffects(result);
        return result;
    }

    async function forgetPattern(pattern) {
        const operation = beginListOperation('remove', pattern);
        try {
            await forgetRequest(pattern);
            await finishListOperation(operation, null, `Removed pattern ${pattern}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    function holdRemovedLines(lines) {
        for (const line of lines) pendingRemovedLines.add(line);
    }

    function scheduleRemovalRefresh() {
        if (pendingRemovedLines.size === 0 || removalRefreshTimer !== null) return;
        removalRefreshTimer = window.setTimeout(() => {
            removalRefreshTimer = null;
            if (pendingListOperations.size > 0 || filesRefreshInProgress) {
                scheduleRemovalRefresh();
                return;
            }
            void loadFiles({ silent: true });
        }, 1500);
    }

    function removeKnownFile(file, sourceLine, row) {
        selectedFiles.delete(sourceLine);
        const operation = beginListOperation('remove', file, row);
        row.hidden = true;
        syncSelectionActions();
        void enqueuePanelAction(async () => {
            try {
                await forgetRequest(sourceLine);
                holdRemovedLines([sourceLine]);
                await finishListOperation(operation, null, `Removed ${file}.`);
            } catch (error) {
                row.hidden = false;
                syncSelectionActions();
                await finishListOperation(operation, error);
            }
        }, `Removing ${file}`).catch(async (error) => {
            row.hidden = false;
            syncSelectionActions();
            await finishListOperation(operation, error);
        });
    }

    async function uncommentKnownFile(file, sourceLine, row) {
        const operation = beginListOperation('edit', file, row);
        try {
            collectFileEffects(await window.maiaApi.request('/api/file/add', {
                method: 'POST',
                headers: { 'Content-Type': 'text/plain; charset=utf-8' },
                body: file
            }));
            await forgetRequest(sourceLine);
            holdRemovedLines([sourceLine]);
            await finishListOperation(operation, null, `Uncommented ${file}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    function setRowDisabledState(row, file, disabled) {
        row.dataset.disabled = String(disabled);
        row.dataset.sourceLine = disabled ? `! ${file}` : file;
        row.classList.toggle('is-inactive', disabled);
        row.querySelector('.known-files-path').textContent = disabled ? `! ${file}` : file;
        syncSelectionActions();
        const toggle = row.querySelector('.known-files-state-toggle');
        if (toggle) {
            toggle.textContent = disabled ? '\u25B6' : '\u23F8';
            toggle.title = `${disabled ? 'Enable' : 'Disable'} ${file}`;
            toggle.setAttribute('aria-label', toggle.title);
        }
    }

    function toggleKnownFile(file, sourceLine, disabled, row) {
        const operation = beginListOperation('edit', file, row);
        setRowDisabledState(row, file, !disabled);
        void enqueuePanelAction(async () => {
            try {
                const replacement = disabled ? file : `! ${file}`;
                collectFileEffects(await window.maiaApi.request('/api/file/add', {
                    method: 'POST',
                    headers: { 'Content-Type': 'text/plain; charset=utf-8' },
                    body: replacement
                }));
                await finishListOperation(operation, null, `${disabled ? 'Enabled' : 'Disabled'} ${file}.`);
            } catch (error) {
                setRowDisabledState(row, file, disabled);
                await finishListOperation(operation, error);
            }
        }, `${disabled ? 'Enabling' : 'Disabling'} ${file}`).catch(async (error) => {
            setRowDisabledState(row, file, disabled);
            await finishListOperation(operation, error);
        });
    }

    async function editKnownFile(file, sourceLine, replacement, row) {
        const operation = beginListOperation('edit', file, row);
        try {
            collectFileEffects(await window.maiaApi.request('/api/file/add', { method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: replacement }));
            await forgetRequest(sourceLine);
            holdRemovedLines([sourceLine]);
            await finishListOperation(operation, null, `Updated ${file}.`);
        } catch (error) { await finishListOperation(operation, error); }
    }

    function removeSelectedFiles() {
        const rows = [...list.children].filter((row) => selectedFiles.has(row.dataset.sourceLine) && !row.classList.contains('is-pending'));
        const sourceLines = rows.map((row) => row.dataset.sourceLine);
        selectedFiles.clear();
        if (sourceLines.length === 0) {
            syncSelectionActions();
            return;
        }
        const operation = beginListOperation('remove', `${sourceLines.length} files`, rows, sourceLines.length);
        rows.forEach((row) => { row.hidden = true; });
        syncSelectionActions();
        void enqueuePanelAction(async () => {
            updateBatchStatus('Removing', sourceLines.length, 0);
            try {
                await forgetRequest(sourceLines);
                holdRemovedLines(sourceLines);
                updateBatchStatus('Removing', sourceLines.length, sourceLines.length);
                await finishListOperation(operation, null,
                    `Removed ${sourceLines.length} file${sourceLines.length === 1 ? '' : 's'}.`);
            } catch (error) {
                rows.forEach((row) => { row.hidden = false; });
                syncSelectionActions();
                await finishListOperation(operation, error);
            }
        }, 'Removing selected files...').catch(async (error) => {
            rows.forEach((row) => { row.hidden = false; });
            syncSelectionActions();
            await finishListOperation(operation, error);
        });
    }

    function changeSelectedFiles(disabled) {
        const rows = [...list.children].filter((row) => selectedFiles.has(row.dataset.sourceLine) &&
            row.dataset.commented !== 'true' && (row.dataset.disabled === 'true') !== disabled);
        if (!rows.length) return;
        const entries = rows.map((row) => ({ row, sourceLine: row.dataset.sourceLine, file: row.dataset.file, wasDisabled: row.dataset.disabled === 'true' }));
        selectedFiles.clear();
        const operation = beginListOperation('edit', `${entries.length} files`, rows, entries.length);
        entries.forEach(({ row, file }) => setRowDisabledState(row, file, disabled));
        void enqueuePanelAction(async () => {
            updateBatchStatus(disabled ? 'Disabling' : 'Enabling', entries.length, 0);
            try {
                const result = await window.maiaApi.request('/api/file/add', {
                    method: 'POST',
                    headers: { 'Content-Type': 'text/plain; charset=utf-8' },
                    body: entries.map(({ file }) => disabled ? `! ${file}` : file).join('\n')
                });
                collectFileEffects(result);
                updateBatchStatus(disabled ? 'Disabling' : 'Enabling', entries.length, entries.length);
                await finishListOperation(operation, null,
                    `${disabled ? 'Disabled' : 'Enabled'} ${entries.length} file${entries.length === 1 ? '' : 's'}.`);
            } catch (error) {
                entries.forEach(({ row, file, wasDisabled }) => setRowDisabledState(row, file, wasDisabled));
                await finishListOperation(operation, error);
            }
        }, `${disabled ? 'Disabling' : 'Enabling'} selected files...`).catch(async (error) => {
            entries.forEach(({ row, file, wasDisabled }) => setRowDisabledState(row, file, wasDisabled));
            await finishListOperation(operation, error);
        });
    }

    async function loadFiles({ silent = false } = {}) {
        if ((pendingListOperations.size > 0 && !finalizingListOperations) || filesRefreshInProgress) return false;
        filesRefreshInProgress = true;
        if (!silent) setLoading('Loading known files...');
        try {
            await flushFileEffects();
            const result = await window.maiaApi.request('/api/file/list');
            const entries = Array.isArray(result.entries)
                ? result.entries
                : (Array.isArray(result.files) ? result.files : []);
            const actualLines = new Set(entries.map((entry) => typeof entry === 'string'
                ? entry
                : (typeof entry.sourceLine === 'string' ? entry.sourceLine : entry.path)));
            for (const line of pendingRemovedLines) {
                if (!actualLines.has(line)) pendingRemovedLines.delete(line);
            }
            renderFiles(entries.filter((entry) => !pendingRemovedLines.has(typeof entry === 'string'
                ? entry
                : (typeof entry.sourceLine === 'string' ? entry.sourceLine : entry.path))));
            if (!silent) setStatus(entries.length > pendingRemovedLines.size ? '' : 'No known files.');
            return true;
        } catch (error) {
            // Keep the existing list on screen if refreshing fails.
            if (!silent) setStatus(error.message || 'Unable to load known files.', true);
            return false;
        } finally {
            filesRefreshInProgress = false;
            scheduleRemovalRefresh();
        }
    }

    function showCompletionLoading() {
        completion.replaceChildren();
        const row = document.createElement('div');
        row.className = 'file-completion-loading';
        row.setAttribute('role', 'status');
        const spinner = document.createElement('span');
        spinner.className = 'spinner';
        spinner.setAttribute('aria-hidden', 'true');
        const label = document.createElement('span');
        label.textContent = 'Loading suggestions...';
        row.append(spinner, label);
        completion.appendChild(row);
        completion.hidden = false;
    }

    function renderCompletion() {
        completion.replaceChildren();
        for (const candidate of candidates) {
            const option = document.createElement('button');
            option.type = 'button';
            option.className = 'file-completion-option';
            option.textContent = candidate;
            option.setAttribute('role', 'option');
            option.addEventListener('mousedown', (event) => {
                event.preventDefault();
                window.clearTimeout(completionTimer);
                completionRequest++;
                replaceCurrentLine(candidate);
                completionQuery = currentLine().value;
                candidates = [];
                if (candidate.endsWith('/')) {
                    completionPending = true;
                    void refreshCompletion();
                } else {
                    completionPending = false;
                    completion.hidden = true;
                }
                input.focus();
            });
            completion.appendChild(option);
        }
        completion.hidden = candidates.length === 0;
    }

    function commonPrefix(values) {
        if (values.length === 0) return '';
        let prefix = values[0];
        for (const value of values.slice(1)) {
            let length = 0;
            while (length < prefix.length && length < value.length && prefix[length] === value[length]) {
                length++;
            }
            prefix = prefix.slice(0, length);
        }
        return prefix;
    }

    async function refreshCompletion() {
        const value = currentLine().value;
        const requestId = ++completionRequest;
        completionQuery = value;
        completionPending = true;
        showCompletionLoading();
        try {
            const result = await window.maiaApi.request(`/api/file/complete?path=${encodeURIComponent(value)}`);
            if (requestId !== completionRequest || currentLine().value !== value) return;
            candidates = Array.isArray(result.candidates) ? result.candidates : [];
            renderCompletion();
        } catch (_) {
            if (requestId === completionRequest) {
                candidates = [];
                completion.hidden = true;
            }
        } finally {
            if (requestId === completionRequest) completionPending = false;
        }
    }

    function completePath() {
        const line = currentLine();
        if (candidates.length === 0 || completionQuery !== line.value) return;
        const value = candidates.length === 1 ? candidates[0] : commonPrefix(candidates);
        if (value && value !== line.value) {
            replaceCurrentLine(value);
            window.clearTimeout(completionTimer);
            void refreshCompletion();
        }
        input.focus();
    }

    input.addEventListener('input', () => {
        resizeInput();
        syncInputActions();
        completionRequest++;
        candidates = [];
        completionQuery = currentLine().value;
        completionPending = true;
        showCompletionLoading();
        window.clearTimeout(completionTimer);
        completionTimer = window.setTimeout(() => void refreshCompletion(), 100);
    });

    input.addEventListener('keydown', (event) => {
        if (event.key === 'Tab' && (currentLine().value === '' || completionPending ||
            (completionQuery === currentLine().value && candidates.length > 0))) {
            event.preventDefault();
            window.clearTimeout(completionTimer);
            const value = currentLine().value;
            if (completionQuery === value && candidates.length > 0) {
                completePath();
            } else {
                void refreshCompletion().then(() => {
                    if (currentLine().value === value) completePath();
                });
            }
        } else if (event.key === 'Escape') {
            completion.hidden = true;
        }
    });

    input.addEventListener('blur', () => {
        window.setTimeout(() => { completion.hidden = true; }, 100);
    });

    function parsePaths(value) {
        return value.split(/\r\n|\n|\r/).map((path) => path.trim()).filter(Boolean);
    }

    async function addKnownFiles(paths, disabled = false) {
        let addedFileCount = 0;
        const entries = paths.map((path) => disabled
            ? (path.startsWith('! ') ? path : `! ${path}`)
            : (path.startsWith('! ') ? path.slice(2) : path));
        const action = disabled ? 'Disabling' : 'Adding';
        setLoading(paths.length === 1 ? `${action} ${paths[0]}...` : `${action} ${paths.length} entries...`);
        try {
            const result = await window.maiaApi.request('/api/file/add', {
                method: 'POST',
                headers: { 'Content-Type': 'text/plain; charset=utf-8' },
                body: entries.join('\n')
            });
            collectFileEffects(result);
            addedFileCount = Array.isArray(result.paths) ? result.paths.length : paths.length;
            for (const line of entries) pendingRemovedLines.delete(line);
            input.value = '';
            resizeInput();
            candidates = [];
            completion.hidden = true;
            completionPending = false;
            fileRefreshNeeded = true;
            const verb = disabled ? 'Disabled' : 'Added';
            setStatus(paths.length === 1 && addedFileCount === 1
                ? `${verb} ${paths[0]}.`
                : `${verb} ${addedFileCount} files.`);
        } catch (error) {
            input.value = paths.join('\n');
            resizeInput();
            candidates = [];
            completion.hidden = true;
            completionPending = false;
            completionQuery = currentLine().value;
            fileRefreshNeeded = true;
            const progress = addedFileCount > 0
                ? ` ${disabled ? 'Disabled' : 'Added'} ${addedFileCount} files before the error.`
                : '';
            setStatus(`${error.message || (disabled ? 'Unable to disable files.' : 'Unable to add files.')}${progress}`, true);
        }
    }

    function addPaths(paths) {
        paths = paths.map((path) => String(path).trim()).filter(Boolean);
        if (paths.length === 0) {
            setStatus('Drop workspace-relative paths or enter them in the Files panel, one per line.', true);
            return;
        }
        const busyText = paths.length === 1 ? 'Adding file...' : `Adding ${paths.length} files...`;
        void enqueuePanelAction(() => window.maiaUi.runBusy(addButton, busyText, () => addKnownFiles(paths)), busyText)
            .catch((error) => setStatus(error.message || 'Unable to add files.', true));
    }

    function setInputPathsDisabled(disabled) {
        const paths = matchingInputPaths(disabled);
        if (paths.length === 0) {
            setStatus(`Enter paths that are currently ${disabled ? 'enabled' : 'disabled'} in the file list to ${disabled ? 'disable' : 'enable'}.`, true);
            input.focus();
            return;
        }
        const label = disabled ? 'Disabling files...' : 'Enabling files...';
        void enqueuePanelAction(() => addKnownFiles(paths, disabled), label)
            .catch((error) => setStatus(error.message || label, true));
    }

    function hasDropData(dataTransfer) {
        const types = Array.from(dataTransfer?.types || []);
        return types.includes('Files') || types.includes('text/plain') ||
            types.includes('application/x-maia-workspace-paths+json');
    }

    function droppedPaths(dataTransfer) {
        const multiPathData = dataTransfer.getData('application/x-maia-workspace-paths+json');
        if (multiPathData) {
            try {
                const paths = JSON.parse(multiPathData);
                if (Array.isArray(paths)) {
                    const validPaths = paths.filter((path) => typeof path === 'string' && path.trim() !== '');
                    if (validPaths.length > 0) return validPaths.map((path) => path.trim());
                }
            } catch (_) {
                // Fall back to plain text when custom drag data is unavailable or invalid.
            }
        }

        const text = dataTransfer.getData('text/plain').trim();
        if (text) return parsePaths(text);

        return Array.from(dataTransfer.files || [])
            .map((file) => file.webkitRelativePath || file.name)
            .filter(Boolean);
    }

    let dragDepth = 0;
    root.addEventListener('dragenter', (event) => {
        if (!hasDropData(event.dataTransfer)) return;
        event.preventDefault();
        dragDepth++;
        root.classList.add('is-file-drop-target');
    });

    root.addEventListener('dragover', (event) => {
        if (!hasDropData(event.dataTransfer)) return;
        event.preventDefault();
        event.dataTransfer.dropEffect = 'copy';
    });

    root.addEventListener('dragleave', (event) => {
        if (!hasDropData(event.dataTransfer)) return;
        dragDepth = Math.max(0, dragDepth - 1);
        if (dragDepth === 0) root.classList.remove('is-file-drop-target');
    });

    root.addEventListener('drop', (event) => {
        if (!hasDropData(event.dataTransfer)) return;
        event.preventDefault();
        dragDepth = 0;
        root.classList.remove('is-file-drop-target');
        const paths = droppedPaths(event.dataTransfer);
        if (paths.length > 0) {
            window.clearTimeout(completionTimer);
            completionRequest++;
            const existingPaths = parsePaths(input.value);
            input.value = [...existingPaths, ...paths].join('\n');
            resizeInput();
            syncInputActions();
            completionQuery = currentLine().value;
            completionPending = false;
            candidates = [];
            completion.hidden = true;
            input.focus();
        }
    });

    resizeInput();

    function submitAddPaths(event) {
        event?.preventDefault();
        const paths = parsePaths(input.value);
        if (paths.length === 0) {
            setStatus('Enter one or more paths relative to the workspace root, one per line.', true);
            input.focus();
            return;
        }
        addPaths(paths);
    }

    addButton?.addEventListener('click', submitAddPaths);
    form.addEventListener('submit', submitAddPaths);
    root.querySelector('[data-known-files-action="enable-input"]')?.addEventListener('click', () => setInputPathsDisabled(false));
    root.querySelector('[data-known-files-action="disable-input"]')?.addEventListener('click', () => setInputPathsDisabled(true));

    bindBusyClick(removePatternButton, async () => {
        const rows = matchingInputRows();
        if (rows.length === 0) {
            setStatus('Enter a pattern that matches files in the list to remove.', true);
            input.focus();
            return;
        }
        const sourceLines = rows.map((row) => row.dataset.sourceLine);
        const operation = beginListOperation('remove', `${sourceLines.length} matching entries`, rows, sourceLines.length);
        rows.forEach((row) => { row.hidden = true; });
        syncSelectionActions();
        try {
            await forgetRequest(sourceLines);
            holdRemovedLines(sourceLines);
            await finishListOperation(operation, null,
                `Removed ${sourceLines.length} matching entr${sourceLines.length === 1 ? 'y' : 'ies'}.`);
            input.value = '';
            resizeInput();
            candidates = [];
            completion.hidden = true;
            completionPending = false;
        } catch (error) {
            rows.forEach((row) => { row.hidden = false; });
            syncSelectionActions();
            await finishListOperation(operation, error);
        }
    }, {
        busyText: 'Removing matching files...',
        onError: (error) => setStatus(error.message || 'Unable to remove matching files.', true)
    });

    selectAllCheckbox.addEventListener('change', () => {
        for (const row of list.children) {
            const checkbox = row.querySelector('.known-files-selector');
            if (checkbox.disabled) continue;
            checkbox.checked = selectAllCheckbox.checked;
            if (checkbox.checked) selectedFiles.add(row.dataset.sourceLine);
            else selectedFiles.delete(row.dataset.sourceLine);
        }
        syncSelectionActions();
    });

    enableSelectedButton.addEventListener('click', () => changeSelectedFiles(false));
    disableSelectedButton.addEventListener('click', () => changeSelectedFiles(true));
    removeSelectedButton.addEventListener('click', removeSelectedFiles);

    bindBusyClick(refreshButton, loadFiles, {
        busyText: 'Refreshing known files...',
        onError: (error) => setStatus(error.message || 'Unable to refresh known files.', true)
    });

    bindBusyClick(clearButton, async () => {
        setLoading('Clearing known files...');
        collectFileEffects(await window.maiaApi.request('/api/file/clear', { method: 'POST' }));
        fileRefreshNeeded = true;
        setStatus('Cleared the file list.');
    }, {
        busyText: 'Clearing file list...',
        onError: (error) => setStatus(error.message || 'Unable to clear the file list.', true)
    });

    void loadFiles();
})();
