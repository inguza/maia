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

function history_action_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    header('Allow: POST');
    history_action_error(405, 'Method not allowed.');
}

$input = json_decode((string) (file_get_contents('php://input') ?: ''), true);
if (!is_array($input)) {
    history_action_error(400, 'Invalid history action.');
}

$action = (string) ($input['action'] ?? '');
$index = $input['index'] ?? null;
$role = (string) ($input['role'] ?? '');
$arguments = ['history'];
$body = '';

if (in_array($action, ['hide', 'unhide', 'delete'], true)) {
    if (!is_int($index) && !(is_string($index) && ctype_digit($index))) {
        history_action_error(400, 'A history index is required.');
    }
    $arguments[] = $action;
    $arguments[] = (string) $index;
} elseif (in_array($action, ['sticky', 'unsticky', 'retain', 'unretain'], true)) {
    if (!is_int($index) && !(is_string($index) && ctype_digit($index))) {
        history_action_error(400, 'A history index is required.');
    }
    $arguments = ['history', $action, (string) $index];
} elseif ($action === 'restore') {
    if (!is_int($index) && !(is_string($index) && ctype_digit($index))) {
        history_action_error(400, 'A history index is required.');
    }
    $arguments = ['history', 'restore', (string) $index];
} elseif (in_array($action, ['prune', 'cut'], true)) {
    if (!in_array($role, ['user', 'assistant', 'tool', 'reasoning'], true) ||
        (!is_int($index) && !(is_string($index) && ctype_digit($index)))) {
        history_action_error(400, 'A valid history role and global history index are required.');
    }
    $arguments[] = 'prune';
    $arguments[] = '--' . $role;
    $arguments[] = $action === 'cut' ? '--cut' : '--reduce';
    $arguments[] = (string) $index;
} elseif ($action === 'delete-below') {
    if (!is_int($index) && !(is_string($index) && ctype_digit($index))) {
        history_action_error(400, 'A history index is required.');
    }
    $arguments = ['history', 'delete', (string) $index . '..'];
} elseif (in_array($action, ['hide-above', 'hide-below'], true)) {
    if (!is_int($index) && !(is_string($index) && ctype_digit($index))) {
        history_action_error(400, 'A history index is required.');
    }
    $range = $action === 'hide-above' ? '..' . (string) $index : (string) $index . '..';
    $arguments = ['history', 'hide', $range];
} elseif ($action === 'clear') {
    $arguments[] = 'clear';
} elseif ($action === 'hide-turn') {
    $arguments = ['history', 'hide', 'turn'];
} elseif ($action === 'hide-all') {
    $arguments = ['history', 'hide', 'all'];
} elseif ($action === 'compact') {
    $arguments = ['history', 'compact'];
} elseif ($action === 'prune-tools') {
    $arguments = ['history', 'prune', '--tool', '--cut', '--not-hidden', '0..'];
} elseif ($action === 'replace') {
    if (!is_int($index) && !(is_string($index) && ctype_digit($index))) {
        history_action_error(400, 'A history index is required.');
    }
    $arguments[] = 'replace';
    $arguments[] = (string) $index;
    $body = (string) ($input['content'] ?? '');
} else {
    history_action_error(400, 'Unknown history action.');
}

$process = proc_open(
    array_merge([maia_binary()], $arguments),
    [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
    $pipes,
    null,
    maia_environment()
);
if (!is_resource($process)) {
    history_action_error(500, 'Unable to start MAIA.');
}
if ($body !== '') {
    fwrite($pipes[0], $body);
}
fclose($pipes[0]);
if ($action === 'compact') {
    set_time_limit(0);
    ignore_user_abort(true);
}

stream_set_blocking($pipes[1], false);
stream_set_blocking($pipes[2], false);
$stdoutOpen = true;
$stderrOpen = true;
$output = '';
$error = '';
while ($stdoutOpen || $stderrOpen) {
    $read = [];
    if ($stdoutOpen) {
        $read[] = $pipes[1];
    }
    if ($stderrOpen) {
        $read[] = $pipes[2];
    }
    $write = null;
    $except = null;
    $ready = stream_select($read, $write, $except, 1);
    if ($ready === false) {
        break;
    }
    if ($ready === 0) {
        continue;
    }
    foreach ($read as $stream) {
        $chunk = fread($stream, 8192);
        if ($chunk === false || $chunk === '') {
            if (feof($stream)) {
                if ($stream === $pipes[1]) {
                    $stdoutOpen = false;
                    fclose($pipes[1]);
                } else {
                    $stderrOpen = false;
                    fclose($pipes[2]);
                }
            }
            continue;
        }
        if ($stream === $pipes[1]) {
            $output .= $chunk;
        } else {
            $error .= $chunk;
        }
    }
}
if ($stdoutOpen) {
    fclose($pipes[1]);
}
if ($stderrOpen) {
    fclose($pipes[2]);
}
$status = proc_close($process);

if ($action === 'compact') {
    $combinedOutput = $output;
    if ($error !== '') {
        if ($combinedOutput !== '' && !str_ends_with($combinedOutput, "\n")) {
            $combinedOutput .= "\n";
        }
        $combinedOutput .= $error;
    }
    if ($status !== 0) {
        history_action_error(502, trim($combinedOutput) ?: 'History compaction failed.');
    }
    echo json_encode([
        'ok' => true,
        'output' => $combinedOutput,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

if ($status !== 0) {
    history_action_error(502, trim($error) ?: trim($output) ?: 'Unable to update history.');
}

echo json_encode(['ok' => true], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
