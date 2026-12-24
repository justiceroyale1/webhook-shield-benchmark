<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('webhook_processing_attempts', function (Blueprint $table) {
            $table->id();

            // Intentionally no foreign key:
            // an attempt must be recordable even when the
            // corresponding webhook transaction rolls back.
            $table->unsignedBigInteger('webhook_event_id')->index();

            $table->string('outcome');
            $table->text('message')->nullable();

            $table->timestamp('attempted_at');

            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('webhook_processing_attempts');
    }
};
