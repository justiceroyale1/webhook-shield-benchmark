<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        $eventsTable = (string) config('webhook-shield.table_names.events', 'webhook_shield_events');

        Schema::create($eventsTable, function (Blueprint $table): void {
            $table->uuid('id')->primary();
            $table->string('source', 64);
            $table->string('event_type', 128);
            $table->string('idempotency_key', 255);
            $table->longText('payload');
            $table->json('headers')->nullable();
            $table->string('status', 32);
            $table->unsignedInteger('attempts')->default(0);
            $table->text('last_error')->nullable();
            $table->timestamp('received_at');
            $table->timestamp('dispatched_at')->nullable();
            $table->timestamp('processed_at')->nullable();
            $table->timestamp('next_retry_at')->nullable();
            $table->timestamps();

            // 1. Atomic deduplication via insertOrIgnore() / ON CONFLICT DO NOTHING
            $table->unique(['source', 'idempotency_key'], 'webhook_shield_events_source_idempotency_unique');

            // 2. Outbox relay lookup for undispatched events
            $table->index(['dispatched_at', 'created_at'], 'webhook_shield_events_undispatched_index');

            // 3. Dashboard filtering by source/status & retry scheduling
            $table->index(['source', 'status', 'created_at'], 'webhook_shield_events_source_status_created_index');
            $table->index(['status', 'next_retry_at'], 'webhook_shield_events_status_retry_index');

            // 4. Default dashboard pagination (ORDER BY created_at DESC)
            $table->index('created_at', 'webhook_shield_events_created_at_index');
        });
    }

    public function down(): void
    {
        $eventsTable = (string) config('webhook-shield.table_names.events', 'webhook_shield_events');

        Schema::dropIfExists($eventsTable);
    }
};
