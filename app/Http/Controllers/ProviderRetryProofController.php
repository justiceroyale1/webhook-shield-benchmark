<?php

namespace App\Http\Controllers;

use App\Jobs\ProcessExperimentWebhook;
use App\Models\WebhookEvent;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class ProviderRetryProofController
{
    /**
     * Plain Laravel: saves the event, ignores repeats, then queues a job.
     */
    public function __invoke(Request $request): JsonResponse
    {
        $event = WebhookEvent::firstOrCreate(
            ['event_id' => $request->string('id')->toString()],
            [
                'provider' => 'stripe',
                'payload' => $request->all(),
                'status' => 'ingested',
            ],
        );

        if (! $event->wasRecentlyCreated) {
            return response()->json(['status' => 'duplicate']);
        }

        ProcessExperimentWebhook::dispatch($event->event_id);

        return response()->json(['status' => 'accepted'], 202);
    }
}
