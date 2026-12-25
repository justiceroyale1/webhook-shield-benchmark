<?php

namespace App\Jobs;

use App\Services\ExperimentWorkService;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Queue\Queueable;

class ProcessExperimentWebhook implements ShouldQueue
{
    use Queueable;

    public function __construct(
        public readonly string $eventId,
    ) {}

    public function handle(): void
    {
        ExperimentWorkService::process('stripe', $this->eventId);
    }
}
