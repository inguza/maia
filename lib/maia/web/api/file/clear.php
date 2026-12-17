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

function files_clear_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode([
        'ok' => false,
        'error' => $message,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? 'POST') !== 'POST') {
    header('Allow: POST');
    files_clear_error(405, 'Method not allowed.');
}

$process = proc_open(
    [maia_binary(), 'file', '--no-hooks', 'clear'],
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
    files_clear_error(500, 'Unable to start MAIA.');
}

fclose($pipes[0]);
$output = (string) stream_get_contents($pipes[1]);
fclose($pipes[1]);
$error = (string) stream_get_contents($pipes[2]);
fclose($pipes[2]);
$status = proc_close($process);

if ($status !== 0) {
    files_clear_error(502, trim($error) ?: trim($output) ?: 'Unable to clear known files.');
}

$effects = array_values(array_unique(array_filter(array_map('trim', preg_split('/\\R/', $output) ?: []),
    static fn (string $effect): bool => in_array($effect, ['add', 'extend', 'enable', 'disable', 'remove'], true))));
echo json_encode([
    'ok' => true,
    'effects' => $effects,
    'message' => 'File list cleared.',
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
