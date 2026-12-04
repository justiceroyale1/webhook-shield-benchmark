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
            $table->string('source');
            $table->string('event_type');
            $table->string('idempotency_key');
            $table->longText('payload');
            $table->json('headers')->nullable();
            $table->string('status');
            $table->unsignedInteger('attempts')->default(0);
            $table->text('last_error')->nullable();
            $table->timestamp('received_at');
            $table->timestamp('processed_at')->nullable();
            $table->timestamp('next_retry_at')->nullable();
            $table->timestamps();

            $table->unique(['source', 'idempotency_key'], 'webhook_shield_events_source_idempotency_unique');
            $table->index(['source', 'status', 'created_at'], 'webhook_shield_events_source_status_created_index');
            $table->index(['event_type', 'created_at'], 'webhook_shield_events_type_created_index');
            $table->index(['status', 'next_retry_at'], 'webhook_shield_events_status_retry_index');
        });
    }

    public function down(): void
    {
        Schema::dropIfExists((string) config('webhook-shield.table_names.events', 'webhook_shield_events'));
    }
};
