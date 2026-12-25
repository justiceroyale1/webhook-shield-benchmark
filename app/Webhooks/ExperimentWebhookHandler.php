<?php

namespace App\Webhooks;

use App\Services\ExperimentWorkService;
use RuntimeException;
use WebhookShield\Application\Contracts\WebhookHandlerContract;
use WebhookShield\Domain\Entities\WebhookEvent;

class ExperimentWebhookHandler implements WebhookHandlerContract
{
    public function handle(WebhookEvent $event): void
    {
        $payload = json_decode($event->payload->raw(), true);

        // Lets an experiment make the first attempts fail, as a handler does
        // when a service that it calls is down.
        if ($event->attempts <= (int) ($payload['data']['object']['fail_attempts'] ?? 0)) {
            throw new RuntimeException('Failure requested by the experiment.');
        }

        ExperimentWorkService::process(
            $event->source,
            $event->idempotencyKey->value(),
            (int) ($payload['data']['object']['work_seconds'] ?? 0),
        );
    }
}
