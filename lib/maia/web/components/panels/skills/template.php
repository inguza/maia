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
<div class="inline-form">
    <label class="visually-hidden" for="skill-pattern">Add skill pattern</label>
    <input id="skill-pattern" type="text" autocomplete="off" placeholder="Skill pattern, e.g. *">
    <button id="skill-pattern-add" type="button">Add</button>
</div>
<div class="panel-actions">
    <button id="skill-clear" type="button">Clear</button>
    <button id="skill-delete" type="button"
            title="Remove the skill settings for this scope; MAIA will use settings from another scope if available."
            aria-label="Remove the skill settings for this scope; MAIA will use settings from another scope if available." hidden>Delete</button>
    <label><input id="skill-select-all" type="checkbox"> Select all</label>
    <button id="skill-enable-selected" type="button" hidden>Enable selected</button>
    <button id="skill-disable-selected" type="button" hidden>Disable selected</button>
    <button id="skill-remove-selected" class="remove-selected" type="button" hidden>Remove selected</button>
</div>
<p id="skills-status" class="status" role="status" aria-live="polite"></p>
<ul id="skill-pattern-list" class="item-list" aria-label="Allowed skill patterns"></ul>
<details id="skill-memory-patterns-details" hidden>
    <summary>Skill memory patterns</summary>
    <ul id="skill-memory-patterns" class="item-list" aria-label="Skill memory patterns"></ul>
</details>
<details>
    <summary>Available skills</summary>
    <ul id="available-skills-list" class="available-list available-resources-list" aria-label="Available skills">
        <li class="available-resource-heading">
            <span class="available-resource-name">Name - Description</span>
            <span>Allowed</span>
            <span>In memory</span>
        </li>
    </ul>
</details>
