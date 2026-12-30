<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 */
?>
<header class="panel-content-header">
    <h2>Instructions</h2>
    <button id="instructions-refresh" class="small-action" type="button" title="Refresh instructions" aria-label="Refresh instructions">&#x21BB;</button>
</header>
<p id="instructions-scope" class="muted">Instruction scope</p>
<p id="instructions-status" class="status" role="status" aria-live="polite"></p>

<section aria-labelledby="instruction-allow-heading">
    <h3 id="instruction-allow-heading">Allow</h3>
    <p class="muted">Allowed instruction names and descriptions may be shown to the AI. Allowing an instruction does not load its contents.</p>
    <div class="inline-form">
        <label class="visually-hidden" for="instruction-pattern">Add allowed instruction name or pattern</label>
        <input id="instruction-pattern" type="text" autocomplete="off" placeholder="Instruction name or pattern, e.g. coding-*">
        <button id="instruction-enable-input" type="button" title="Enable matching patterns" aria-label="Enable matching patterns" hidden>&#x25B6;</button>
        <button id="instruction-disable-input" type="button" title="Disable matching patterns" aria-label="Disable matching patterns" hidden>&#x23F8;</button>
        <button id="instruction-remove-input" type="button" title="Remove matching patterns" aria-label="Remove matching patterns" hidden>&#x00D7;</button>
        <button id="instruction-pattern-add" type="button" title="Add pattern" aria-label="Add pattern">+</button>
    </div>
    <div class="panel-actions">
        <button id="instruction-clear" type="button" title="Set an empty allow list for this scope; inherited patterns will be masked.">Clear</button>
        <button id="instruction-delete" type="button" title="Delete this scope's allow list; broader-scope settings will apply.">Delete</button>
        <label><input id="instruction-select-all" type="checkbox"> Select all</label>
        <button id="instruction-enable-selected" type="button" hidden>Enable selected</button>
        <button id="instruction-disable-selected" type="button" hidden>Disable selected</button>
        <button id="instruction-remove-selected" class="remove-selected" type="button" hidden>Remove selected</button>
    </div>
    <ul id="instruction-pattern-list" class="item-list" aria-label="Allowed instruction patterns"></ul>
</section>

<section aria-labelledby="instruction-memory-heading">
    <h3 id="instruction-memory-heading">Memory</h3>
    <p class="muted">Memory explicitly loads the contents of allowed instructions into the AI context. Separately, an instruction can load automatically when its autoload metadata and conditions match.</p>
    <div class="inline-form">
        <label class="visually-hidden" for="instruction-memory-pattern">Add memory instruction name or pattern</label>
        <input id="instruction-memory-pattern" type="text" autocomplete="off" placeholder="Allowed instruction name or pattern">
        <button id="instruction-memory-enable-input" type="button" title="Enable matching patterns" aria-label="Enable matching patterns" hidden>&#x25B6;</button>
        <button id="instruction-memory-disable-input" type="button" title="Disable matching patterns" aria-label="Disable matching patterns" hidden>&#x23F8;</button>
        <button id="instruction-memory-remove-input" type="button" title="Remove matching patterns" aria-label="Remove matching patterns" hidden>&#x00D7;</button>
        <button id="instruction-memory-add" type="button" title="Add pattern" aria-label="Add pattern">+</button>
    </div>
    <div class="panel-actions">
        <button id="instruction-memory-clear" type="button" title="Set an empty memory list for this scope; inherited patterns will be masked.">Clear memory</button>
        <button id="instruction-memory-delete" type="button" title="Delete this scope's memory list; broader-scope settings will apply.">Delete memory</button>
        <label><input id="instruction-memory-select-all" type="checkbox"> Select all</label>
        <button id="instruction-memory-enable-selected" type="button" hidden>Enable selected</button>
        <button id="instruction-memory-disable-selected" type="button" hidden>Disable selected</button>
        <button id="instruction-memory-remove-selected" class="remove-selected" type="button" hidden>Remove selected</button>
    </div>
    <ul id="instruction-memory-pattern-list" class="item-list" aria-label="Instruction memory patterns"></ul>
</section>

<details>
    <summary>Available instructions</summary>
    <p class="muted">Only allowed instruction names and descriptions are sent to the AI. This list is for managing instructions available on this installation.</p>
    <ul id="available-instructions-list" class="available-list available-resources-list available-instructions-list" aria-label="Available instructions">
        <li class="available-resource-heading">
            <span class="available-resource-name">Name - Description</span>
            <span>Allowed</span>
            <span>In memory</span>
        </li>
    </ul>
</details>
