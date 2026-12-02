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

maia_validate_environment();
maia_require_auth();
if (session_status() === PHP_SESSION_ACTIVE) {
    session_write_close();
}

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, no-cache, must-revalidate, max-age=0');
header('Pragma: no-cache');

function workspace_list_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

$environment = getenv();
// Workspace enumeration is global; don't inherit the selected session or its
// profile/workspace context, which would cause unrelated session checks.
$environment['MAIA_SESSION'] = '_EMPTY_';
unset($environment['MAIA_PROFILE'], $environment['MAIA_WORKSPACE']);
$process = proc_open(
    [maia_binary(), 'workspace', 'list', '--raw'],
    [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
    $pipes,
    null,
    $environment
);
if (!is_resource($process)) {
    workspace_list_error(502, 'Unable to start MAIA.');
}
fclose($pipes[0]);
$output = (string) stream_get_contents($pipes[1]);
fclose($pipes[1]);
$error = (string) stream_get_contents($pipes[2]);
fclose($pipes[2]);
$status = proc_close($process);
if ($status !== 0) {
    workspace_list_error(502, trim($error) ?: trim($output) ?: 'Unable to list workspaces.');
}

$names = [];
foreach (preg_split('/\R/', $output) as $line) {
    if (preg_match('/^\s*[* ]\s+(\S+)/', $line, $match)) {
        $names[$match[1]] = true;
    } elseif (preg_match('/^\s*([A-Za-z0-9_.%+-]+)\s*$/', $line, $match)) {
        $names[$match[1]] = true;
    }
}
$workspaces = [];
foreach (array_keys($names) as $name) {
    if (maia_workspace_is_usable($name)) {
        $workspaces[] = $name;
    }
}

echo json_encode(['ok' => true, 'workspaces' => $workspaces], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
