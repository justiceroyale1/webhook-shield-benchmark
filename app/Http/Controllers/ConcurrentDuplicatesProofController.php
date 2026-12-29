<?php

namespace App\Http\Controllers;

use App\Models\WebhookEvent;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

class ConcurrentDuplicatesProofController
{
    /**
     * Plain Laravel: looks for the event, then saves it. Two copies that arrive
     * together can both look before either has been saved.
     */
    public function checkThenSave(Request $request): JsonResponse
    {
        $id = $request->string('id')->toString();

        if (WebhookEvent::where('event_id', $id)->exists()) {
            return response()->json(['duplicate' => true]);
        }

        WebhookEvent::create([
            'provider' => 'stripe',
            'event_id' => $id,
            'payload' => $request->all(),
            'status' => 'ingested',
        ]);

        return response()->json(['accepted' => true], 202);
    }

    /**
     * Plain Laravel: tries to save the event, and lets the table's unique index
     * decide whether it is a repeat.
     */
    public function uniqueIndex(Request $request): JsonResponse
    {
        $added = DB::table('unique_webhook_events')->insertOrIgnore([
            'provider' => 'stripe',
            'event_id' => $request->string('id')->toString(),
            'payload' => $request->getContent(),
            'status' => 'ingested',
            'created_at' => now(),
            'updated_at' => now(),
        ]);

        if ($added === 0) {
            return response()->json(['duplicate' => true]);
        }

        return response()->json(['accepted' => true], 202);
    }
}
