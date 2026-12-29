<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    /**
     * The same columns as webhook_events, plus a rule that stops the database
     * from storing the same event twice.
     */
    public function up(): void
    {
        Schema::create('unique_webhook_events', function (Blueprint $table) {
            $table->id();
            $table->string('provider');
            $table->string('event_id');
            $table->longText('payload');
            $table->string('status');
            $table->timestamps();

            $table->unique(['provider', 'event_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('unique_webhook_events');
    }
};
