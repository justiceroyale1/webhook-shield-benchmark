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
        $outboxTable = (string) config('webhook-shield.table_names.outbox', 'webhook_shield_outbox');

        Schema::create($outboxTable, function (Blueprint $table) use ($eventsTable): void {
            $table->uuid('id')->primary();
            $table->uuid('webhook_event_id')->unique();
            $table->string('status')->default('pending');
            $table->timestamp('available_at');
            $table->timestamp('dispatched_at')->nullable();
            $table->timestamps();

            $table->foreign('webhook_event_id')
                ->references('id')
                ->on($eventsTable)
                ->cascadeOnDelete();
            $table->index(['status', 'available_at'], 'webhook_shield_outbox_status_available_index');
        });
    }

    public function down(): void
    {
        Schema::dropIfExists((string) config('webhook-shield.table_names.outbox', 'webhook_shield_outbox'));
    }
};
