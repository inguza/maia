/* Streaming message composer for a session page. */
(() => {
    'use strict';
    const form = document.querySelector('[data-session-composer]');
    if (!form) return;
    const input = form.querySelector('textarea');
    const send = form.querySelector('[data-composer-send]');
    const pause = form.querySelector('[data-composer-pause]');
    const cancel = form.querySelector('[data-composer-cancel]');
    const resume = form.querySelector('[data-composer-resume]');
    const pauseIcon = pause?.querySelector('[data-composer-pause-icon]');
    const pauseSpinner = pause?.querySelector('[data-composer-pause-spinner]');
    const cancelIcon = cancel?.querySelector('[data-composer-cancel-icon]');
    const cancelSpinner = cancel?.querySelector('[data-composer-cancel-spinner]');
    const status = form.querySelector('[data-composer-status]');
    const sessionLabel = form.querySelector('[data-composer-session]');
    const usageButton = form.querySelector('[data-composer-usage]');
    const usageToday = form.querySelector('[data-composer-usage-today]');
    const inputPercent = form.querySelector('[data-composer-input-percent]');
    const inputPercentSpinner = form.querySelector('[data-composer-input-spinner]');
    const usageDialog = document.querySelector('[data-composer-usage-dialog]');
    const usageClose = usageDialog?.querySelector('[data-composer-usage-close]');
    const usageRefresh = usageDialog?.querySelector('[data-composer-usage-refresh]');
    const usageRefreshIcon = usageRefresh?.querySelector('[data-usage-refresh-icon]');
    const usageRefreshSpinner = usageRefresh?.querySelector('[data-usage-refresh-spinner]');
    const dialogInputPercent = usageDialog?.querySelector('[data-usage-dialog-input-percent]');
    const session = String(document.body.dataset.maiaSession || '');
    let liveOutput = null;
    let sending = false;
    let sendRequestStarted = false;
    let localCancelRequested = false;
    let historyMutationInProgress = false;
    let historyOperationStatus = null;
    let sessionLockPending = true;
    let sessionLockConfirmed = false;
    let cancelPending = false;
    let pausePending = false;
    let pauseConfirmed = false;
    let pauseAvailableAfterOutput = false;
    let resumeAvailable = window.maiaSessionResumeAvailable === true;
    let heartbeatCount = 0;
    let currentStatusMessage = '';
    let currentStatusError = false;
    let currentStatusLoading = false;
    let currentRawOutputLabel = '';
    let maxInputTokens = 0;
    let lastCountedDraft = null;
    let lastInputTokenCount = null;
    let inputCountInProgress = false;
    let inputCountPending = false;
    let inputCountSpinnerRequested = false;
    let inputCountExplicitInProgress = 0;
    let inputCountRequestVersion = 0;
    let inputCountStatus = 'pending';
    let inputCountError = '';
    let usageStatus = 'pending';
    let usageError = '';
    let inputCountTimer = null;

    function updateSendDisabled() {
        send.disabled = sending || historyMutationInProgress || sessionLockPending;
        if (cancel) {
            cancel.hidden = !(sending || sessionLockConfirmed || (cancelPending && send.disabled));
            if (!send.disabled) cancelPending = false;
            cancel.disabled = cancelPending;
            if (cancelIcon) cancelIcon.hidden = cancelPending;
            if (cancelSpinner) cancelSpinner.hidden = !cancelPending;
            cancel.setAttribute('aria-label', cancelPending ? 'Cancelling send' : 'Cancel active send');
            cancel.title = cancelPending ? 'Cancelling send' : 'Cancel active send';
        }
        if (pause) {
            pause.hidden = !(sending && pauseAvailableAfterOutput && !pauseConfirmed);
            pause.disabled = pausePending || pauseConfirmed;
            if (pauseIcon) pauseIcon.hidden = pausePending;
            if (pauseSpinner) pauseSpinner.hidden = !pausePending;
            pause.setAttribute('aria-label', pausePending ? 'Pause requested' : 'Pause active send');
            pause.title = pausePending ? 'Pause requested' : 'Pause active send';
        }
        if (resume) {
            resume.hidden = !(resumeAvailable && !sending && !sessionLockPending && !sessionLockConfirmed && !historyMutationInProgress);
            resume.disabled = send.disabled || input.value.trim() !== '';
        }
    }

    cancel?.addEventListener('click', async () => {
        if (!send.disabled || cancelPending) return;
        cancelPending = true;
        updateSendDisabled();
        setStatus('Cancelling send...');
        if (!sendRequestStarted) {
            // The send handler yields once before starting fetch. If Cancel is
            // clicked during that window, do not send the request at all.
            localCancelRequested = true;
            return;
        }
        try {
            await window.maiaApi.request('/api/session/cancel', {
                method: 'POST',
                headers: { 'X-MAIA-Session': session }
            });
        } catch (error) {
            cancelPending = false;
            updateSendDisabled();
            setStatus(error instanceof Error ? error.message : 'Unable to cancel send.', true);
        }
    });

    pause?.addEventListener('click', async () => {
        if (!sending || !pauseAvailableAfterOutput || pausePending) return;
        pausePending = true;
        updateSendDisabled();
        setStatus('Pause requested...');
        try {
            const result = await window.maiaApi.request('/api/session/pause', {
                method: 'POST',
                headers: { 'X-MAIA-Session': session }
            });
            if (!pauseConfirmed) {
                setStatus(result.message || 'Pause requested; waiting for a safe boundary.');
            }
        } catch (error) {
            if (!pauseConfirmed) {
                pausePending = false;
                updateSendDisabled();
                setStatus(error instanceof Error ? error.message : 'Unable to pause send.', true);
            }
        }
    });

    window.addEventListener('maia:resume-availability', (event) => {
        resumeAvailable = event.detail?.available === true;
        updateSendDisabled();
    });

    function formatUsageTokens(value) {
        const tokens = Math.max(0, Math.floor(Number(value) || 0));
        if (tokens >= 1_000_000) return `${(tokens / 1_000_000).toFixed(tokens >= 10_000_000 ? 0 : 1)}M`;
        if (tokens >= 1_000) return `${(tokens / 1_000).toFixed(tokens >= 10_000 ? 0 : 1)}K`;
        return tokens.toLocaleString();
    }

    function setUsageDetail(name, value) {
        const node = usageDialog?.querySelector(`[data-usage-detail="${name}"]`);
        if (node) node.textContent = value;
    }

    function renderUsageSummary(data, updateInputPercent = true) {
        if (updateInputPercent) {
            maxInputTokens = Math.max(0, Number(data.max_input_tokens) || 0);
            renderInputPercent();
        }
        const sessionUsage = data.session || {};
        const todayUsage = data.today || {};
        const last = data.last;
        const categories = ['input', 'cached', 'output', 'reasoning'];
        const sameAsToday = categories.every((category) =>
            (Number(sessionUsage[category]) || 0) === (Number(todayUsage[category]) || 0));
        const sessionSection = usageDialog?.querySelector('[data-usage-section="session"]');
        const todaySection = usageDialog?.querySelector('[data-usage-section="today"]');
        const sessionTitle = usageDialog?.querySelector('[data-usage-detail="session-title"]');
        const todayInput = Number(todayUsage.input) || 0;
        const todayOutput = Number(todayUsage.output) || 0;

        if (usageToday) {
            const counts = `${formatUsageTokens(todayInput)} in / ${formatUsageTokens(todayOutput)} out`;
            usageToday.textContent = sameAsToday ? counts : `Today: ${counts}`;
        }
        if (usageButton) {
            usageButton.hidden = false;
            usageButton.setAttribute('aria-label', 'Show detailed token usage statistics');
        }
        if (sessionTitle) sessionTitle.textContent = sameAsToday ? 'Session and today' : 'Session total';
        if (todaySection) todaySection.hidden = sameAsToday;
        if (sessionSection) sessionSection.hidden = false;

        for (const period of ['session', 'today']) {
            const usage = period === 'session' ? sessionUsage : todayUsage;
            for (const category of categories) {
                setUsageDetail(`${period}-${category}`, `${Number(usage[category]) || 0}`);
            }
        }
        if (last) {
            setUsageDetail('latest-info', `${last.timestamp || ''} | ${last.model || ''} | ${last.api_type || ''}`);
            for (const category of categories) {
                setUsageDetail(`latest-${category}`, `${Number(last[category]) || 0}`);
            }
        } else {
            setUsageDetail('latest-info', 'No usage recorded yet.');
            for (const category of categories) setUsageDetail(`latest-${category}`, '--');
        }
    }

    function renderInputPercent(error = '') {
        if (error) inputCountError = error;
        const hasCount = lastInputTokenCount !== null;
        const hasLimit = maxInputTokens > 0;
        const pending = inputCountStatus === 'pending' || usageStatus === 'pending';
        const percent = hasCount && hasLimit
            ? `[${Math.round(100 * lastInputTokenCount / maxInputTokens)}%]`
            : (pending ? '[?%]' : '[--%]');
        const title = inputCountError || usageError || (hasCount && hasLimit
            ? `${lastInputTokenCount.toLocaleString()} input tokens / ${maxInputTokens.toLocaleString()} configured maximum`
            : (pending ? 'Input-token statistics are pending.' : (hasLimit ? 'Input-token count unavailable.' : 'Input-token limit unavailable.')));
        for (const button of [inputPercent, dialogInputPercent]) {
            if (!button) continue;
            button.firstChild.textContent = percent;
            button.title = title;
        }
        if (inputPercent) inputPercent.setAttribute('aria-label', `${title} Click to refresh prompt input token count.`);
        setUsageDetail('input-count', hasCount ? lastInputTokenCount.toLocaleString() : '--');
        setUsageDetail('input-limit', hasLimit ? maxInputTokens.toLocaleString() : '--');
    }

    function setInputCountBusy(busy) {
        if (inputPercentSpinner) inputPercentSpinner.hidden = !busy;
        if (inputPercent) inputPercent.setAttribute('aria-busy', busy ? 'true' : 'false');
    }

    function estimatedDraftChangeTokens(before, after) {
        let prefix = 0;
        const limit = Math.min(before.length, after.length);
        while (prefix < limit && before[prefix] === after[prefix]) prefix++;
        let suffix = 0;
        while (suffix < limit - prefix && before[before.length - 1 - suffix] === after[after.length - 1 - suffix]) suffix++;
        return Math.ceil(((before.length - prefix - suffix) + (after.length - prefix - suffix)) / 4);
    }

    async function refreshInputCount(draft = input.value, force = false, showSpinner = false) {
        draft = String(draft ?? '');
        if (showSpinner) {
            inputCountSpinnerRequested = true;
            setInputCountBusy(true);
        }
        const thresholdReached = lastCountedDraft === null || estimatedDraftChangeTokens(lastCountedDraft, draft) >= 10000;
        if (!force && !thresholdReached) return;
        if (inputCountInProgress) {
            inputCountPending = inputCountPending || force || thresholdReached;
            return;
        }
        inputCountInProgress = true;
        inputCountPending = false;
        const requestVersion = ++inputCountRequestVersion;
        lastCountedDraft = draft;
        setInputCountBusy(inputCountSpinnerRequested || inputCountExplicitInProgress > 0);
        const controller = new AbortController();
        const countTimeout = window.setTimeout(() => controller.abort(), 30000);
        try {
            const result = await window.maiaApi.request('/api/session/input-count', {
                method: 'POST',
                headers: { 'Content-Type': 'text/plain; charset=utf-8' },
                body: draft,
                signal: controller.signal
            });
            if (requestVersion === inputCountRequestVersion && draft === input.value) {
                lastInputTokenCount = Math.max(0, Number(result.input_tokens) || 0);
                inputCountStatus = 'ready';
                inputCountError = '';
                renderInputPercent();
            } else if (estimatedDraftChangeTokens(draft, input.value) >= 10000) {
                inputCountPending = true;
            }
        } catch (error) {
            console.error('Unable to count session input tokens:', error);
            const message = error?.name === 'AbortError'
                ? 'Token count timed out after 30 seconds.'
                : (error instanceof Error ? error.message : 'Unable to count input tokens.');
            if (requestVersion === inputCountRequestVersion && draft === input.value) {
                inputCountStatus = 'unavailable';
                renderInputPercent(message);
            }
        } finally {
            window.clearTimeout(countTimeout);
            inputCountInProgress = false;
            const recountNeeded = inputCountPending || estimatedDraftChangeTokens(lastCountedDraft ?? '', input.value) >= 10000;
            if (recountNeeded) {
                inputCountPending = false;
                window.clearTimeout(inputCountTimer);
                inputCountTimer = window.setTimeout(() => refreshInputCount(input.value), 500);
            } else {
                inputCountSpinnerRequested = false;
                setInputCountBusy(inputCountExplicitInProgress > 0);
            }
        }
    }

    async function refreshInputCountIndependently(draft = input.value) {
        draft = String(draft ?? '');
        const requestVersion = ++inputCountRequestVersion;
        inputCountExplicitInProgress++;
        setInputCountBusy(true);
        const controller = new AbortController();
        const countTimeout = window.setTimeout(() => controller.abort(), 30000);
        try {
            const result = await window.maiaApi.request('/api/session/input-count', {
                method: 'POST',
                headers: { 'Content-Type': 'text/plain; charset=utf-8' },
                body: draft,
                signal: controller.signal
            });
            if (requestVersion === inputCountRequestVersion && draft === input.value) {
                lastInputTokenCount = Math.max(0, Number(result.input_tokens) || 0);
                inputCountStatus = 'ready';
                inputCountError = '';
                renderInputPercent();
            }
        } catch (error) {
            console.error('Unable to refresh input-token statistics:', error);
            const message = error?.name === 'AbortError'
                ? 'Token count timed out after 30 seconds.'
                : (error instanceof Error ? error.message : 'Unable to count input tokens.');
            if (requestVersion === inputCountRequestVersion && draft === input.value) {
                inputCountStatus = 'unavailable';
                renderInputPercent(message);
            }
        } finally {
            window.clearTimeout(countTimeout);
            inputCountExplicitInProgress--;
            setInputCountBusy(inputCountExplicitInProgress > 0 || inputCountSpinnerRequested);
        }
    }

    function scheduleInputCount() {
        if (lastCountedDraft === null || estimatedDraftChangeTokens(lastCountedDraft, input.value) < 10000) return;
        window.clearTimeout(inputCountTimer);
        inputCountTimer = window.setTimeout(() => refreshInputCount(input.value), 700);
    }

    async function refreshUsageAndCount() {
        await Promise.all([
            refreshUsage(),
            refreshInputCount(input.value, true, true)
        ]);
    }

    async function refreshUsage(updateInputPercent = true) {
        if (!usageButton) return;
        try {
            const result = await window.maiaApi.request('/api/session/usage');
            usageStatus = 'ready';
            usageError = '';
            renderUsageSummary(result, updateInputPercent);
        } catch (error) {
            console.error('Unable to refresh session usage:', error);
            usageStatus = 'unavailable';
            usageError = error instanceof Error ? error.message : 'Unable to load session usage.';
            if (updateInputPercent) renderInputPercent();
            if (usageToday) usageToday.textContent = 'Usage unavailable';
            if (usageButton) {
                usageButton.hidden = false;
                usageButton.title = error instanceof Error ? error.message : 'Unable to load session usage.';
                usageButton.setAttribute('aria-label', 'Usage data is unavailable.');
            }
            const message = error instanceof Error ? error.message : 'Unable to load session usage.';
            setUsageDetail('latest-info', `Unable to load usage statistics: ${message}`);
        }
    }

    usageButton?.addEventListener('click', () => {
        if (usageDialog && !usageDialog.open) usageDialog.showModal();
    });
    inputPercent?.addEventListener('click', () => {
        // A manual refresh must issue its own request immediately instead of
        // waiting behind an automatic count already in progress.
        void refreshInputCountIndependently(input.value);
    });
    input.addEventListener('input', () => {
        scheduleInputCount();
        updateSendDisabled();
    });

    usageRefresh?.addEventListener('click', async () => {
        // Refresh session-usage statistics only. Prompt token counting is a
        // separate, slower operation and is intentionally not part of this button.
        usageRefresh.disabled = true;
        usageRefresh.setAttribute('aria-busy', 'true');
        if (usageRefreshIcon) usageRefreshIcon.hidden = true;
        if (usageRefreshSpinner) usageRefreshSpinner.hidden = false;
        try {
            await refreshUsage(false);
        } finally {
            usageRefresh.disabled = false;
            usageRefresh.setAttribute('aria-busy', 'false');
            if (usageRefreshIcon) usageRefreshIcon.hidden = false;
            if (usageRefreshSpinner) usageRefreshSpinner.hidden = true;
        }
    });
    usageClose?.addEventListener('click', () => usageDialog.close());
    usageDialog?.addEventListener('click', (event) => {
        if (event.target === usageDialog) usageDialog.close();
    });

    window.addEventListener('maia:history-mutation', (event) => {
        historyMutationInProgress = event.detail?.busy === true;
        updateSendDisabled();
        if (!historyMutationInProgress && !sending) refreshInputCount(input.value, true);
    });
    window.addEventListener('maia:history-operation-status', (event) => {
        const detail = event.detail || {};
        if (detail.busy === true) {
            historyOperationStatus = {
                message: String(detail.message || ''),
                loading: detail.loading !== false
            };
            renderStatus();
            return;
        }
        historyOperationStatus = null;
        if (detail.message) setStatus(String(detail.message), detail.error === true);
        else renderStatus();
    });
    window.addEventListener('maia:context-changed', () => {
        if (sending) return;
        refreshUsageAndCount();
    });
    if (sessionLabel) sessionLabel.textContent = session;

    function beginRawOutput() {
        const section = document.createElement('details');
        section.className = 'session-history-raw-output-item session-history-live-output';
        section.open = true;
        const heading = document.createElement('summary');
        heading.textContent = 'Raw output';
        const waiting = document.createElement('div');
        waiting.className = 'session-history-live-output-waiting';
        const spinner = document.createElement('span');
        spinner.className = 'spinner';
        spinner.setAttribute('aria-hidden', 'true');
        const label = document.createElement('span');
        label.textContent = 'Waiting for response...';
        waiting.append(spinner, label);
        const pre = document.createElement('pre');
        pre.className = 'session-history-raw-output-content';
        rawOutputFollowPaused.set(pre, false);
        rawOutputLastScrollTops.set(pre, pre.scrollTop);
        pre.addEventListener('scroll', () => {
            const currentScrollTop = pre.scrollTop;
            const previousScrollTop = rawOutputLastScrollTops.get(pre) ?? currentScrollTop;
            const nearBottom = rawOutputIsNearBottom(pre);
            if (currentScrollTop < previousScrollTop || !nearBottom) {
                rawOutputFollowPaused.set(pre, true);
                noteRawOutputInteraction(pre);
            } else if (currentScrollTop > previousScrollTop && nearBottom) {
                rawOutputFollowPaused.set(pre, false);
            }
            rawOutputLastScrollTops.set(pre, currentScrollTop);
        }, { passive: true });
        section.append(heading, pre, waiting);
        liveOutput = { section, waiting, label, pre, received: false };
        return section;
    }

    function selectedWithin(node) {
        const selection = document.getSelection();
        return Boolean(node && selection && !selection.isCollapsed &&
            (node.contains(selection.anchorNode) || node.contains(selection.focusNode)));
    }

    let rawOutputPointerSelecting = false;
    const rawOutputScrollVersions = new WeakMap();
    const rawOutputFollowPaused = new WeakMap();
    const rawOutputLastScrollTops = new WeakMap();
    function rawOutputIsNearBottom(pre) {
        return pre.scrollHeight - pre.clientHeight - pre.scrollTop <= 32;
    }
    function rawOutputScrollVersion(pre) {
        return rawOutputScrollVersions.get(pre) || 0;
    }
    function noteRawOutputInteraction(pre) {
        rawOutputScrollVersions.set(pre, rawOutputScrollVersion(pre) + 1);
    }
    function rawOutputFromEvent(event) {
        return event.target instanceof Element
            ? event.target.closest('.session-history-raw-output-content')
            : null;
    }
    document.addEventListener('pointerdown', (event) => {
        const pre = rawOutputFromEvent(event);
        if (!pre) return;
        noteRawOutputInteraction(pre);
        if (event.isPrimary && event.button === 0) rawOutputPointerSelecting = true;
    });
    document.addEventListener('wheel', (event) => {
        const pre = rawOutputFromEvent(event);
        if (!pre) return;
        noteRawOutputInteraction(pre);
        if (event.deltaY < 0) {
            // Preserve the reader's intent even if the panel cannot move yet.
            rawOutputFollowPaused.set(pre, true);
        } else if (event.deltaY > 0 && rawOutputIsNearBottom(pre)) {
            rawOutputFollowPaused.set(pre, false);
        }
    }, { passive: true });
    const endRawOutputPointerSelection = () => {
        // Let the browser establish the final Selection before allowing follow-scroll again.
        window.setTimeout(() => { rawOutputPointerSelecting = false; }, 0);
    };
    window.addEventListener('pointerup', endRawOutputPointerSelection);
    window.addEventListener('pointercancel', endRawOutputPointerSelection);

    function hasRawOutputSelection() {
        const selection = document.getSelection();
        if (!selection || selection.isCollapsed) return false;
        return Array.from(document.querySelectorAll('.session-history-raw-output-content')).some((pre) =>
            pre.contains(selection.anchorNode) || pre.contains(selection.focusNode));
    }

    function shouldFollowRawOutput(pre) {
        // Follow only if the reader was already at the bottom. Scrolling up to
        // inspect earlier output hands scroll control back to the user.
        if (rawOutputPointerSelecting || hasRawOutputSelection() || rawOutputFollowPaused.get(pre) === true) return false;
        return rawOutputIsNearBottom(pre);
    }

    const rawOutputScrollFrames = new WeakMap();
    function followRawOutput(pre, interactionVersion = rawOutputScrollVersion(pre)) {
        const previousFrame = rawOutputScrollFrames.get(pre);
        if (previousFrame !== undefined) window.cancelAnimationFrame(previousFrame);
        const frame = window.requestAnimationFrame(() => {
            rawOutputScrollFrames.delete(pre);
            // Recheck at paint time: the user may have started selecting or
            // manually scrolling since the chunk arrived.
            if (!pre.isConnected || rawOutputPointerSelecting || hasRawOutputSelection() ||
                rawOutputFollowPaused.get(pre) === true ||
                rawOutputScrollVersion(pre) !== interactionVersion) return;
            pre.scrollTop = pre.scrollHeight;
        });
        rawOutputScrollFrames.set(pre, frame);
    }

    function preserveViewport(operation) {
        if (window.maiaSessionViewport?.preserve) return window.maiaSessionViewport.preserve(operation);
        return operation();
    }

    const pendingFinalOutputs = new Set();
    function flushPendingFinalOutputs() {
        for (const pending of pendingFinalOutputs) {
            if (selectedWithin(pending.pre)) continue;
            pendingFinalOutputs.delete(pending);
            preserveViewport(() => renderFinalOutput(pending.pre, pending.output));
        }
    }
    document.addEventListener('selectionchange', flushPendingFinalOutputs);

    function appendRawOutputChunk(chunk) {
        if (!liveOutput) beginRawOutput();
        if (!chunk) return;
        const pre = liveOutput.pre;
        const follow = shouldFollowRawOutput(pre);
        const interactionVersion = rawOutputScrollVersion(pre);
        preserveViewport(() => {
            if (!liveOutput.received) {
                liveOutput.received = true;
                setRawOutputLabel('Receiving data...');
            }
            pre.appendChild(document.createTextNode(chunk));
            if (follow) followRawOutput(pre, interactionVersion);
        });
    }

    function renderFinalOutput(pre, output) {
        const follow = shouldFollowRawOutput(pre);
        const interactionVersion = rawOutputScrollVersion(pre);
        pre.replaceChildren();
        if (output === '') {
            pre.textContent = '(No output received.)';
            if (follow) followRawOutput(pre, interactionVersion);
            return;
        }
        const pattern = /\[ERROR\]/g;
        const firstVisibleCharacter = output.search(/\S/);
        let offset = 0;
        let match;
        while ((match = pattern.exec(output)) !== null) {
            if (match.index > offset) pre.appendChild(document.createTextNode(output.slice(offset, match.index)));
            const marker = document.createElement('span');
            marker.className = match.index === firstVisibleCharacter
                ? 'session-composer-output-error-leading'
                : 'session-composer-output-error-later';
            marker.textContent = match[0];
            pre.appendChild(marker);
            offset = match.index + match[0].length;
        }
        if (offset < output.length) pre.appendChild(document.createTextNode(output.slice(offset)));
        if (follow) followRawOutput(pre, interactionVersion);
    }

    function finishRawOutput(output) {
        if (!liveOutput) beginRawOutput();
        const firstLine = String(output).split(/\r?\n/, 1)[0].trimStart();
        if (firstLine.startsWith('[ERROR]')) {
            liveOutput.section.dataset.leadingError = 'true';
            liveOutput.section.open = true;
        }
        if (selectedWithin(liveOutput.pre)) {
            pendingFinalOutputs.add({ pre: liveOutput.pre, output });
        } else {
            preserveViewport(() => renderFinalOutput(liveOutput.pre, output));
        }
        liveOutput.waiting.hidden = true;
        liveOutput.section.classList.remove('session-history-live-output');
        liveOutput = null;
    }

    function withHeartbeatDots(message) {
        return heartbeatCount > 0 && message ? `${message} ${'.'.repeat(heartbeatCount)}` : message;
    }

    function renderStatus() {
        const message = historyOperationStatus?.message ?? currentStatusMessage;
        const error = historyOperationStatus ? historyOperationStatus.error === true : currentStatusError;
        const loading = historyOperationStatus ? historyOperationStatus.loading : currentStatusLoading;
        const displayedMessage = withHeartbeatDots(message);
        if (error) {
            window.maiaUi.setStatus(status, displayedMessage, { error: true });
        } else if (message && loading) {
            window.maiaUi.setLoadingStatus(status, displayedMessage);
        } else {
            window.maiaUi.setStatus(status, displayedMessage);
        }
    }

    function setStatus(message, error = false, loading = !error) {
        currentStatusMessage = message;
        currentStatusError = error;
        currentStatusLoading = loading;
        renderStatus();
    }

    function setRawOutputLabel(message) {
        currentRawOutputLabel = message;
        if (liveOutput) liveOutput.label.textContent = withHeartbeatDots(message);
    }

    function resetHeartbeatDots() {
        heartbeatCount = 0;
        if (currentStatusMessage) setStatus(currentStatusMessage, currentStatusError);
        if (currentRawOutputLabel) setRawOutputLabel(currentRawOutputLabel);
    }

    async function waitForSessionUnlock() {
        if (!session) {
            sessionLockPending = false;
            updateSendDisabled();
            return;
        }
        sessionLockPending = true;
        updateSendDisabled();
        setStatus('Checking session lock...');
        let sawLocked = false;
        while (true) {
            try {
                const lockStatus = await window.maiaApi.request('/api/session/lock-status');
                if (lockStatus.locked) {
                    sessionLockConfirmed = true;
                    updateSendDisabled();
                    sawLocked = true;
                    setStatus('Waiting for the active send to finish...');
                } else {
                    sessionLockConfirmed = false;
                    updateSendDisabled();
                    if (sawLocked) {
                        setStatus('Updating conversation...');
                        const refreshed = await refreshHistory();
                        await refreshUsageAndCount();
                        if (!refreshed?.ok) {
                            setStatus('Unable to refresh conversation; retrying...');
                            await new Promise((resolve) => window.setTimeout(resolve, 10000));
                            continue;
                        }
                    }
                    sessionLockPending = false;
                    updateSendDisabled();
                    if (!sending) setStatus('');
                    return;
                }
            } catch (_) {
                setStatus('Unable to check session lock; retrying...');
            }
            await new Promise((resolve) => window.setTimeout(resolve, 10000));
        }
    }

    function dispatch(name, detail = {}) {
        window.dispatchEvent(new CustomEvent(name, { detail }));
    }

    function refreshHistory() {
        return new Promise((resolve) => {
            let settled = false;
            const finish = (result) => {
                if (settled) return;
                settled = true;
                window.clearTimeout(timeout);
                resolve(result && typeof result === 'object'
                    ? result
                    : { ok: Boolean(result), error: '' });
            };
            const timeout = window.setTimeout(() => finish({
                ok: false,
                error: 'History refresh timed out after 60 seconds.'
            }), 60000);
            dispatch('maia:history-refresh', { done: finish });
        });
    }

    async function reconcileInterruptedSend(requestWasAccepted = false) {
        let checkedUnlockedOnce = false;
        while (true) {
            let lockStatus;
            try {
                lockStatus = await window.maiaApi.request('/api/session/lock-status');
            } catch (_) {
                setStatus('Unable to check send status; retrying...');
                await new Promise((resolve) => window.setTimeout(resolve, 10000));
                continue;
            }

            if (lockStatus.locked) {
                setStatus('The send is still running...');
                await new Promise((resolve) => window.setTimeout(resolve, 10000));
                continue;
            }

            // The send endpoint acknowledges receipt just before its CLI process
            // acquires the session lock. Recheck once after startup to avoid
            // treating that brief gap as a completed send.
            if (requestWasAccepted && !checkedUnlockedOnce) {
                checkedUnlockedOnce = true;
                await new Promise((resolve) => window.setTimeout(resolve, 2000));
                continue;
            }
            break;
        }

        const refreshed = await refreshHistory();
        if (!refreshed?.ok || !refreshed.completed) dispatch('maia:send-failure-settled');
        return refreshed;
    }

    refreshUsageAndCount();
    waitForSessionUnlock();

    async function runHistoryOperation(message, operation, successHistorySelectors = '') {
        if (sending || liveOutput) {
            return { ok: false, error: 'Another send or history operation is already in progress.' };
        }
        heartbeatCount = 0;
        currentRawOutputLabel = 'Waiting for response...';
        const outputNode = beginRawOutput();
        dispatch('maia:send-start', { message, outputNode });

        let output = '';
        let result = null;
        try {
            result = await operation();
            output = String(result?.output ?? '');
            const commandOk = result?.commandOk !== false;
            const error = String(result?.error || (commandOk ? '' : 'History compaction failed.'));
            if (!commandOk && !output.trimStart().startsWith('[ERROR]')) {
                output = `[ERROR] ${error}\\n${output}`;
            }
            if (output !== '') appendRawOutputChunk(output);
            finishRawOutput(output);
            dispatch('maia:send-complete', {
                output,
                preserveUserOnMissing: true,
                ...(commandOk && successHistorySelectors ? { historySelectors: successHistorySelectors } : {})
            });
            return { ok: commandOk, error, output, result };
        } catch (error) {
            const messageText = error instanceof Error ? error.message : 'Unable to compact history.';
            output = `[ERROR] ${messageText}\\n`;
            appendRawOutputChunk(output);
            finishRawOutput(output);
            dispatch('maia:send-complete', { output, preserveUserOnMissing: true });
            return { ok: false, error: messageText, output };
        }
    }

    window.maiaSessionComposerOperations = Object.freeze({ runHistoryOperation });

    async function runSend(message, resumeRequest = false) {
        if ((!resumeRequest && !message.trim()) || !session || send.disabled) return;

        sending = true;
        pausePending = false;
        pauseConfirmed = false;
        pauseAvailableAfterOutput = false;
        sendRequestStarted = false;
        localCancelRequested = false;
        heartbeatCount = 0;
        currentRawOutputLabel = 'Waiting for response...';
        input.disabled = true;
        updateSendDisabled();
        if (resumeRequest) setStatus('Resuming unfinished turn...');
        else setStatus('Sending message...');
        const rawOutputNode = beginRawOutput();
        dispatch('maia:send-start', { message, outputNode: rawOutputNode, resume: resumeRequest });
        let output = '';
        let pendingProtocolLine = '';
        let protocolLinesRead = 0;
        let protocolError = '';
        const expectedProtocolLines = ['MAIA-REQUEST-START', 'MAIA-REQUEST-RECEIVED'];
        const heartbeatToken = `${String.fromCharCode(30)}MAIA-HEARTBEAT${String.fromCharCode(31)}`;
        let heartbeatSuffix = '';
        const stripHeartbeatTokens = (text, final = false) => {
            let remaining = heartbeatSuffix + text;
            heartbeatSuffix = '';
            let visible = '';
            let tokenIndex;
            while ((tokenIndex = remaining.indexOf(heartbeatToken)) !== -1) {
                visible += remaining.slice(0, tokenIndex);
                remaining = remaining.slice(tokenIndex + heartbeatToken.length);
                heartbeatCount += 1;
                if (currentStatusMessage) setStatus(currentStatusMessage, currentStatusError);
                if (currentRawOutputLabel) setRawOutputLabel(currentRawOutputLabel);
            }
            if (final) return visible + remaining;
            let suffixLength = 0;
            const maxSuffixLength = Math.min(remaining.length, heartbeatToken.length - 1);
            for (let length = maxSuffixLength; length > 0; length -= 1) {
                if (heartbeatToken.startsWith(remaining.slice(-length))) {
                    suffixLength = length;
                    break;
                }
            }
            if (suffixLength > 0) {
                heartbeatSuffix = remaining.slice(-suffixLength);
                remaining = remaining.slice(0, -suffixLength);
            }
            return visible + remaining;
        };
        const appendVisibleOutput = (text) => {
            if (text === '') return;
            if (!pauseAvailableAfterOutput && /\S/.test(text)) {
                pauseAvailableAfterOutput = true;
                updateSendDisabled();
            }
            if (!liveOutput || !liveOutput.received) setStatus('Receiving data...');
            output += text;
            appendRawOutputChunk(text);
            dispatch('maia:send-chunk', { chunk: text });
        };
        const appendOutput = (text) => appendVisibleOutput(stripHeartbeatTokens(text));
        const consumeResponseText = (text, final = false) => {
            pendingProtocolLine += text;
            const newlineCharacter = String.fromCharCode(10);

            while (protocolLinesRead < expectedProtocolLines.length) {
                const newline = pendingProtocolLine.indexOf(newlineCharacter);
                if (newline === -1) break;

                const line = pendingProtocolLine.slice(0, newline);
                const normalizedLine = line.endsWith(String.fromCharCode(13)) ? line.slice(0, -1) : line;
                if (normalizedLine !== expectedProtocolLines[protocolLinesRead]) {
                    protocolError = `Expected protocol line ${protocolLinesRead + 1} "${expectedProtocolLines[protocolLinesRead]}", received "${normalizedLine || '(empty line)'}".`;
                    appendOutput(pendingProtocolLine);
                    pendingProtocolLine = '';
                    protocolLinesRead = expectedProtocolLines.length;
                    return;
                }

                pendingProtocolLine = pendingProtocolLine.slice(newline + 1);
                protocolLinesRead += 1;
                if (protocolLinesRead === 1) {
                    setStatus('Message sent...');
                } else {
                    setStatus('Processing message...');
                }
            }

            if (final && protocolLinesRead < expectedProtocolLines.length) {
                protocolError = `Response ended before protocol line ${protocolLinesRead + 1} "${expectedProtocolLines[protocolLinesRead]}" was received.`;
                if (pendingProtocolLine !== '') appendOutput(pendingProtocolLine);
                pendingProtocolLine = '';
                return;
            }

            if (protocolLinesRead === expectedProtocolLines.length && pendingProtocolLine !== '') {
                appendOutput(pendingProtocolLine);
                pendingProtocolLine = '';
            } else if (final && pendingProtocolLine !== '') {
                appendOutput(pendingProtocolLine);
                pendingProtocolLine = '';
            }
        };
        try {
            // Leave a brief, rendered window for Cancel to be clicked before
            // starting the network request. A single requestAnimationFrame
            // runs before paint, so it would not reliably expose the button.
            await new Promise((resolve) => window.setTimeout(resolve, 100));
            if (localCancelRequested) {
                output = '[ERROR] Send cancelled by user.\n';
                finishRawOutput(output);
                dispatch('maia:send-failure', { output, error: 'Send cancelled by user.' });
                dispatch('maia:send-failure-settled');
                setStatus('Send cancelled by user.', true);
                return;
            }
            sendRequestStarted = true;
            const requestHeaders = {
                'Content-Type': 'text/plain; charset=utf-8',
                'X-MAIA-Session': session
            };
            let requestBody = message;
            if (resumeRequest) {
                requestHeaders['X-MAIA-Continue'] = '1';
                requestBody = '';
            }
            const response = await fetch(window.maiaApi.url('/api/send'), {
                method: 'POST',
                headers: requestHeaders,
                body: requestBody
            });
            setStatus('Receiving response...');
            setRawOutputLabel('Receiving response...');
            if (response.body) {
                const reader = response.body.getReader();
                const decoder = new TextDecoder();
                while (true) {
                    const { value, done } = await reader.read();
                    if (done) break;
                    const chunk = decoder.decode(value, { stream: true });
                    if (chunk !== '') {
                        consumeResponseText(chunk);
                    }
                }
                const finalChunk = decoder.decode();
                consumeResponseText(finalChunk, true);
            } else {
                consumeResponseText(await response.text(), true);
            }
            appendVisibleOutput(stripHeartbeatTokens('', true));
            resetHeartbeatDots();

            const leading = output.trimStart();
            const explicitError = leading.startsWith('[ERROR]')
                ? leading.split(/\r?\n/, 1)[0]
                : '';
            if (protocolError || explicitError || !response.ok) {
                const messageText = 'Send error';
                finishRawOutput(output);
                dispatch('maia:send-failure', { output, error: messageText });
                await refreshHistory();
                await refreshUsage();
                refreshInputCount(input.value, true);
                setStatus(messageText, true);
                return;
            }

            finishRawOutput(output);
            dispatch('maia:send-complete', { output });
            if (pausePending) {
                pausePending = false;
                pauseConfirmed = true;
                updateSendDisabled();
            }
            setStatus('Updating conversation...');
            const refreshed = await refreshHistory();
            await refreshUsage();
            if (refreshed?.ok) {
                if (!resumeRequest) {
                    input.value = '';
                    refreshInputCount('', true);
                }
                setStatus('');
            } else {
                const detail = refreshed?.error ? ` ${refreshed.error}` : '';
                setStatus(`The message was sent, but the conversation could not be refreshed.${detail} The raw output is preserved.`, true);
            }
        } catch (error) {
            console.error('Session send failed:', error);
            resetHeartbeatDots();
            const messageText = 'Send error';
            finishRawOutput(output);
            dispatch('maia:send-failure', { output, error: messageText });
            const refreshed = await reconcileInterruptedSend(protocolLinesRead >= expectedProtocolLines.length);
            await refreshUsage();
            if (refreshed?.ok && refreshed.completed) {
                if (!resumeRequest) {
                    input.value = '';
                    refreshInputCount('', true);
                }
                setStatus('Response completed; raw output may be incomplete.', false, false);
            } else {
                refreshInputCount(input.value, true);
                setStatus(messageText, true);
            }
        } finally {
            sending = false;
            pausePending = false;
            pauseConfirmed = false;
            pauseAvailableAfterOutput = false;
            input.disabled = false;
            updateSendDisabled();
            // Refocusing the composer can clear a document text selection and
            // trigger a deferred history render that moves the viewport.
            const selection = document.getSelection();
            if (!selection || selection.isCollapsed) input.focus({ preventScroll: true });
        }
    }

    form.addEventListener('submit', (event) => {
        event.preventDefault();
        void runSend(input.value);
    });
    resume?.addEventListener('click', () => {
        void runSend('', true);
    });
})();
