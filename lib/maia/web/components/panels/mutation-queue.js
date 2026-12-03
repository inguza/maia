/* Shared serial queue for mutations initiated from panels. */
(() => {
    'use strict';

    window.maiaPanelMutationQueue = {
        create({ setLoadingStatus } = {}) {
            const pending = [];
            let running = false;
            let sequence = 0;

            async function drain() {
                if (running) return;
                running = true;
                while (pending.length) {
                    const item = pending.shift();
                    if (setLoadingStatus) setLoadingStatus(item.label);
                    try { item.resolve(await item.run()); }
                    catch (error) { item.reject(error); }
                }
                running = false;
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

            return { enqueue };
        }
    };
})();
