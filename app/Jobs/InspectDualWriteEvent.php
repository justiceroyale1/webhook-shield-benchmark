<?php

namespace App\Jobs;

use App\Models\WebhookEvent;
use App\Models\WebhookProcessingAttempt;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Queue\Queueable;
use Illuminate\Support\Facades\Redis;

class InspectDualWriteEvent implements ShouldQueue
{
    use Queueable;

    public function __construct(
        public readonly int $eventId,
        public readonly string $ackKey,
    ) {}

    public function handle(): void
    {
        $event = WebhookEvent::find($this->eventId);

        if (! $event) {
            WebhookProcessingAttempt::create([
                'webhook_event_id' => $this->eventId,
                'outcome' => 'event_missing',
                'message' => 'Webhook event was not visible to the worker.',
                'attempted_at' => now(),
            ]);

            Redis::setex($this->ackKey, 60, 'missing');

            return;
        }

        // Simulate actual webhook processing.
        $event->update([
            'status' => 'delivered',
        ]);

        WebhookProcessingAttempt::create([
            'webhook_event_id' => $this->eventId,
            'outcome' => 'delivered',
            'message' => 'Webhook event was successfully processed.',
            'attempted_at' => now(),
        ]);

        Redis::setex($this->ackKey, 60, 'found');
    }
}
