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

function files_remove_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

/** @return array{output: string, error: string, status: int} */
function files_remove_run(array $arguments, ?string $cwd = null): array
{
    $process = proc_open(
        array_merge([maia_binary()], $arguments),
        [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
        $pipes,
        $cwd,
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

if (($_SERVER['REQUEST_METHOD'] ?? 'POST') !== 'POST') {
    header('Allow: POST');
    files_remove_error(405, 'Method not allowed.');
}

$input = (string) (file_get_contents('php://input') ?: '');
if (str_contains($input, "\0")) {
    files_remove_error(400, 'A known file entry contains an invalid character.');
}
$entries = [];
foreach (preg_split('/\\R/', $input) ?: [] as $line) {
    $line = rtrim($line, "\r");
    if (trim($line) !== '') {
        $entries[] = $line;
    }
}
if ($entries === []) {
    files_remove_error(400, 'At least one known file entry is required.');
}

// The CLI resolves file paths relative to the workspace root. Run there so
// relative entries resolve as they do in the workspace command-line workflow.
$workspaceRoot = maia_history_workspace_root();
$result = files_remove_run(array_merge(['file', '--no-hooks', 'forget'], $entries), $workspaceRoot ?: null);
if ($result['status'] !== 0) {
    files_remove_error(502, trim($result['error']) ?: trim($result['output']) ?: 'Unable to forget the file entries.');
}

// Disabled source lines are exact entry identities. The CLI warns and exits
// successfully for unmatched patterns, so verify all disabled lines were
// actually removed before reporting the mutation as complete.
$disabledEntries = array_values(array_filter($entries, static fn (string $entry): bool => preg_match('/^!\\s+/', $entry) === 1));
if ($disabledEntries !== []) {
    $verify = files_remove_run(['file', 'list', '--raw'], $workspaceRoot ?: null);
    if ($verify['status'] !== 0) {
        files_remove_error(502, trim($verify['error']) ?: 'Unable to verify the disabled file entries were removed.');
    }
    $remainingLines = array_map(static fn (string $line): string => rtrim($line, "\r"), preg_split('/\\R/', $verify['output']) ?: []);
    foreach ($disabledEntries as $entry) {
        if (in_array($entry, $remainingLines, true)) {
            files_remove_error(409, "The disabled file entry '$entry' was not removed.");
        }
    }
}

$effects = array_values(array_unique(array_filter(array_map('trim', preg_split('/\\R/', $result['output']) ?: []),
    static fn (string $effect): bool => in_array($effect, ['add', 'extend', 'enable', 'disable', 'remove'], true))));
echo json_encode([
    'ok' => true,
    'entries' => $entries,
    'effects' => $effects,
    'message' => 'File entries removed.',
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
