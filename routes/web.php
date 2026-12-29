<?php

use App\Http\Controllers\AsyncProcessingProofController;
use App\Http\Controllers\BaselineWebhookController;
use App\Http\Controllers\ConcurrentDuplicatesProofController;
use App\Http\Controllers\DualWriteProofController;
use App\Http\Controllers\ProviderRetryProofController;
use Illuminate\Foundation\Http\Middleware\PreventRequestForgery;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Route;
use Illuminate\Support\Facades\Storage;

Route::prefix('experiments/dual-write')
    ->withoutMiddleware([PreventRequestForgery::class])
    ->group(function () {
        Route::post('/dispatch-failure', [
            DualWriteProofController::class,
            'dispatchFailure',
        ]);

        Route::post('/rollback', [
            DualWriteProofController::class,
            'rollback',
        ]);
    });

Route::prefix('experiments')
    ->withoutMiddleware([PreventRequestForgery::class])
    ->group(function () {
        Route::post('/async-processing/inline', [
            AsyncProcessingProofController::class,
            'inline',
        ]);

        Route::post('/provider-retry', ProviderRetryProofController::class);

        Route::post('/concurrent-duplicates/check-then-save', [
            ConcurrentDuplicatesProofController::class,
            'checkThenSave',
        ]);

        Route::post('/concurrent-duplicates/unique-index', [
            ConcurrentDuplicatesProofController::class,
            'uniqueIndex',
        ]);
    });

// Baseline Test
Route::post('/webhooks/baseline/{source}', BaselineWebhookController::class)
    ->withoutMiddleware([PreventRequestForgery::class]);

Route::inertia('/', 'Welcome')->name('home');

Route::middleware(['auth', 'verified'])->group(function () {
    Route::inertia('dashboard', 'Dashboard')->name('dashboard');
});

// phpinfo() prints every environment variable, including APP_KEY and DB_PASSWORD
if (app()->isLocal()) {
    Route::get('/info', function () {
        Log::info('Phpinfo page visited');

        return response()->stream(fn () => phpinfo());
    });
}

Route::get('/health', function () {
    $status = [];

    // Check Database Connection
    try {
        DB::connection()->getPdo();
        // Optionally, run a simple query
        DB::select('SELECT 1');
        $status['database'] = 'OK';
    } catch (Exception $e) {
        $status['database'] = 'Error';
    }

    // Check Redis Connection
    try {
        Cache::store('redis')->put('health_check', 'OK', 10);
        $value = Cache::store('redis')->get('health_check');
        if ($value === 'OK') {
            $status['redis'] = 'OK';
        } else {
            $status['redis'] = 'Error';
        }
    } catch (Exception $e) {
        $status['redis'] = 'Error';
    }

    // Check Storage Access
    try {
        $testFile = 'health_check.txt';
        Storage::put($testFile, 'OK');
        $content = Storage::get($testFile);
        Storage::delete($testFile);

        if ($content === 'OK') {
            $status['storage'] = 'OK';
        } else {
            $status['storage'] = 'Error';
        }
    } catch (Exception $e) {
        $status['storage'] = 'Error';
    }

    // Determine overall health status
    $isHealthy = collect($status)->every(function ($value) {
        return $value === 'OK';
    });

    $httpStatus = $isHealthy ? 200 : 503;

    return response()->json($status, $httpStatus);
});

require __DIR__.'/settings.php';
