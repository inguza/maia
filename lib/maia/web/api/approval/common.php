<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 */

declare(strict_types=1);

require_once __DIR__ . '/../web.php';

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, no-cache, must-revalidate');

function approval_api_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

function approval_api_scope(): string
{
    $scope = (string) ($_GET['scope'] ?? 'session');
    if (!in_array($scope, ['session', 'workspace', 'profile', 'home'], true)) {
        approval_api_error(400, 'Invalid approval scope.');
    }
    return $scope;
}

function approval_api_type(): string
{
    $type = (string) ($_GET['type'] ?? 'file');
    if (!in_array($type, ['file', 'exec', 'exec-def'], true)) {
        approval_api_error(400, 'Invalid approval type.');
    }
    return $type;
}

function approval_api_run(array $arguments): array
{
    $process = proc_open(
        array_merge([maia_binary()], $arguments),
        [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
        $pipes,
        null,
        maia_environment()
    );
    if (!is_resource($process)) {
        return ['output' => '', 'error' => 'Unable to start MAIA.', 'status' => 1];
    }
    fclose($pipes[0]);
    $output = (string) stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    $error = (string) stream_get_contents($pipes[2]);
    fclose($pipes[2]);
    return ['output' => $output, 'error' => $error, 'status' => proc_close($process)];
}

function approval_api_validate_rule(string $rule, string $type = 'file'): string
{
    if ($rule === '' || strpos($rule, "\0") !== false || str_contains($rule, "\n") || str_contains($rule, "\r")) {
        approval_api_error(400, 'Enter one non-empty approval entry on a single line.');
    }
    if (preg_match('/^\s*#/', $rule) === 1) {
        return $rule;
    }
    $activeRule = preg_match('/^!\s+(.+)$/D', $rule, $matches) === 1 ? $matches[1] : $rule;
    if ($type === 'file') {
        if (!preg_match('/^(.+):([^:]+)$/D', $activeRule)) {
            approval_api_error(400, 'Enter a file rule in path-pattern:action form.');
        }
        $action = substr($activeRule, strrpos($activeRule, ':') + 1);
        if (!in_array($action, ['append', 'create', 'change', 'delete', 'write', 'propose', 'deny', 'readonly'], true)) {
            approval_api_error(400, "Unknown file approval action '$action'. Valid actions: append, create, change, delete, write, propose, deny, readonly.");
        }
    }
    return $rule;
}

function approval_api_rule(): string
{
    return approval_api_validate_rule(trim((string) (file_get_contents('php://input') ?: '')), approval_api_type());
}

/** @return list<string> */
function approval_api_rules(): array
{
    $body = (string) (file_get_contents('php://input') ?: '');
    $rules = [];
    foreach (preg_split('/\\r?\\n/', $body) as $line) {
        $line = trim($line);
        if ($line === '') {
            continue;
        }
        $rules[] = approval_api_validate_rule($line, approval_api_type());
    }
    if ($rules === []) {
        approval_api_error(400, 'Enter at least one non-empty approval entry.');
    }
    return $rules;
}

function approval_api_require_post(): void
{
    if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'POST') {
        header('Allow: POST');
        approval_api_error(405, 'Method not allowed.');
    }
}

function approval_api_execute(string $scope, string $command, ?string $rule = null, ?string $type = null): void
{
    $arguments = ['approve', '--type', $type ?? approval_api_type(), '--scope', $scope, $command];
    if ($rule !== null) {
        $arguments[] = $rule;
    }
    approval_api_execute_arguments($arguments);
}

/** @param list<string> $rules */
function approval_api_execute_rules(string $scope, string $command, array $rules, ?string $type = null): void
{
    $arguments = ['approve', '--type', $type ?? approval_api_type(), '--scope', $scope, $command, ...$rules];
    approval_api_execute_arguments($arguments);
}

/** @param list<string> $arguments */
function approval_api_execute_arguments(array $arguments): void
{
    $result = approval_api_run($arguments);
    if ($result['status'] !== 0) {
        approval_api_error(502, trim($result['error']) ?: trim($result['output']) ?: 'Approval operation failed.');
    }
    echo json_encode(['ok' => true], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}
