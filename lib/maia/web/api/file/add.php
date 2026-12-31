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

function files_add_error(int $status, string $message): never
{
    http_response_code($status);
    echo json_encode(['ok' => false, 'error' => $message], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? 'POST') !== 'POST') {
    header('Allow: POST');
    files_add_error(405, 'Method not allowed.');
}

$input = (string) (file_get_contents('php://input') ?: '');
if (str_contains($input, "\0")) {
    files_add_error(400, 'A file path contains an invalid character.');
}
$requestedPaths = array_values(array_filter(array_map('trim', preg_split('/\\R/', $input) ?: []), static fn (string $path): bool => $path !== ''));
if ($requestedPaths === []) {
    files_add_error(400, 'At least one file path is required.');
}

/** @return array{output: string, error: string, status: int} */
function files_add_run(array $arguments, ?string $cwd = null): array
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

$workspaceRoot = maia_history_workspace_root();
if ($workspaceRoot === null || !is_dir($workspaceRoot)) {
    files_add_error(403, 'The selected session has no workspace available to the web interface.');
}
$rootPrefix = rtrim($workspaceRoot, DIRECTORY_SEPARATOR) . DIRECTORY_SEPARATOR;
$addPaths = [];
$relativePaths = [];
foreach ($requestedPaths as $requestedPath) {
    $disabled = preg_match('/^!\\s*/', $requestedPath) === 1;
    $path = $disabled ? preg_replace('/^!\\s*/', '', $requestedPath) : $requestedPath;
    if ($path === '') {
        files_add_error(400, 'A file path is required.');
    }

    // Keep |filters and non-numeric selectors opaque here; only separate them
    // from the filesystem path for glob expansion and workspace-boundary checks.
    $globPath = $path;
    $metadataSuffix = '';
    $pipePosition = strpos($globPath, '|');
    if ($pipePosition !== false) {
        $metadataSuffix = substr($globPath, $pipePosition);
        $globPath = substr($globPath, 0, $pipePosition);
    }
    $colonPosition = strpos($globPath, ':');
    if ($colonPosition !== false) {
        $metadataSuffix = substr($globPath, $colonPosition) . $metadataSuffix;
        $globPath = substr($globPath, 0, $colonPosition);
    }
    $hasGlob = strpbrk($globPath, '*?[') !== false;

    if ($hasGlob) {
        $pathStartCount = count($addPaths);
        $candidate = $globPath;
        if ($candidate === '' || ($candidate[0] !== '/' && !preg_match('/^[A-Za-z]:[\\\\\\/]/', $candidate))) {
            $candidate = $workspaceRoot . DIRECTORY_SEPARATOR . $candidate;
        }
        $matches = glob($candidate) ?: [];
        if ($matches === []) {
            files_add_error(400, "The file pattern '$path' did not match any files in the workspace.");
        }
        foreach ($matches as $match) {
            $resolvedMatch = realpath($match);
            if ($resolvedMatch === false || !is_file($resolvedMatch)) {
                continue;
            }
            if ($resolvedMatch !== $workspaceRoot && !str_starts_with($resolvedMatch, $rootPrefix)) {
                files_add_error(400, 'The file pattern matched a path outside the workspace root.');
            }
            $relative = str_replace(DIRECTORY_SEPARATOR, '/', substr($resolvedMatch, strlen($rootPrefix))) . $metadataSuffix;
            $relativePaths[] = $relative;
            $addPaths[] = ($disabled ? '! ' : '') . $resolvedMatch . $metadataSuffix;
        }
        if (count($addPaths) === $pathStartCount) {
            files_add_error(400, "The file pattern '$path' did not match any files in the workspace.");
        }
        continue;
    }

    $candidate = $path;
    if ($candidate === '' || ($candidate[0] !== '/' && !preg_match('/^[A-Za-z]:[\\\\\\/]/', $candidate))) {
        $candidate = $workspaceRoot . DIRECTORY_SEPARATOR . $candidate;
    }
    $resolvedCandidate = realpath($candidate);
    $resolvedParent = realpath(dirname($candidate));
    $boundaryPath = $resolvedCandidate !== false ? $resolvedCandidate : $resolvedParent;
    if ($boundaryPath !== false && $boundaryPath !== $workspaceRoot && !str_starts_with($boundaryPath, $rootPrefix)) {
        files_add_error(400, 'The file is outside the workspace root.');
    }
    $addPaths[] = ($disabled ? '! ' : '') . $path;
    $relativePaths[] = $path;
}

$result = files_add_run(array_merge(['file', '--no-hooks', 'add'], $addPaths), $workspaceRoot);
if ($result['status'] !== 0) {
    files_add_error(502, trim($result['error']) ?: trim($result['output']) ?: 'Unable to add the file.');
}
$effects = array_values(array_unique(array_filter(array_map('trim', preg_split('/\\R/', $result['output']) ?: []),
    static fn (string $effect): bool => in_array($effect, ['add', 'extend', 'enable', 'disable', 'remove'], true))));
$warnings = array_values(array_filter(array_map('trim', preg_split('/\\R/', $result['error']) ?: []),
    static fn (string $line): bool => preg_match('/^\\[WARN\\](?:\\s|$)/', $line) === 1));
echo json_encode([
    'ok' => true,
    'paths' => $relativePaths,
    'effects' => $effects,
    'warnings' => $warnings,
    'message' => 'File entries updated.',
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
