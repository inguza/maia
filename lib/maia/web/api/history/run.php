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

function history_run_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    header('Allow: POST');
    history_run_error(405, 'Method not allowed.');
}

$input = json_decode((string) (file_get_contents('php://input') ?: ''), true);
$toolCallId = is_array($input) ? ($input['toolCallId'] ?? null) : null;
if (!is_string($toolCallId) || $toolCallId === '' || strlen($toolCallId) > 512 ||
    str_contains($toolCallId, "\0") || str_contains($toolCallId, "\n") || str_contains($toolCallId, "\r")) {
    history_run_error(400, 'A valid tool-call ID is required.');
}

// Tool execution may legitimately take longer than PHP's default request time.
set_time_limit(0);
ignore_user_abort(true);

// The CLI prints the exact tool output after updating history. The UI only
// needs to know that it completed, then it fetches the updated history. Send
// stdout to /dev/null and capture stderr in a temporary file to avoid holding
// potentially large tool output in PHP memory.
$errorFile = tempnam(sys_get_temp_dir(), 'maia-history-run-');
if ($errorFile === false) {
    history_run_error(500, 'Unable to prepare the tool rerun.');
}
$process = proc_open(
    [maia_binary(), 'history', 'run', $toolCallId],
    [0 => ['pipe', 'r'], 1 => ['file', '/dev/null', 'w'], 2 => ['file', $errorFile, 'w']],
    $pipes,
    null,
    maia_environment()
);
if (!is_resource($process)) {
    @unlink($errorFile);
    history_run_error(500, 'Unable to start MAIA.');
}
fclose($pipes[0]);
$status = proc_close($process);
$error = trim((string) file_get_contents($errorFile));
@unlink($errorFile);
if ($status !== 0) {
    history_run_error(502, $error !== '' ? $error : 'Unable to rerun the saved tool call.');
}

echo json_encode(['ok' => true], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
