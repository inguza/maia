<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 */
?>
<div class="approvals-header">
    <h2>Approvals</h2>
    <button id="approvals-refresh" class="small-action" type="button" title="Refresh approvals" aria-label="Refresh approvals">&#x21BB;</button>
</div>
<div class="approvals-tabs" role="tablist" aria-label="Approval types">
    <button id="approval-file-tab" class="approvals-tab" type="button" role="tab" aria-selected="true" aria-controls="approval-content" tabindex="0">File</button>
    <button id="approval-exec-tab" class="approvals-tab" type="button" role="tab" aria-selected="false" aria-controls="approval-content" tabindex="-1">Exec</button>
</div>
<section id="approval-content" role="tabpanel" aria-labelledby="approval-file-tab" tabindex="0">
<p id="approvals-scope" class="muted">Approval scope</p>
<div class="inline-form">
    <label class="visually-hidden" for="approval-rule">Add approval rule</label>
    <textarea id="approval-rule" rows="1" autocomplete="off" placeholder="One rule per line, e.g. logs/*:append"></textarea>
    <button id="approval-enable-input" type="button" title="Enable matching rules" aria-label="Enable matching rules" hidden>&#x25B6;</button>
    <button id="approval-disable-input" type="button" title="Disable matching rules" aria-label="Disable matching rules" hidden>&#x23F8;</button>
    <button id="approval-remove-input" type="button" title="Remove matching rules" aria-label="Remove matching rules" hidden>&#x00D7;</button>
    <button id="approval-rule-add" type="button" title="Add rule" aria-label="Add rule">+</button>
</div>
<div class="panel-actions">
    <button id="approval-clear" type="button" title="Clear rules in this scope; inherited rules will be masked.">Clear</button>
    <button id="approval-delete" type="button" title="Delete rules in this scope; inherited rules will apply." hidden>Delete</button>
    <label><input id="approval-select-all" type="checkbox"> Select all</label>
    <button id="approval-enable-selected" type="button" hidden>Enable selected</button>
    <button id="approval-disable-selected" type="button" hidden>Disable selected</button>
    <button id="approval-remove-selected" class="remove-selected" type="button" hidden>Remove selected</button>
</div>
<p id="approvals-status" class="status" role="status" aria-live="polite"></p>
<ul id="approval-rule-list" class="item-list" aria-label="Approval rules"></ul>
<details id="approval-commands" class="available-resource-details" hidden>
    <summary>Available commands</summary>
    <ul id="approval-command-list" class="available-list available-resources-list" aria-label="Available command profiles">
        <li class="available-resource-heading">
            <span class="available-resource-name">Command</span>
            <span>Effect</span>
            <span>Allowed</span>
        </li>
    </ul>
</details>
</section>
