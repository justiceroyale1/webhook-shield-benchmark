<?php

namespace App\Services;

use Illuminate\Support\Facades\DB;

class ExperimentWorkService
{
    /**
     * Does the work for one webhook, then records that it finished.
     */
    public static function process(string $source, string $eventId, int $seconds = 0): void
    {
        sleep($seconds);

        DB::table('webhook_benchmark_logs')->insert([
            'mode' => 'experiment',
            'source' => $source,
            'event_id' => $eventId,
            'processed_at' => now(),
        ]);
    }
}
