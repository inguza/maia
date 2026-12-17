<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 * Commercial licensing is available separately.
 */

declare(strict_types=1);

require_once __DIR__ . '/../web.php';

header('Content-Type: application/json; charset=utf-8');

function files_list_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode([
        'ok' => false,
        'error' => $message,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'GET') {
    header('Allow: GET');
    files_list_error(405, 'Method not allowed.');
}

$process = proc_open(
    [maia_binary(), 'file', 'list', '--raw'],
    [
        0 => ['pipe', 'r'],
        1 => ['pipe', 'w'],
        2 => ['pipe', 'w'],
    ],
    $pipes,
    null,
    maia_environment()
);

if (!is_resource($process)) {
    files_list_error(500, 'Unable to start MAIA.');
}

fclose($pipes[0]);
$output = (string) stream_get_contents($pipes[1]);
fclose($pipes[1]);
$error = (string) stream_get_contents($pipes[2]);
fclose($pipes[2]);
$status = proc_close($process);

if ($status !== 0) {
    $diagnostic = trim($error) ?: trim($output);
    // A new session may not have a workspace or filesets yet. That is an
    // empty known-file list, not an API failure.
    if (stripos($diagnostic, 'No filesets found') !== false ||
        stripos($diagnostic, 'No workspace defined') !== false ||
        stripos($diagnostic, 'no workspace') !== false) {
        echo json_encode([
            'ok' => true,
            'files' => [],
        ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
        exit;
    }
    files_list_error(502, $diagnostic ?: 'Unable to list known files.');
}

$files = [];
$seenFiles = [];
foreach (preg_split('/\R/', $output) as $line) {
    $line = rtrim($line, "\r");
    if (trim($line) === '') {
        continue;
    }
    $files[] = $line;
}

$files = array_values(array_unique($files));
$workspaceRoot = maia_history_workspace_root();
$workspaceBrowserRoot = null;
$environment = maia_environment();
$workspaceName = trim((string) ($environment['MAIA_WORKSPACE'] ?? ''));
if ($workspaceName === '') {
    $sessionName = maia_selected_session();
    $workspaceName = $sessionName === null ? '' : (maia_session_workspace($sessionName) ?: '');
}
if ($workspaceName !== '') {
    try {
        require_once dirname(__DIR__, 2) . '/core/workspace_root.php';
        $workspaceBrowserRoot = \Maia\Web\Core\WorkspaceRoot::resolve($workspaceName);
    } catch (Throwable $error) {
        $workspaceBrowserRoot = null;
    }
}
$entries = [];
foreach ($files as $file) {
    $comment = preg_match('/^\s*#/', $file) === 1;
    $disabled = !$comment && preg_match('/^!\s+/', $file) === 1;
    $path = $comment ? $file : ($disabled ? preg_replace('/^!\s+/', '', $file) : $file);
    if ($comment) {
        $entries[] = [
            'path' => $path,
            'sourceLine' => $file,
            'comment' => true,
            'disabled' => false,
            'sizeBytes' => null,
        ];
        continue;
    }
    $filePart = explode('|', $path, 2)[0];
    $actualFile = $filePart;
    if (preg_match('/^(.*):(?:[0-9]+|[0-9]+-[0-9]*|-[0-9]+)$/', $filePart, $lineMatch) === 1) {
        $actualFile = $lineMatch[1];
    }
    $candidate = $actualFile;
    if ($workspaceRoot !== null && $candidate !== '' && $candidate[0] !== '/' &&
        !preg_match('/^[A-Za-z]:[\\\\\\/]/', $candidate)) {
        $candidate = $workspaceRoot . DIRECTORY_SEPARATOR . str_replace(['/', '\\\\'], DIRECTORY_SEPARATOR, $candidate);
    }
    $resolved = $candidate !== '' ? realpath($candidate) : false;
    $size = $resolved !== false && is_file($resolved) ? @filesize($resolved) : false;
    $entry = [
        'path' => $path,
        'sourceLine' => $file,
        'comment' => false,
        'disabled' => $disabled,
        'sizeBytes' => $size === false ? null : $size,
    ];
    if ($workspaceBrowserRoot !== null) {
        $url = $workspaceBrowserRoot->urlFor($actualFile);
        if ($url !== null) {
            $entry['url'] = $url;
        }
    }
    $entries[] = $entry;
}

echo json_encode([
    'ok' => true,
    'files' => $files,
    'entries' => $entries,
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
