<?php

namespace App\Webhooks;

use App\Services\BenchmarkWorkService;
use WebhookShield\Application\Contracts\WebhookHandlerContract;
use WebhookShield\Domain\Entities\WebhookEvent;

class BenchmarkWebhookHandler implements WebhookHandlerContract
{
    public function handle(WebhookEvent $event): void
    {
        BenchmarkWorkService::process('shield', $event->source, $event->id);
    }
}
