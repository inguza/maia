<?php
/*
 * Copyright (c) 2026 Ola Lundqvist <ola@inguza.com>
 *
 * Licensed under the GNU General Public License v3.0.
 * See LICENSE-GPLv3.txt for the full license text.
 */

declare(strict_types=1);

namespace Maia\Web\Components\Panels\Approvals;

use Maia\Web\Core\Component;
use Maia\Web\Core\Script;
use Maia\Web\Core\Stylesheet;

require_once dirname(__DIR__, 3) . '/core/component.php';

final class ApprovalsPanel implements Component
{
    /** @return list<\\Maia\\Web\\Core\\Resource> */
    public function resources(): array
    {
        return [
            new Stylesheet('components/common.css'),
            new Stylesheet('components/panels/panel-content.css'),
            new Stylesheet('components/panels/approvals/panel.css'),
            new Script('core/api.js'),
            new Script('core/ui.js'),
            new Script('components/panels/mutation-queue.js'),
            new Script('components/panels/approvals/panel.js'),
        ];
    }

    public function render(): string
    {
        ob_start();
        require __DIR__ . '/template.php';
        return (string) ob_get_clean();
    }
}
