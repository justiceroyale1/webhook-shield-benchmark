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
        $attemptsTable = (string) config('webhook-shield.table_names.attempts', 'webhook_shield_attempts');

        Schema::create($attemptsTable, function (Blueprint $table) use ($eventsTable): void {
            $table->uuid('id')->primary();
            $table->uuid('webhook_event_id');
            $table->unsignedInteger('attempt_number');
            $table->string('status');
            $table->timestamp('started_at');
            $table->timestamp('completed_at')->nullable();
            $table->unsignedInteger('duration_ms')->nullable();
            $table->string('exception_class')->nullable();
            $table->text('error_message')->nullable();
            $table->json('response_metadata')->nullable();
            $table->timestamps();

            $table->foreign('webhook_event_id', 'webhook_shield_attempts_event_foreign')
                ->references('id')
                ->on($eventsTable)
                ->cascadeOnDelete();
            $table->index(['webhook_event_id', 'attempt_number'], 'webhook_shield_attempts_event_attempt_index');
        });
    }

    public function down(): void
    {
        Schema::dropIfExists((string) config('webhook-shield.table_names.attempts', 'webhook_shield_attempts'));
    }
};
