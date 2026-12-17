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

function files_event_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? 'POST') !== 'POST') {
    header('Allow: POST');
    files_event_error(405, 'Method not allowed.');
}

$body = trim((string) (file_get_contents('php://input') ?: ''));
$effects = array_values(array_unique(array_filter(preg_split('/\\R/', $body) ?: [], static fn (string $effect): bool => $effect !== '')));
if ($effects === []) {
    echo json_encode(['ok' => true, 'effects' => []], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}
$allowed = ['add', 'extend', 'enable', 'disable', 'remove'];
foreach ($effects as $effect) {
    if (!in_array($effect, $allowed, true)) {
        files_event_error(400, "Unknown file update effect '$effect'.");
    }
}

$process = proc_open(
    array_merge([maia_binary(), 'file', 'event'], $effects),
    [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
    $pipes,
    null,
    maia_environment()
);
if (!is_resource($process)) {
    files_event_error(500, 'Unable to start MAIA.');
}
fclose($pipes[0]);
$output = (string) stream_get_contents($pipes[1]);
fclose($pipes[1]);
$error = (string) stream_get_contents($pipes[2]);
fclose($pipes[2]);
$status = proc_close($process);
if ($status !== 0) {
    files_event_error(502, trim($error) ?: trim($output) ?: 'Unable to run file update hooks.');
}

echo json_encode(['ok' => true, 'effects' => $effects], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
