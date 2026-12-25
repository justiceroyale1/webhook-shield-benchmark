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
            'rate_limit' => '100000/minute',
            'max_attempts' => 5,
            'handler' => env('WEBHOOK_SHIELD_STRIPE_HANDLER', BenchmarkWebhookHandler::class),
        ],
        'github' => [
            'enabled' => true,
            'verifier' => GitHubSignatureVerifier::class,
            'secret' => env('GITHUB_WEBHOOK_SECRET'),
            'idempotency_extractor' => SourceIdempotencyKeyExtractor::class,
            'headers' => ['X-Hub-Signature-256', 'X-GitHub-Event', 'X-GitHub-Delivery'],
            'event_type_header' => 'X-GitHub-Event',
            'rate_limit' => '5000/minute',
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
            'rate_limit' => '10000/minute',
            'max_attempts' => 5,
            'handler' => BenchmarkWebhookHandler::class,
        ],
    ],

    // Infrastructure table names used by migrations and Eloquent models.
    'table_names' => [
        'events' => 'webhook_shield_events',
        'attempts' => 'webhook_shield_attempts',
    ],

    // Queue connection and queue name for processing jobs.
    'queue' => [
        'connection' => env('WEBHOOK_SHIELD_QUEUE_CONNECTION'),
        'name' => env('WEBHOOK_SHIELD_QUEUE'),
    ],

    // Retry delays, in seconds, keyed by retry sequence.
    'backoff_seconds' => [1, 2, 4, 8, 15],

    // Randomization factor (0.0 to 1.0) applied to retry delays to prevent thundering herds.
    'backoff_jitter' => env('WEBHOOK_SHIELD_BACKOFF_JITTER', 0.2),

    // Maximum bulk replay traffic, expressed as Laravel-style rate limits.
    'replay_rate_limit' => '5000/minute',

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

    /*
    |--------------------------------------------------------------------------
    | Strict JSON Validation
    |--------------------------------------------------------------------------
    |
    | Determines whether incoming webhook payloads are strictly validated as
    | well-formed JSON during HTTP ingestion before acknowledging with 202.
    |
    | When disabled (default), cryptographic signature verification still runs
    | against the raw payload, and JSON parsing is deferred to the async
    | worker—saving CPU and memory on constrained environments.
    |
    | When enabled, payloads with invalid JSON syntax are rejected immediately
    | with a 400 Malformed response, even if the signature is valid.
    |
    */
    'strict_json_validation' => (bool) env('WEBHOOK_SHIELD_STRICT_JSON', false),

    /*
    |--------------------------------------------------------------------------
    | Database Outbox Relay Settings
    |--------------------------------------------------------------------------
    |
    | Controls how persisted events that were not immediately dispatched to
    | the queue (e.g., due to a temporary Redis outage or network blip during
    | ingestion) are recovered and re-queued for processing.
    |
    | - enabled: When true (default), automatically registers a 1-minute
    |            scheduled sweep (`webhook-shield:relay`) to recover any
    |            undispatched events. Set to false if you prefer to schedule
    |            or trigger the relay command manually.
    |
    | - grace_seconds: The minimum age (in seconds) an undispatched event
    |                  (`dispatched_at IS NULL`) must reach before the relay
    |                  considers it stuck and re-dispatches it. Prevents
    |                  duplicate dispatches for events currently in flight.
    |                  Defaults to 15 seconds.
    |
    */
    'relay' => [
        'enabled' => env('WEBHOOK_SHIELD_RELAY_ENABLED', true),
        'grace_seconds' => env('WEBHOOK_SHIELD_RELAY_GRACE_SECONDS', 15),
    ],

    /*
    |--------------------------------------------------------------------------
    | Redis Connection
    |--------------------------------------------------------------------------
    |
    | The name of the Redis connection (defined in config/database.php) that
    | Webhook Shield will use for deduplication and stream buffering. Using a
    | dedicated connection is recommended so cache flushes do not wipe out
    | unprocessed webhooks or active idempotency locks.
    |
    */
    'redis' => [
        'connection' => env('WEBHOOK_SHIELD_REDIS_CONNECTION', 'default'),
    ],

    /*
    |--------------------------------------------------------------------------
    | Stream Buffer & Idempotency Settings
    |--------------------------------------------------------------------------
    |
    | Controls how verified incoming webhooks are deduplicated, buffered, and
    | drained into persistent storage for asynchronous processing.
    |
    | - driver: The ingestion buffer backend to use ("redis" or "database").
    |           "redis" atomically deduplicates incoming events via Lua and
    |           appends them to provider-sharded Redis Streams for low-latency,
    |           high-throughput ingestion. "database" writes directly to your
    |           SQL transactional outbox without requiring Redis.
    |
    | - consumer: How buffered Redis Stream entries are drained ("queue" or
    |             "daemon"). "queue" (default) requires zero extra processes—a
    |             debounced queue job is dispatched onto your existing Laravel
    |             queue workers whenever new events arrive. "daemon" disables
    |             job dispatching so a dedicated long-running Supervisor worker
    |             (`php artisan webhook-shield:consume`) can drain continuously.
    |
    | - schedule_fallback: When true (default) and using driver="redis" with
    |                      consumer="queue", registers a 1-minute scheduled
    |                      sweep (`webhook-shield:consume --once`) as a self-
    |                      healing safety net in case a queue worker crashes
    |                      mid-drain. Set to false if managing sweeps manually.
    |
    | - prefix: The base namespace prepended to all Redis keys created by the
    |           buffer (e.g., `webhook-shield:{stripe}:stream`). Avoid adding
    |           `{...}` braces here unless you intentionally want to override
    |           per-provider Redis Cluster hash-slot sharding.
    |
    | - consumer_group: The Redis Stream consumer group name shared by all
    |                   drainer workers (`DrainWebhookStreamJob` and
    |                   `webhook-shield:consume`) so each message is delivered
    |                   to only one worker and tracked for crash recovery via
    |                   XAUTOCLAIM. Defaults to "webhook-shield-consumers".
    |
    | - idempotency_ttl: How long (in seconds) processed event IDs remain in
    |                    Redis to reject duplicate webhook retries. Defaults to
    |                    86400 seconds (24 hours).
    |
    | - max_stream_length: Approximate cap (`MAXLEN ~`) on entries retained per
    |                      provider stream to prevent unbounded Redis memory
    |                      growth under traffic spikes. Defaults to 100,000.
    |
    | - drain_batch_size: Maximum number of stream entries read, bulk-inserted,
    |                     and acknowledged per XREADGROUP cycle. Higher values
    |                     reduce DB and Redis round-trips, while lower values
    |                     keep memory usage low on large payloads. Defaults to 100.
    |
    | - drain_max_batches: Maximum number of batches a single `DrainWebhookStreamJob`
    |                      run will process before yielding and self-chaining
    |                      (up to `drain_batch_size * drain_max_batches` events
    |                      per job). Prevents runaway jobs from hitting queue
    |                      timeouts. Defaults to 10.
    |
    */
    'buffer' => [
        'driver' => env('WEBHOOK_SHIELD_BUFFER_DRIVER', 'redis'),
        'consumer' => env('WEBHOOK_SHIELD_BUFFER_CONSUMER', 'queue'),
        'schedule_fallback' => (bool) env('WEBHOOK_SHIELD_BUFFER_SCHEDULE_FALLBACK', true),
        'prefix' => env('WEBHOOK_SHIELD_BUFFER_PREFIX', 'webhook-shield'),
        'consumer_group' => env('WEBHOOK_SHIELD_BUFFER_CONSUMER_GROUP', 'webhook-shield-consumers'),
        'idempotency_ttl' => (int) env('WEBHOOK_SHIELD_IDEMPOTENCY_TTL', 86400),
        'max_stream_length' => (int) env('WEBHOOK_SHIELD_MAX_STREAM_LENGTH', 100000),
        'drain_batch_size' => (int) env('WEBHOOK_SHIELD_DRAIN_BATCH_SIZE', 500),
        'drain_max_batches' => (int) env('WEBHOOK_SHIELD_DRAIN_MAX_BATCHES', 20),
    ],
];
