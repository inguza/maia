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
    <h2>Skills</h2>
    <button id="skills-refresh" class="small-action" type="button" title="Refresh skills" aria-label="Refresh skills">&#x21BB;</button>
</header>
<p id="skills-scope" class="muted">Home skill scope</p>
<section aria-labelledby="skill-allow-heading">
    <h3 id="skill-allow-heading">Allow</h3>
    <p class="muted">Allowed skill names and descriptions may be shown to the AI. Allowing a skill does not load its contents.</p>
    <div class="inline-form">
        <label class="visually-hidden" for="skill-pattern">Add skill pattern</label>
        <input id="skill-pattern" type="text" autocomplete="off" placeholder="Skill pattern, e.g. *">
        <button id="skill-enable-input" type="button" title="Enable matching patterns" aria-label="Enable matching patterns" hidden>&#x25B6;</button>
        <button id="skill-disable-input" type="button" title="Disable matching patterns" aria-label="Disable matching patterns" hidden>&#x23F8;</button>
        <button id="skill-remove-input" type="button" title="Remove matching patterns" aria-label="Remove matching patterns" hidden>&#x00D7;</button>
        <button id="skill-pattern-add" type="button" title="Add pattern" aria-label="Add pattern">+</button>
    </div>
    <div class="panel-actions">
        <button id="skill-clear" type="button">Clear</button>
        <button id="skill-delete" type="button" title="Delete this scope's allow list; broader-scope settings will apply." hidden>Delete</button>
        <label><input id="skill-select-all" type="checkbox"> Select all</label>
        <button id="skill-enable-selected" type="button" hidden>Enable selected</button>
        <button id="skill-disable-selected" type="button" hidden>Disable selected</button>
        <button id="skill-remove-selected" class="remove-selected" type="button" hidden>Remove selected</button>
    </div>
    <ul id="skill-pattern-list" class="item-list" aria-label="Allowed skill patterns"></ul>
</section>
<section aria-labelledby="skill-memory-heading">
    <h3 id="skill-memory-heading">Memory</h3>
    <p class="muted">Memory explicitly loads the contents of allowed skills into the AI context.</p>
    <div class="inline-form">
        <label class="visually-hidden" for="skill-memory-pattern">Add memory skill name or pattern</label>
        <input id="skill-memory-pattern" type="text" autocomplete="off" placeholder="Allowed skill name or pattern">
        <button id="skill-memory-enable-input" type="button" title="Enable matching patterns" aria-label="Enable matching patterns" hidden>&#x25B6;</button>
        <button id="skill-memory-disable-input" type="button" title="Disable matching patterns" aria-label="Disable matching patterns" hidden>&#x23F8;</button>
        <button id="skill-memory-remove-input" type="button" title="Remove matching patterns" aria-label="Remove matching patterns" hidden>&#x00D7;</button>
        <button id="skill-memory-add" type="button" title="Add pattern" aria-label="Add pattern">+</button>
    </div>
    <div class="panel-actions">
        <button id="skill-memory-clear" type="button" title="Set an empty memory list for this scope; inherited patterns will be masked.">Clear memory</button>
        <button id="skill-memory-delete" type="button" title="Delete this scope's memory list; broader-scope settings will apply." hidden>Delete memory</button>
        <label><input id="skill-memory-select-all" type="checkbox"> Select all</label>
        <button id="skill-memory-enable-selected" type="button" hidden>Enable selected</button>
        <button id="skill-memory-disable-selected" type="button" hidden>Disable selected</button>
        <button id="skill-memory-remove-selected" class="remove-selected" type="button" hidden>Remove selected</button>
    </div>
    <ul id="skill-memory-patterns" class="item-list" aria-label="Skill memory patterns"></ul>
</section>
<p id="skills-status" class="status" role="status" aria-live="polite"></p>
<details>
    <summary>Available skills</summary>
    <ul id="available-skills-list" class="available-list available-no-effect-list" aria-label="Available skills">
        <li class="available-resource-heading">
            <span class="available-resource-name">Name - Description</span>
            <span>Allowed</span>
            <span>In memory</span>
        </li>
    </ul>
</details>
