<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 */

declare(strict_types=1);

require_once __DIR__ . '/common.php';

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'GET') {
    header('Allow: GET');
    approval_api_error(405, 'Method not allowed.');
}

$targetScope = approval_api_scope();
$type = approval_api_type();
$rulesResult = approval_api_run(['approve', '--type', $type, '--scope', $targetScope, 'view']);
if ($rulesResult['status'] !== 0) {
    approval_api_error(502, trim($rulesResult['error']) ?: trim($rulesResult['output']) ?: 'Unable to read approval rules.');
}
$scopeResult = approval_api_run(['approve', '--type', $type, '--scope']);
if ($scopeResult['status'] !== 0) {
    approval_api_error(502, trim($scopeResult['error']) ?: trim($scopeResult['output']) ?: 'Unable to determine the approval scope.');
}
$rules = [];
foreach (preg_split('/\R/', $rulesResult['output']) as $line) {
    $line = rtrim($line, "\r");
    if ($line !== '') {
        $rules[] = $line;
    }
}
$scope = trim($scopeResult['output']) ?: 'default';
$commands = [];
if ($type === 'exec') {
    $commandsResult = approval_api_run(['approve', '--type', 'exec', '--scope', $targetScope, 'list', '--json']);
    if ($commandsResult['status'] !== 0) {
        approval_api_error(502, trim($commandsResult['error']) ?: trim($commandsResult['output']) ?: 'Unable to list executable command profiles.');
    }
    $decodedCommands = json_decode($commandsResult['output'], true);
    if (!is_array($decodedCommands)) {
        approval_api_error(502, 'The command profile list returned invalid JSON.');
    }
    $commands = $decodedCommands;
}
echo json_encode(['ok' => true, 'scope' => $scope, 'targetScope' => $targetScope, 'rules' => array_values(array_unique($rules)), 'commands' => $commands], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
