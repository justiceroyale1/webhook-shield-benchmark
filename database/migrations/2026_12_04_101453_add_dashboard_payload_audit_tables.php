<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        $eventTable = (string) config('webhook-shield.table_names.events', 'webhook_shield_events');
        $attemptTable = (string) config('webhook-shield.table_names.attempts', 'webhook_shield_attempts');

        Schema::table($eventTable, function (Blueprint $table): void {
            $table->longText('original_payload')->nullable()->after('payload');
        });

        Schema::create($eventTable.'_payload_edits', function (Blueprint $table) use ($eventTable, $attemptTable): void {
            $table->uuid('id')->primary();
            $table->uuid('webhook_event_id');
            $table->uuid('delivery_attempt_id')->nullable();
            $table->longText('original_payload');
            $table->longText('edited_payload');
            $table->string('edited_by')->nullable();
            $table->timestamps();

            $table->foreign('webhook_event_id')
                ->references('id')
                ->on($eventTable)
                ->cascadeOnDelete();
            $table->foreign('delivery_attempt_id')
                ->references('id')
                ->on($attemptTable)
                ->nullOnDelete();
            $table->index(
                ['webhook_event_id', 'created_at'],
                'webhook_payload_edits_event_created_index',
            );
        });
    }

    public function down(): void
    {
        $eventTable = (string) config('webhook-shield.table_names.events', 'webhook_shield_events');
        Schema::dropIfExists($eventTable.'_payload_edits');
        Schema::table($eventTable, function (Blueprint $table): void {
            $table->dropColumn('original_payload');
        });
    }
};
