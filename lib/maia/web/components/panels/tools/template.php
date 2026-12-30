<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 * Commercial licensing is available separately.
 */
?>
<header class="panel-content-header">
    <h2>Tools</h2>
    <button id="tools-refresh" class="small-action" type="button" title="Refresh tools" aria-label="Refresh tools">&#x21BB;</button>
</header>
<p id="tools-scope" class="muted">Home tool scope</p>
<div class="inline-form">
    <label class="visually-hidden" for="tool-pattern">Add tool pattern</label>
    <input id="tool-pattern" type="text" autocomplete="off" placeholder="Tool pattern, e.g. * or *:write">
    <button id="tool-enable-input" type="button" title="Enable matching patterns" aria-label="Enable matching patterns" hidden>&#x25B6;</button>
    <button id="tool-disable-input" type="button" title="Disable matching patterns" aria-label="Disable matching patterns" hidden>&#x23F8;</button>
    <button id="tool-remove-input" type="button" title="Remove matching patterns" aria-label="Remove matching patterns" hidden>&#x00D7;</button>
    <button id="tool-pattern-add" type="button" title="Add pattern" aria-label="Add pattern">+</button>
</div>
<div class="panel-actions">
    <button id="tool-clear" type="button">Clear</button>
    <button id="tool-delete" type="button" hidden>Delete</button>
    <label><input id="tool-select-all" type="checkbox"> Select all</label>
    <button id="tool-enable-selected" type="button" hidden>Enable selected</button>
    <button id="tool-disable-selected" type="button" hidden>Disable selected</button>
    <button id="tool-remove-selected" class="remove-selected" type="button" hidden>Remove selected</button>
</div>
<p id="tools-status" class="status" role="status" aria-live="polite"></p>
<ul id="tool-pattern-list" class="item-list" aria-label="Allowed tool patterns"></ul>
<details>
    <summary>Available tools</summary>
    <ul id="available-tools-list" class="available-list available-resources-list" aria-label="Available tools">
        <li class="available-resource-heading">
            <span class="available-resource-name">Name - Description</span>
            <span>Effect</span>
            <span>Allowed</span>
            <span>In memory</span>
        </li>
    </ul>
</details>
