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

function instruction_context_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

function instruction_context_run(array $arguments): array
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

function instruction_context_pattern(mixed $value): string
{
    $pattern = (string) $value;
    $trimmed = trim($pattern);
    $rule = preg_match('/^!\\s+(.+)$/D', $trimmed, $matches) === 1 ? trim($matches[1]) : $trimmed;
    if ($trimmed === '' || strlen($pattern) > 200 || str_contains($pattern, "\0") || str_contains($pattern, "\n") || str_contains($pattern, "\r")) {
        instruction_context_error(400, 'Enter a valid instruction name or glob pattern.');
    }
    if (preg_match('/^\\s*#/', $pattern) === 1) {
        return $pattern;
    }
    if (!preg_match('/^[A-Za-z0-9_.%+*?@!()|\\[\\]-]+$/D', $rule)) {
        instruction_context_error(400, 'Enter a valid instruction name or glob pattern.');
    }
    return $pattern;
}

function instruction_context_fields(string $file): array
{
    $content = @file_get_contents($file);
    if (!is_string($content) || !preg_match('/\\A---[ \\t]*\\R(.*?)\\R---(?:\\R|$)/s', $content, $matches)) {
        return [];
    }
    $fields = [];
    foreach (preg_split('/\\R/', $matches[1]) as $line) {
        if (preg_match('/^([A-Za-z0-9_-]+):\\s*(.*?)\\s*$/', $line, $field)) {
            $fields[$field[1]] = trim($field[2], " \\t\\\"'");
        }
    }
    return $fields;
}

$scope = (string) ($_GET['scope'] ?? 'session');
if (!in_array($scope, ['session', 'workspace', 'profile', 'home'], true)) {
    instruction_context_error(400, 'Invalid instruction scope.');
}

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
if ($method === 'POST') {
    $input = json_decode((string) (file_get_contents('php://input') ?: ''), true);
    if (!is_array($input)) {
        instruction_context_error(400, 'Invalid instruction operation.');
    }
    $action = (string) ($input['action'] ?? '');
    $type = (string) ($input['type'] ?? 'allow');
    if (!in_array($type, ['allow', 'memory'], true)) {
        instruction_context_error(400, 'Invalid instruction definition type.');
    }

    if ($action === 'memory') {
        $name = trim((string) ($input['name'] ?? ''));
        $remember = (bool) ($input['remember'] ?? false);
        if ($name === '' || strlen($name) > 200 || !preg_match('/^[A-Za-z0-9_.%+*?@()|\\[\\]-]+$/D', $name)) {
            instruction_context_error(400, 'Invalid instruction name.');
        }
        $arguments = ['instruction', '--scope', $scope, '--type', 'memory', $remember ? 'remember' : 'forget', $name];
    } elseif ($action === 'change') {
        $old = instruction_context_pattern($input['pattern'] ?? '');
        $replacement = instruction_context_pattern($input['replacement'] ?? '');
        $arguments = ['instruction', '--scope', $scope, '--type', $type, 'change', $old, $replacement];
    } elseif (in_array($action, ['append', 'disable', 'forget'], true)) {
        $pattern = instruction_context_pattern($input['pattern'] ?? '');
        if ($action === 'disable' && $type !== 'allow') {
            instruction_context_error(400, 'Disable is only supported for allowed instruction patterns.');
        }
        if ($action === 'forget' && $type !== 'memory') {
            instruction_context_error(400, 'Forget is only supported for instruction memory patterns.');
        }
        $command = $action === 'disable' ? 'disable' : ($action === 'forget' ? 'forget' : 'append');
        $arguments = ['instruction', '--scope', $scope, '--type', $type, $command, $pattern];
    } elseif ($action === 'clear' || $action === 'delete') {
        $arguments = ['instruction', '--scope', $scope, '--type', $type, $action];
    } elseif ($action === 'refresh') {
        // A refresh means rebuild both cached instruction views for this scope.
        foreach (['allow', 'memory'] as $refreshType) {
            $result = instruction_context_run(['instruction', '--scope', $scope, '--type', $refreshType, 'view']);
            if ($result['status'] !== 0) {
                instruction_context_error(502, trim($result['error']) ?: trim($result['output']) ?: 'Unable to refresh instructions.');
            }
        }
        echo json_encode(['ok' => true], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
        exit;
    } else {
        instruction_context_error(400, 'Unknown instruction operation.');
    }
    $result = instruction_context_run($arguments);
    if ($result['status'] !== 0) {
        instruction_context_error(502, trim($result['error']) ?: trim($result['output']) ?: 'Unable to update instructions.');
    }
    $response = ['ok' => true];
    if ($action === 'memory') {
        $updatedMemory = instruction_context_run(['instruction', '--scope', $scope, '--type', 'memory', 'view']);
        if ($updatedMemory['status'] !== 0) {
            instruction_context_error(502, trim($updatedMemory['error']) ?: 'Unable to refresh instruction memory.');
        }
        $response['memoryPatterns'] = array_values(array_unique(array_filter(
            array_map(static fn(string $line): string => rtrim($line, "\r"), preg_split('/\\R/', $updatedMemory['output'])),
            static fn(string $line): bool => trim($line) !== ''
        )));
    }
    echo json_encode($response, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}
if ($method !== 'GET') {
    header('Allow: GET, POST');
    instruction_context_error(405, 'Method not allowed.');
}

$patternResult = instruction_context_run(['instruction', '--scope', $scope, '--type', 'allow', 'view']);
if ($patternResult['status'] !== 0) {
    instruction_context_error(502, trim($patternResult['error']) ?: 'Unable to read allowed instruction patterns.');
}
$patterns = array_values(array_unique(array_filter(
    array_map(static fn(string $line): string => rtrim($line, "\r"), preg_split('/\\R/', $patternResult['output'])),
    static fn(string $line): bool => trim($line) !== ''
)));
$memoryResult = instruction_context_run(['instruction', '--scope', $scope, '--type', 'memory', 'view']);
if ($memoryResult['status'] !== 0) {
    instruction_context_error(502, trim($memoryResult['error']) ?: 'Unable to read instruction memory patterns.');
}
$memoryPatterns = array_values(array_unique(array_filter(
    array_map(static fn(string $line): string => rtrim($line, "\r"), preg_split('/\\R/', $memoryResult['output'])),
    static fn(string $line): bool => trim($line) !== ''
)));
$expandedMemory = instruction_context_run(['instruction', '--scope', $scope, '--type', 'memory', 'view', '--expand']);
if ($expandedMemory['status'] !== 0) {
    instruction_context_error(502, trim($expandedMemory['error']) ?: 'Unable to expand instruction memory patterns.');
}
$memoryNames = array_fill_keys(array_filter(array_map('trim', preg_split('/\\R/', $expandedMemory['output']))), true);
$listResult = instruction_context_run(['instruction', '--scope', $scope, 'list']);
if ($listResult['status'] !== 0) {
    instruction_context_error(502, trim($listResult['error']) ?: 'Unable to list instructions.');
}

$allowedScopeResult = instruction_context_run(['instruction', '--type', 'allow', '--scope']);
if ($allowedScopeResult['status'] !== 0) {
    instruction_context_error(502, trim($allowedScopeResult['error']) ?: 'Unable to resolve allowed instruction scope.');
}
$allowedSourceScope = trim($allowedScopeResult['output']) ?: 'default';
$memoryScopeResult = instruction_context_run(['instruction', '--type', 'memory', '--scope']);
if ($memoryScopeResult['status'] !== 0) {
    instruction_context_error(502, trim($memoryScopeResult['error']) ?: 'Unable to resolve instruction memory scope.');
}
$memorySourceScope = trim($memoryScopeResult['output']) ?: 'default';

$instructions = [];
foreach (preg_split('/\\R/', $listResult['output']) as $line) {
    if (!preg_match('/^([* E])\\s+(\\S+)\\s+(.+\\/INSTRUCTION\\.md)$/', rtrim($line, "\r"), $match)) {
        continue;
    }
    $fields = instruction_context_fields($match[3]);
    $instructions[] = [
        'name' => $match[2],
        'description' => $fields['description'] ?? '',
        'autoload' => ($fields['autoload'] ?? '') === 'true',
        'conditions' => array_filter([
            'any-path' => $fields['any-path'] ?? '',
            'all-path' => $fields['all-path'] ?? '',
            'any-tool' => $fields['any-tool'] ?? '',
            'all-tool' => $fields['all-tool'] ?? '',
            'any-model' => $fields['any-model'] ?? '',
            'all-model' => $fields['all-model'] ?? '',
        ], static fn(string $value): bool => $value !== ''),
        'loadable' => ($fields['loadable'] ?? '') !== 'false',
        'allowed' => $match[1] === '*',
        'memory' => $match[1] === '*' && isset($memoryNames[$match[2]]),
    ];
}

echo json_encode([
    'ok' => true,
    'scope' => $scope,
    'targetScope' => $scope,
    'allowedScope' => $allowedSourceScope === 'default' ? $scope : $allowedSourceScope,
    'memoryScope' => $memorySourceScope === 'default' ? $scope : $memorySourceScope,
    'patterns' => $patterns,
    'memoryPatterns' => $memoryPatterns,
    'instructions' => $instructions,
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
