<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 * Commercial licensing is available separately.
 */

declare(strict_types=1);

$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
$scriptName = parse_url((string) ($_SERVER['SCRIPT_NAME'] ?? ''), PHP_URL_PATH);
$basePath = $scriptName === '' ? '' : rtrim(str_replace('\\', '/', dirname($scriptName)), '/');
if ($basePath === '.' || $basePath === '/') {
    $basePath = '';
}
if ($basePath !== '' && ($path === $basePath || str_starts_with($path, $basePath . '/'))) {
    $path = substr($path, strlen($basePath));
    $path = $path === '' ? '/' : $path;
}

if ($path === '/status') {
    header('Content-Type: text/plain; charset=utf-8');
    echo "OK\n";
    return true;
}

// Authenticate the root request before redirecting it to the canonical
// session URL. This prevents an unauthenticated client from being redirected
// before the authentication bootstrap has run.
if ($path === '/' || $path === '') {
    require_once __DIR__ . '/api/web.php';
    maia_validate_environment();
    maia_authenticate_page();

    $session = trim((string) (getenv('MAIA_SESSION') ?: 'default'));
    if (!maia_ensure_session($session)) {
        http_response_code(500);
        header('Content-Type: text/plain; charset=utf-8');
        echo "Unable to ensure the default MAIA session exists.\n";
        exit;
    }
    header('Location: ' . ($basePath ?: '') . '/session/' . rawurlencode($session), true, 302);
    exit;
}

if (preg_match('#^/changes/([^/]+)/([^/]+)$#', $path, $changeMatches)) {
    $session = rawurldecode($changeMatches[1]);
    $changeId = rawurldecode($changeMatches[2]);
    if (!preg_match('/^[A-Za-z0-9_.%+\\-]+$/', $session) ||
        !preg_match('/^[A-Za-z0-9_.+\\-]+$/', $changeId)) {
        http_response_code(404);
        header('Content-Type: text/plain; charset=utf-8');
        echo 'Change not found.' . PHP_EOL;
        return true;
    }
    $_SERVER['MAIA_URL_SESSION'] = $session;
    require_once __DIR__ . '/api/web.php';
    maia_validate_environment();
    maia_authenticate_page();
    if (!maia_session_exists($session)) {
        http_response_code(404);
        header('Content-Type: text/plain; charset=utf-8');
        echo 'Change not found.' . PHP_EOL;
        return true;
    }
    $_SERVER['MAIA_URL_CHANGE_ID'] = $changeId;
    require __DIR__ . '/pages/change/page.php';
    return true;
}

if (preg_match('#^/session/([^/]+)(?:/(.*))?$#', $path, $matches)) {
    $session = rawurldecode($matches[1]);
    $relativePath = rawurldecode($matches[2] ?? '');
    if ($session === '' || !preg_match('/^[A-Za-z0-9_.%+-]+$/', $session) ||
        str_contains($relativePath, "\0") || str_contains($relativePath, "\n") ||
        str_contains($relativePath, "\r")) {
        http_response_code(404);
        echo "Session not found.\n";
        return true;
    }
    $_SERVER['MAIA_URL_SESSION'] = $session;
    require_once __DIR__ . '/api/web.php';
    maia_validate_environment();
    maia_authenticate_page();
    if (!maia_session_exists($session)) {
        http_response_code(404);
        header('Content-Type: text/plain; charset=utf-8');
        echo 'Session ' . $session . ' does not exist.' . PHP_EOL;
        return true;
    }
    if ($relativePath !== '' || (string) ($_GET['workspace'] ?? '') === '1') {
        $workspace = maia_session_workspace($session);
        if ($workspace === null) {
            http_response_code(404);
            echo "Session workspace not found.\n";
            return true;
        }
        $_SERVER['MAIA_URL_WORKSPACE'] = $workspace;
        $_SERVER['MAIA_URL_WORKSPACE_PATH'] = trim(str_replace('\\', '/', $relativePath), '/');
        $_SERVER['MAIA_URL_SESSION_WORKSPACE'] = '1';
        if ($relativePath !== '') {
            require __DIR__ . '/pages/filesystem/page.php';
            return true;
        }
    }
    require __DIR__ . '/pages/session/page.php';
    return true;
}

if (preg_match('#^/workspace/([^/]+)(?:/(.*))?$#', $path, $matches)) {
    $workspace = rawurldecode($matches[1]);
    $relativePath = rawurldecode($matches[2] ?? '');
    if ($workspace === '' || !preg_match('/^[A-Za-z0-9_.%+\-]+$/', $workspace) ||
        str_contains($relativePath, "\0") || str_contains($relativePath, "\n") ||
        str_contains($relativePath, "\r")) {
        http_response_code(404);
        echo "Workspace not found.\n";
        return true;
    }
    $_SERVER['MAIA_URL_WORKSPACE'] = $workspace;
    if (preg_match('#^profiles/([^/]+)$#', $relativePath, $profileMatches)) {
        $profile = $profileMatches[1];
        if ($profile === '' || !preg_match('/^[A-Za-z0-9_.%+\\-]+$/', $profile)) {
            http_response_code(404);
            echo "Profile not found.\\n";
            return true;
        }
        $_SERVER['MAIA_URL_PROFILE'] = $profile;
        require __DIR__ . '/pages/profile/page.php';
        return true;
    }
    $_SERVER['MAIA_URL_WORKSPACE_PATH'] = trim(str_replace('\\', '/', $relativePath), '/');
    if ($_SERVER['MAIA_URL_WORKSPACE_PATH'] !== '') {
        require __DIR__ . '/pages/filesystem/page.php';
    } else {
        require __DIR__ . '/pages/workspace/page.php';
    }
    return true;
}

if (preg_match('#^/profiles/([^/]+)$#', $path, $matches)) {
    $profile = rawurldecode($matches[1]);
    if ($profile === '' || !preg_match('/^[A-Za-z0-9_.%+\\-]+$/', $profile)) {
        http_response_code(404);
        echo "Profile not found.\n";
        return true;
    }
    $_SERVER['MAIA_URL_PROFILE'] = $profile;
    require __DIR__ . '/pages/profile/page.php';
    return true;
}

if ($path === '/home') {
    $_SERVER['MAIA_URL_HOME'] = 'home';
    require __DIR__ . '/pages/home/page.php';
    return true;
}

if ($path === '/qr') {
    require __DIR__ . '/qr.php';
    return true;
}

$routes = [
    '/api/send' => __DIR__ . '/api/send.php',
    '/api/history/show' => __DIR__ . '/api/history/show.php',
    '/api/history/action' => __DIR__ . '/api/history/action.php',
    '/api/history/run' => __DIR__ . '/api/history/run.php',
    '/api/session/list' => __DIR__ . '/api/session/list.php',
    '/api/session/groups' => __DIR__ . '/api/session/groups.php',
    '/api/session/lock-status' => __DIR__ . '/api/session/lock-status.php',
    '/api/session/cancel' => __DIR__ . '/api/session/cancel.php',
    '/api/session/pause' => __DIR__ . '/api/session/pause.php',
    '/api/session/select' => __DIR__ . '/api/session/select.php',
    '/api/session/delete' => __DIR__ . '/api/session/delete.php',
    '/api/session/rename' => __DIR__ . '/api/session/rename.php',
    '/api/session/create' => __DIR__ . '/api/session/create.php',
    '/api/session/settings' => __DIR__ . '/api/session/settings.php',
    '/api/session/usage' => __DIR__ . '/api/session/usage.php',
    '/api/home/usage' => __DIR__ . '/api/home/usage.php',
    '/api/session/input-count' => __DIR__ . '/api/session/input-count.php',
    '/api/workspace/list' => __DIR__ . '/api/workspace/list.php',
    '/api/workspace/create' => __DIR__ . '/api/workspace/create.php',
    '/api/workspace/delete' => __DIR__ . '/api/workspace/delete.php',
    '/api/workspace/settings' => __DIR__ . '/api/workspace/settings.php',
    '/api/workspace/complete' => __DIR__ . '/api/workspace/complete.php',
    '/api/workspace/files' => __DIR__ . '/api/workspace/files.php',
    '/api/workspace/operation' => __DIR__ . '/api/workspace/operation.php',
    '/api/workspace/upload' => __DIR__ . '/api/workspace/upload.php',
    '/api/profile/create' => __DIR__ . '/api/profile/create.php',
    '/api/profile/delete' => __DIR__ . '/api/profile/delete.php',
    '/api/profile/settings' => __DIR__ . '/api/profile/settings.php',
    '/api/task' => __DIR__ . '/api/task.php',
    '/api/file/list' => __DIR__ . '/api/file/list.php',
    '/api/file/add' => __DIR__ . '/api/file/add.php',
    '/api/file/clear' => __DIR__ . '/api/file/clear.php',
    '/api/file/event' => __DIR__ . '/api/file/event.php',
    '/api/file/add-selection' => __DIR__ . '/api/file/add-selection.php',
    '/api/file/complete' => __DIR__ . '/api/file/complete.php',
    '/api/file/forget' => __DIR__ . '/api/file/forget.php',
    '/api/change/list' => __DIR__ . '/api/change/list.php',
    '/api/change/show' => __DIR__ . '/api/change/show.php',
    '/api/change/action' => __DIR__ . '/api/change/action.php',
    '/api/system/behavior' => __DIR__ . '/api/system/behavior.php',
    '/api/config/context' => __DIR__ . '/api/config/context.php',
    '/api/tool/context' => __DIR__ . '/api/tool/context.php',
    '/api/instruction/context' => __DIR__ . '/api/instruction/context.php',
    '/api/tool/append' => __DIR__ . '/api/tool/append.php',
    '/api/tool/disable' => __DIR__ . '/api/tool/disable.php',
    '/api/tool/clear' => __DIR__ . '/api/tool/clear.php',
    '/api/tool/delete' => __DIR__ . '/api/tool/delete.php',
    '/api/approval/context' => __DIR__ . '/api/approval/context.php',
    '/api/approval/refresh' => __DIR__ . '/api/approval/refresh.php',
    '/api/approval/append' => __DIR__ . '/api/approval/append.php',
    '/api/approval/disable' => __DIR__ . '/api/approval/disable.php',
    '/api/approval/change' => __DIR__ . '/api/approval/change.php',
    '/api/approval/clear' => __DIR__ . '/api/approval/clear.php',
    '/api/approval/delete' => __DIR__ . '/api/approval/delete.php',
    '/api/skill/context' => __DIR__ . '/api/skill/context.php',
    '/api/auth/context' => __DIR__ . '/api/auth/context.php',
];

if (isset($routes[$path])) {
    require $routes[$path];
    return true;
}

// Let PHP's built-in server handle existing static files and PHP files.
$file = __DIR__ . $path;
if (is_file($file)) {
    return false;
}

http_response_code(404);
header('Content-Type: text/plain; charset=utf-8');
echo "Not found.\n";
return true;
