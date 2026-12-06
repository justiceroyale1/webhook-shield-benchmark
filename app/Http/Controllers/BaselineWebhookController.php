<?php

namespace App\Http\Controllers;

use App\Services\BenchmarkWorkService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class BaselineWebhookController extends Controller
{
    public function __invoke(Request $request, string $source): JsonResponse
    {
        $rawPayload = $request->getContent();
        $data = json_decode($rawPayload, true) ?? [];

        // Perform equivalent cryptographic verification so CPU work is fair
        if (! $this->verifySignature($request, $source, $rawPayload)) {
            return response()->json(['error' => 'Invalid signature'], 401);
        }

        $eventId = $data['id']
            ?? $request->header('X-GitHub-Delivery')
            ?? $request->header('X-Shopify-Webhook-Id')
            ?? uniqid('evt_', true);

        // Execute heavy work synchronously (this is what saturates PHP-FPM & Postgres under spikes)
        BenchmarkWorkService::process('baseline', $source, (string) $eventId);

        return response()->json(['status' => 'processed']);
    }

    private function verifySignature(Request $request, string $source, string $rawPayload): bool
    {
        if ($source === 'stripe') {
            $sigHeader = (string) $request->header('Stripe-Signature');
            preg_match('/t=(\d+),v1=([a-f0-9]+)/', $sigHeader, $matches);
            if (count($matches) !== 3) {
                return false;
            }
            $expected = hash_hmac('sha256', "{$matches[1]}.{$rawPayload}", (string) config('webhook-shield.sources.stripe.secret'));
            return hash_equals($expected, $matches[2]);
        }

        if ($source === 'github') {
            $sigHeader = (string) $request->header('X-Hub-Signature-256');
            $expected = 'sha256=' . hash_hmac('sha256', $rawPayload, (string) config('webhook-shield.sources.github.secret'));
            return hash_equals($expected, $sigHeader);
        }

        if ($source === 'shopify') {
            $sigHeader = (string) $request->header('X-Shopify-Hmac-Sha256');
            $expected = base64_encode(hash_hmac('sha256', $rawPayload, (string) config('webhook-shield.sources.shopify.secret'), true));
            return hash_equals($expected, $sigHeader);
        }

        return false;
    }
}
