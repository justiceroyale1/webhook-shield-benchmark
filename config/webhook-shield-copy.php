<?php

declare(strict_types=1);
use App\Webhooks\BenchmarkWebhookHandler;
use WebhookShield\Infrastructure\Idempotency\SourceIdempotencyKeyExtractor;
use WebhookShield\Infrastructure\Verifiers\GitHubSignatureVerifier;
use WebhookShield\Infrastructure\Verifiers\ShopifySignatureVerifier;
use WebhookShield\Infrastructure\Verifiers\StripeSignatureVerifier;

return [
    // Package feature switch.
    'enabled' => env('WEBHOOK_SHIELD_ENABLED', true),

    // Per-provider ingestion, processing, and handler settings.
    'sources' => [
        'stripe' => [
            'enabled' => true,
            'verifier' => StripeSignatureVerifier::class,
            'secret' => env('STRIPE_WEBHOOK_SECRET'),
            'idempotency_extractor' => SourceIdempotencyKeyExtractor::class,
            'headers' => ['Stripe-Signature', 'X-Stripe-Event-Type'],
            'event_type_payload_field' => 'type',
            'rate_limit' => '120/minute',
            'max_attempts' => 5,
            'handler' => BenchmarkWebhookHandler::class,
        ],
        'github' => [
            'enabled' => true,
            'verifier' => GitHubSignatureVerifier::class,
            'secret' => env('GITHUB_WEBHOOK_SECRET'),
            'idempotency_extractor' => SourceIdempotencyKeyExtractor::class,
            'headers' => ['X-Hub-Signature-256', 'X-GitHub-Event', 'X-GitHub-Delivery'],
            'event_type_header' => 'X-GitHub-Event',
            'rate_limit' => '60/minute',
            'max_attempts' => 5,
            'handler' => BenchmarkWebhookHandler::class,
        ],
        'shopify' => [
            'enabled' => true,
            'verifier' => ShopifySignatureVerifier::class,
            'secret' => env('SHOPIFY_WEBHOOK_SECRET'),
            'idempotency_extractor' => SourceIdempotencyKeyExtractor::class,
            'headers' => ['X-Shopify-Hmac-Sha256', 'X-Shopify-Topic', 'X-Shopify-Webhook-Id'],
            'event_type_header' => 'X-Shopify-Topic',
            'rate_limit' => '120/minute',
            'max_attempts' => 5,
            'handler' => BenchmarkWebhookHandler::class,
        ],
    ],


    // Infrastructure table names used by migrations and Eloquent models.
    'table_names' => [
        'events' => 'webhook_shield_events',
        'attempts' => 'webhook_shield_attempts',
        'outbox' => 'webhook_shield_outbox',
    ],

    // Queue connection and queue name for processing jobs.
    'queue' => [
        'connection' => env('WEBHOOK_SHIELD_QUEUE_CONNECTION'),
        'queue' => env('WEBHOOK_SHIELD_QUEUE'),
    ],

    // Retry delays, in seconds, keyed by retry sequence.
    'backoff_seconds' => [10, 60, 300, 1800, 7200],

    // Maximum bulk replay traffic, expressed as Laravel-style rate limits.
    'replay_rate_limit' => '30/minute',

    // Allowed signature timestamp skew, in seconds.
    'timestamp_tolerance' => 300,

    // Lifetime of ingestion locks, in seconds.
    'lock_ttl_seconds' => env('WEBHOOK_SHIELD_LOCK_TTL_SECONDS', 10),

    // Seconds before a queue job retries after another processing attempt holds its lock.
    'concurrency_release_seconds' => env('WEBHOOK_SHIELD_CONCURRENCY_RELEASE_SECONDS', 5),

    // Default age, in days, before retained events may be pruned.
    'retention_days' => 30,

    // Dashboard route enablement, path, and middleware.
    'dashboard' => [
        'enabled' => true,
        'path' => 'webhook-shield',
        'middleware' => ['web', 'auth'],
    ],
];
