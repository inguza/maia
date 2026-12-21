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

// Discover manifests directly instead of relying on the CLI's workspace list,
// which may omit external roots even when the web policy allows them.
$workspaceDirectory = (maia_home_dir() ?? '') . DIRECTORY_SEPARATOR . 'workspaces';
$workspaces = [];
foreach (scandir($workspaceDirectory) ?: [] as $name) {
    if ($name === '.' || $name === '..' || !preg_match('/^[A-Za-z0-9_.%+-]+$/', $name)) {
        continue;
    }
    $metadata = $workspaceDirectory . DIRECTORY_SEPARATOR . $name . DIRECTORY_SEPARATOR . 'workspace.myl';
    if (is_file($metadata) && maia_workspace_is_usable($name)) {
        $workspaces[] = $name;
    }
}
sort($workspaces, SORT_STRING);

echo json_encode([
    'ok' => true,
    'workspaces' => $workspaces,
    'allowExternalPaths' => maia_policy_bool('allow_external_workspace_paths'),
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
