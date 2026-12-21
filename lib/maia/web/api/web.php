<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 * Commercial licensing is available separately.
 */

declare(strict_types=1);

require_once __DIR__ . '/../core/common.php';
require_once __DIR__ . '/../core/auth.php';

if (session_status() !== PHP_SESSION_ACTIVE) {
    session_start();
}

function maia_validate_environment(): void
{
    $home = getenv('MAIA_HOME');
    if (!$home || !is_dir($home)) {
    header('Content-Type: text/html; charset=utf-8');
        http_response_code(500);
        echo '<h1>MAIA configuration error</h1>';
        echo '<p>MAIA_HOME is not set to a valid MAIA directory.</p>';
        exit;
    }

    $bin = getenv('MAIA_BIN');
    if (!$bin || !is_file($bin) || !is_executable($bin)) {
    header('Content-Type: text/html; charset=utf-8');
        http_response_code(500);
        echo '<h1>MAIA configuration error</h1>';
        echo '<p>MAIA_BIN is not set to an executable MAIA binary.</p>';
        exit;
    }
}

function maia_workspace_base(): ?string
{
    $home = maia_home_dir();
    if ($home === null || $home === '') {
        return null;
    }
    return dirname($home);
}

function maia_expand_home_path(string $path): string
{
    $home = maia_workspace_base();
    if ($home === null || $home === '') {
        return $path;
    }
    if ($path === '~') {
        return $home;
    }
    if (str_starts_with($path, '~/') || str_starts_with($path, '~' . DIRECTORY_SEPARATOR)) {
        return $home . DIRECTORY_SEPARATOR . ltrim(substr($path, 2), '/\\');
    }
    if ($path !== '' && $path[0] !== '/' && !preg_match('/^[A-Za-z]:[\\\\\/]/', $path)) {
        return $home . DIRECTORY_SEPARATOR . $path;
    }
    return $path;
}

function maia_path_within_home(string $path): bool
{
    $home = maia_workspace_base();
    $resolvedHome = $home === null ? false : realpath($home);
    $resolvedPath = realpath($path);
    if ($resolvedHome === false || $resolvedPath === false) {
        return false;
    }
    $prefix = rtrim($resolvedHome, DIRECTORY_SEPARATOR . '/\\') . DIRECTORY_SEPARATOR;
    return $resolvedPath === $resolvedHome || str_starts_with($resolvedPath, $prefix);
}

function maia_workspace_root_path(string $name): ?string
{
    if (!preg_match('/^[A-Za-z0-9_.%+\\-]+$/', $name)) {
        return null;
    }
    $home = maia_home_dir();
    if ($home === null) {
        return null;
    }
    $metadata = $home . DIRECTORY_SEPARATOR . 'workspaces' . DIRECTORY_SEPARATOR
        . $name . DIRECTORY_SEPARATOR . 'workspace.myl';
    $configuredPath = myl_get($metadata, 'path');
    if ($configuredPath === null || $configuredPath === '') {
        return null;
    }
    $root = realpath(maia_expand_home_path($configuredPath));
    return $root !== false && is_dir($root) ? $root : null;
}

function maia_workspace_is_usable(string $name): bool
{
    static $cache = [];
    if (array_key_exists($name, $cache)) {
        return $cache[$name];
    }
    $root = maia_workspace_root_path($name);
    if ($root === null) {
        return $cache[$name] = false;
    }
    return $cache[$name] = (
        maia_policy_bool('allow_external_workspaces') ||
        maia_policy_bool('allow_external_workspace_paths') ||
        maia_path_within_home($root)
    );
}

function maia_relative_home_path(string $path): string
{
    $home = maia_workspace_base();
    $resolvedPath = realpath($path);
    if ($home === null || $home === '' || $resolvedPath === false) {
        return $path;
    }
    $resolvedHome = realpath($home);
    if ($resolvedHome === false) {
        return $path;
    }

    $baseParts = explode('/', trim(str_replace('\\', '/', $resolvedHome), '/'));
    $pathParts = explode('/', trim(str_replace('\\', '/', $resolvedPath), '/'));
    $common = 0;
    while (isset($baseParts[$common], $pathParts[$common]) &&
           $baseParts[$common] === $pathParts[$common]) {
        $common++;
    }
    $relative = array_merge(
        array_fill(0, count($baseParts) - $common, '..'),
        array_slice($pathParts, $common)
    );
    return $relative === [] ? '.' : implode('/', $relative);
}

function maia_session_exists(string $name): bool
{
    if (!preg_match('/^[A-Za-z0-9_.%+-]+$/', $name) || $name === '_EMPTY_') {
        return false;
    }

    $process = proc_open(
        [maia_binary(), 'session', 'exist', $name],
        [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
        $pipes,
        null,
        maia_environment()
    );
    if (!is_resource($process)) {
        return false;
    }
    fclose($pipes[0]);
    stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    stream_get_contents($pipes[2]);
    fclose($pipes[2]);
    return proc_close($process) === 0;
}

function maia_ensure_session(string $name): bool
{
    if (!preg_match('/^[A-Za-z0-9_.%+\\-]+$/', $name) || $name === '_EMPTY_') {
        return false;
    }

    $environment = maia_environment();
    $descriptors = [
        0 => ['pipe', 'r'],
        1 => ['pipe', 'w'],
        2 => ['pipe', 'w'],
    ];
    $run = static function (array $arguments) use ($descriptors, $environment): int {
        $process = proc_open(
            array_merge([maia_binary()], $arguments),
            $descriptors,
            $pipes,
            null,
            $environment
        );
        if (!is_resource($process)) {
            return 1;
        }
        fclose($pipes[0]);
        stream_get_contents($pipes[1]);
        fclose($pipes[1]);
        stream_get_contents($pipes[2]);
        fclose($pipes[2]);
        return proc_close($process);
    };

    if ($run(['session', 'exist', $name]) === 0) {
        return true;
    }

    return $run(['session', 'create', $name]) === 0;
}

/** @return array<int, string> */
function maia_sessions(): array
{
    $descriptors = [
        0 => ['pipe', 'r'],
        1 => ['pipe', 'w'],
        2 => ['pipe', 'w'],
    ];

    $process = proc_open(
        [maia_binary(), 'session', 'list'],
        $descriptors,
        $pipes,
        null,
        maia_environment()
    );

    if (!is_resource($process)) {
        return [];
    }

    fclose($pipes[0]);
    $output = stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    fclose($pipes[2]);
    proc_close($process);

    $sessions = [];
    foreach (preg_split('/\R/', (string) $output) as $line) {
        if (preg_match('/^\s*[* ]\s+(\S+)/', $line, $matches)) {
            $name = $matches[1];
            $name = preg_replace('/\(defunct\)$/', '', $name) ?? $name;
            $sessions[$name] = true;
        }
    }

    return array_keys($sessions);
}

function maia_session_workspace(string $session): ?string
{
    if (!preg_match('/^[A-Za-z0-9_.%+\\-]+$/', $session) || $session === '_EMPTY_') {
        return null;
    }
    $home = maia_home_dir();
    if ($home === null) {
        return null;
    }
    $metadata = $home . DIRECTORY_SEPARATOR . 'sessions' . DIRECTORY_SEPARATOR
        . $session . DIRECTORY_SEPARATOR . 'session.myl';
    $workspace = myl_get($metadata, 'workspace') ?? '';
    return preg_match('/^[A-Za-z0-9_.%+\\-]+$/', $workspace) ? $workspace : null;
}

function maia_session_is_usable(string $session): bool
{
    $workspace = maia_session_workspace($session);
    return $workspace === null || maia_workspace_is_usable($workspace);
}

function maia_selected_session(): ?string
{
    $headerSession = trim((string) ($_SERVER['HTTP_X_MAIA_SESSION'] ?? ''));
    $urlSession = trim((string) ($_SERVER['MAIA_URL_SESSION'] ?? ''));
    // Compatibility fallback for older clients that still use PHP sessions.
    $cookieSession = trim((string) ($_SESSION['maia_session'] ?? ''));
    $environmentSession = trim((string) (getenv('MAIA_SESSION') ?: ''));
    $selected = $headerSession !== '' ? $headerSession
        : ($urlSession !== '' ? $urlSession
            : ($cookieSession !== '' ? $cookieSession
                : ($environmentSession !== '' ? $environmentSession : null)));
    if ($selected !== null && !maia_session_is_usable($selected)) {
        return null;
    }
    return $selected;
}

/** @return array<string, string> */
function maia_environment(): array
{
    $environment = getenv();
    $profile = trim((string) ($_SERVER['HTTP_X_MAIA_PROFILE'] ?? ''));
    if ($profile === '') {
        $profile = trim((string) ($_SERVER['MAIA_URL_PROFILE'] ?? ''));
    }
    $workspace = trim((string) ($_SERVER['HTTP_X_MAIA_WORKSPACE'] ?? ''));
    $urlWorkspace = trim((string) ($_SERVER['MAIA_URL_WORKSPACE'] ?? ''));
    $homePage = trim((string) ($_SERVER['HTTP_X_MAIA_HOME'] ?? $_SERVER['MAIA_URL_HOME'] ?? ''));
    if ($workspace === '') {
        $workspace = $urlWorkspace;
    }

    $headerSession = trim((string) ($_SERVER['HTTP_X_MAIA_SESSION'] ?? ''));
    $urlSession = trim((string) ($_SERVER['MAIA_URL_SESSION'] ?? ''));
    $explicitSession = $headerSession !== '' ? $headerSession : $urlSession;

    if ($profile !== '') {
        // Profile pages select their own profile, independently of whichever
        // session or workspace happens to be selected by the PHP process.
        $environment['MAIA_SESSION'] = '_EMPTY_';
        $environment['MAIA_PROFILE'] = $profile;
        if ($workspace !== '' && maia_workspace_is_usable($workspace)) {
            $environment['MAIA_WORKSPACE'] = $workspace;
        } else {
            unset($environment['MAIA_WORKSPACE']);
        }
    } elseif ($explicitSession !== '') {
        // Session pages may also carry their associated workspace in the
        // page context. The session metadata is authoritative for both its
        // workspace and profile, so don't let those headers override it.
        $environment['MAIA_SESSION'] = maia_session_is_usable($explicitSession) ? $explicitSession : '_EMPTY_';
        unset($environment['MAIA_PROFILE'], $environment['MAIA_WORKSPACE']);
    } elseif ($workspace !== '') {
        // A workspace page has no session/profile context to inherit. Use the
        // workspace supplied by either the page header or URL and suppress
        // the default session's profile/workspace indirection.
        $environment['MAIA_SESSION'] = '_EMPTY_';
        if (maia_workspace_is_usable($workspace)) {
            $environment['MAIA_WORKSPACE'] = $workspace;
        } else {
            unset($environment['MAIA_WORKSPACE']);
        }
        unset($environment['MAIA_PROFILE']);
    } elseif ($homePage !== '') {
        // The home page is independent of any selected session, workspace,
        // or profile.
        $environment['MAIA_SESSION'] = '_EMPTY_';
        unset($environment['MAIA_PROFILE'], $environment['MAIA_WORKSPACE']);
    } else {
        $session = maia_selected_session();
        if ($session === null || $session === '') {
            unset($environment['MAIA_SESSION']);
        } else {
            $environment['MAIA_SESSION'] = $session;
        }
        // Session metadata, not stale process variables, determines related
        // workspace and profile context.
        unset($environment['MAIA_PROFILE'], $environment['MAIA_WORKSPACE']);
    }

    // Do not hold the PHP session lock while MAIA performs a long-running
    // operation such as send or history retrieval.
    if (session_status() === PHP_SESSION_ACTIVE) {
        session_write_close();
    }

    return $environment;
}

function maia_initial_session(): ?string
{
    $urlSession = trim((string) ($_SERVER['MAIA_URL_SESSION'] ?? ''));
    if ($urlSession !== '') {
        return $urlSession;
    }

    $selected = trim((string) ($_SESSION['maia_session'] ?? ''));
    if ($selected !== '') {
        return $selected;
    }

    $environmentSession = trim((string) (getenv('MAIA_SESSION') ?: ''));
    if ($environmentSession !== '') {
        return $environmentSession;
    }

    $process = proc_open(
        [maia_binary(), '--query', 'session'],
        [
            0 => ['pipe', 'r'],
            1 => ['pipe', 'w'],
            2 => ['pipe', 'w'],
        ],
        $pipes
    );

    if (!is_resource($process)) {
        return null;
    }

    fclose($pipes[0]);
    $session = trim((string) stream_get_contents($pipes[1]));
    fclose($pipes[1]);
    fclose($pipes[2]);
    proc_close($process);

    // --query session marks a missing metadata file with a trailing '!'.
    return rtrim($session, '!') ?: null;
}


// Every API endpoint uses the same explicit authentication cookie. The
// bootstrap page is handled by index.php and is intentionally not gated here.
$maiaWebRequestPath = maia_request_path();
if (str_starts_with($maiaWebRequestPath, '/api/')) {
    maia_require_auth();
}

/** @return list<array{text: string, path: string|null, session: string|null}> */
function maia_history_text_parts(string $text, ?string $workspaceRoot, ?string $sessionName = null): array
{
    $pattern = '/[A-Za-z0-9_-]+(?:[.\\/][A-Za-z0-9_-]+)+/';
    if ($workspaceRoot === null || $workspaceRoot === '' ||
        preg_match_all($pattern, $text, $matches, PREG_OFFSET_CAPTURE) === false ||
        empty($matches[0])) {
        return [['text' => $text, 'path' => null, 'session' => null]];
    }

    $parts = [];
    $offset = 0;
    $prefix = rtrim($workspaceRoot, DIRECTORY_SEPARATOR . '/\\') . DIRECTORY_SEPARATOR;
    foreach ($matches[0] as [$candidate, $byteOffset]) {
        // Do not split the host/path portion out of an HTTP(S) URL. The
        // session-history renderer handles URLs separately in JavaScript.
        if ($byteOffset >= 3 && substr($text, $byteOffset - 3, 3) === '://') {
            continue;
        }
        $candidateLength = strlen($candidate);
        if ($byteOffset > $offset) {
            $parts[] = ['text' => substr($text, $offset, $byteOffset - $offset), 'path' => null, 'session' => null];
        }
        $resolved = false;
        if ($candidate !== '' && !str_contains($candidate, "\0") &&
            !str_contains($candidate, '..')) {
            $candidatePath = realpath($workspaceRoot . DIRECTORY_SEPARATOR .
                str_replace(['/', '\\'], DIRECTORY_SEPARATOR, $candidate));
            if ($candidatePath !== false &&
                ($candidatePath === $workspaceRoot || str_starts_with($candidatePath, $prefix))) {
                $resolved = trim(str_replace('\\', '/', substr($candidatePath, strlen($workspaceRoot))), '/');
            }
        }
        $parts[] = [
            'text' => $candidate,
            'path' => $resolved === false ? null : $resolved,
            'session' => $resolved === false ? null : $sessionName,
        ];
        $offset = $byteOffset + $candidateLength;
    }
    if ($offset < strlen($text)) {
        $parts[] = ['text' => substr($text, $offset), 'path' => null, 'session' => null];
    }
    return $parts;
}

function maia_history_workspace_root(): ?string
{
    // Resolve from the request context so stale process environment values do
    // not override the workspace belonging to an explicitly selected session.
    $environment = maia_environment();
    $workspace = trim((string) ($environment['MAIA_WORKSPACE'] ?? ''));
    if ($workspace === '') {
        $session = maia_selected_session();
        $workspace = $session === null ? '' : (maia_session_workspace($session) ?: '');
    }
    if ($workspace === '' || !maia_workspace_is_usable($workspace)) {
        return null;
    }
    return maia_workspace_root_path($workspace);
}

function maia_history_change_set_ids(): array
{
    if (maia_selected_session() === null || maia_history_workspace_root() === null) {
        return [];
    }
    $process = proc_open(
        [maia_binary(), 'change', 'list', '--all'],
        [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
        $pipes,
        null,
        maia_environment()
    );
    if (!is_resource($process)) {
        return [];
    }
    fclose($pipes[0]);
    $output = (string) stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    stream_get_contents($pipes[2]);
    fclose($pipes[2]);
    if (proc_close($process) !== 0) {
        return [];
    }

    $ids = [];
    foreach (preg_split('/\\R/', $output) as $line) {
        if (preg_match('/^\\s*([A-Za-z0-9_.+\\-]+)\\s+set\\s+(?:pending|applied|skipped|running|finished|failed)(?:\\s|$)/', $line, $match)) {
            $ids[$match[1]] = true;
        }
    }
    return $ids;
}

function maia_annotate_history_response(string $output): string
{
    // This callback only adds optional file/change annotations. Decoding a
    // large history into PHP arrays can require many times the JSON size, so
    // leave large responses untouched rather than exhausting PHP-FPM memory.
    if (strlen($output) > 1_048_576) {
        return $output;
    }

    $response = json_decode($output, true);
    if (!is_array($response) || !is_array($response['items'] ?? null)) {
        return $output;
    }
    $root = maia_history_workspace_root();
    $sessionName = maia_selected_session();
    $changeSets = $root !== null && $sessionName !== null ? maia_history_change_set_ids() : [];
    foreach ($response['items'] as &$item) {
        if (is_array($item) && ($item['hidden'] ?? false) !== true &&
            ($item['hidden'] ?? 0) !== 1 && ($item['hidden'] ?? '') !== 'true') {
            if (array_key_exists('content', $item) && is_string($item['content'])) {
                $item['contentParts'] = maia_history_text_parts($item['content'], $root, $sessionName);
            }
            if (is_array($item['backup'] ?? null) &&
                is_string($item['backup']['content'] ?? null)) {
                $item['backup']['contentParts'] = maia_history_text_parts($item['backup']['content'], $root, $sessionName);
            }
            $timestamp = trim((string) ($item['timestamp'] ?? ''));
            $id = trim((string) ($item['id'] ?? ''));
            $changeId = $timestamp !== '' && $id !== '' ? $timestamp . '-' . $id : '';
            if ($changeId !== '' && isset($changeSets[$changeId])) {
                $item['changeId'] = $changeId;
                $item['changeUrl'] = maia_base_path() . '/changes/' . rawurlencode((string) $sessionName) . '/' . rawurlencode($changeId);
            }
        }
    }
    unset($item);
    return json_encode($response, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
}

if ($maiaWebRequestPath === '/api/history/show') {
    ob_start('maia_annotate_history_response');
}
