<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 * Licensed under the GNU General Public License v3.0.
 */

declare(strict_types=1);

namespace Maia\Web\Components\Panels\Files;

use Maia\Web\Core\Component;
use Maia\Web\Core\Script;
use Maia\Web\Core\Stylesheet;

require_once dirname(__DIR__, 3) . '/core/component.php';

final class KnownFilesPanel implements Component
{
    /** @return list<\Maia\Web\Core\Resource> */
    public function resources(): array
    {
        return [
            new Stylesheet('components/common.css'),
            new Stylesheet('components/action-menu/component.css'),
            new Stylesheet('components/panels/files/component.css'),
            new Script('core/api.js'),
            new Script('components/action-menu/component.js'),
            new Script('core/ui.js'),
            new Script('components/panels/mutation-queue.js'),
            new Script('components/panels/files/component.js'),
        ];
    }

    public function render(): string
    {
        ob_start();
        require __DIR__ . '/template.php';
        return (string) ob_get_clean();
    }
}
