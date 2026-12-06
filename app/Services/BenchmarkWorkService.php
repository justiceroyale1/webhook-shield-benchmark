<?php

namespace App\Services;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Redis;

class BenchmarkWorkService
{
    public static function process(string $mode, string $source, string $eventId): void
    {
        // 1. Simulate real SQL write (e.g., updating billing/order records)
        DB::table('webhook_benchmark_logs')->insert([
            'mode' => $mode,
            'source' => $source,
            'event_id' => $eventId,
            'processed_at' => now(),
        ]);

        // 2. Simulate 150ms of downstream API/business latency
        usleep(150_000);

        // 3. Increment atomic counter to prove zero dropped events
        Redis::incr("bench:processed:{$mode}");
    }
}
