<section class="known-files-panel">
    <header class="known-files-header">
        <h2>Files</h2>
        <button type="button" data-known-files-action="refresh" aria-label="Refresh known files">&#x21BB;</button>
    </header>
    <div class="known-files-add" data-known-files-form>
        <label class="visually-hidden" for="known-file-path">File paths to add, one per line, or a pattern to remove</label>
        <textarea id="known-file-path" rows="1" autocomplete="off" placeholder="Path(s), one per line, relative to workspace root"></textarea>
        <div class="known-files-completion" data-known-files-role="completion" role="listbox" hidden></div>
        <button type="button" data-known-files-action="enable-input" title="Enable paths" aria-label="Enable paths" hidden>&#x25B6;</button>
        <button type="button" data-known-files-action="disable-input" title="Disable paths" aria-label="Disable paths" hidden>&#x23F8;</button>
        <button type="button" data-known-files-action="remove-pattern" title="Remove pattern" aria-label="Remove pattern" hidden>&#x00D7;</button>
        <button type="button" data-known-files-action="add" title="Add paths" aria-label="Add paths">+</button>
    </div>
    <div class="known-files-actions known-files-selection-actions">
        <button type="button" data-known-files-action="clear" title="Clear file list." aria-label="Clear file list.">Clear</button>
        <label><input type="checkbox" data-known-files-role="select-all"> Select all</label>
        <button type="button" data-known-files-action="enable-selected" hidden>Enable selected</button>
        <button type="button" data-known-files-action="disable-selected" hidden>Disable selected</button>
        <button type="button" data-known-files-action="remove-selected" hidden>Remove selected</button>
    </div>
    <p class="known-files-status" data-known-files-role="status" role="status"></p>
    <ul class="known-files-list" data-known-files-role="list"></ul>
</section>
