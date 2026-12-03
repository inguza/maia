/* Shared serial queue for mutations initiated from panels. */
(() => {
    'use strict';

    window.maiaPanelMutationQueue = {
        create({ setLoadingStatus, onIdle, idleDelay = 200 } = {}) {
            const pending = [];
            let running = false;
            let sequence = 0;

            async function drain() {
                if (running) return;
                running = true;
                try {
                    while (true) {
                        while (pending.length) {
                            const item = pending.shift();
                            if (setLoadingStatus) setLoadingStatus(item.label);
                            try { item.resolve(await item.run()); }
                            catch (error) { item.reject(error); }
                        }
                        if (typeof onIdle !== 'function') break;
                        await new Promise((resolve) => window.setTimeout(resolve, idleDelay));
                        if (pending.length) continue;
                        await onIdle();
                        if (!pending.length) break;
                    }
                } finally {
                    running = false;
                }
                if (pending.length) void drain();
            }

            function enqueue(run, { label = 'Updating panel', clear = false } = {}) {
                if (clear) {
                    for (const item of pending.splice(0)) item.resolve(false);
                }
                return new Promise((resolve, reject) => {
                    const item = { id: ++sequence, run, resolve, reject, label };
                    if (pending.length || running) {
                        if (setLoadingStatus) setLoadingStatus(`Queued: ${label} (${pending.length + (running ? 1 : 0)} ahead)...`);
                    }
                    if (clear) pending.unshift(item);
                    else pending.push(item);
                    void drain();
                });
            }

            return { enqueue, isBusy: () => running || pending.length > 0 };
        }
    };
})();
