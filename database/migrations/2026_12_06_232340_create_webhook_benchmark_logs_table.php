<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('webhook_benchmark_logs', function (Blueprint $table) {
            $table->id();
            $table->string('mode'); // 'baseline' or 'shield'
            $table->string('source');
            $table->string('event_id');
            $table->timestamp('processed_at');
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('webhook_benchmark_logs');
    }
};
