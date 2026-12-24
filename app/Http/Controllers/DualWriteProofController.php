<?php

namespace App\Http\Controllers;

use App\Jobs\InspectDualWriteEvent;
use App\Models\WebhookEvent;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Redis;
use RuntimeException;
use Throwable;

class DualWriteProofController
{
    private const QUEUE = 'dual-write-proof';

    private function createEvent(Request $request): WebhookEvent
    {
        return WebhookEvent::create([
            'provider' => 'stripe',
            'event_id' => $request->string('event_id')->toString(),
            'payload' => $request->all(),
            'status' => 'ingested',
        ]);
    }

    /**
     * A1: Commit first, then dispatch immediately.
     * A2: Dispatch inside the transaction using afterCommit().
     *
     * Both must leave a committed DB record when Redis is down.
     */
    public function dispatchFailure(Request $request): JsonResponse
    {
        $afterCommit = $request->boolean('after_commit');

        try {
            if ($afterCommit) {
                DB::transaction(function () use ($request) {
                    $event = $this->createEvent($request);

                    InspectDualWriteEvent::dispatch(
                        $event->id,
                        'unused'
                    )->onQueue(self::QUEUE)->afterCommit();
                });
            } else {
                $event = DB::transaction(
                    fn () => $this->createEvent($request)
                );

                InspectDualWriteEvent::dispatch(
                    $event->id,
                    'unused'
                )->onQueue(self::QUEUE);
            }

            return response()->json([
                'event_id' => $request->input('event_id'),
                'database_committed' => true,
                'dispatch_succeeded' => true,
            ], 202);

        } catch (Throwable $exception) {
            // The dispatch exception can occur after the DB commit.
            return response()->json([
                'event_id' => $request->input('event_id'),
                'database_committed' => WebhookEvent::where(
                    'event_id',
                    $request->input('event_id')
                )->exists(),
                'dispatch_succeeded' => false,
                'error' => $exception->getMessage(),
            ], 500);
        }
    }

    /**
     * B1: Dispatch immediately, wait for worker, then rollback.
     * B2: Defer dispatch until commit, then rollback.
     */
    public function rollback(Request $request): JsonResponse
    {
        $afterCommit = $request->boolean('after_commit');

        $eventId = $request->string('event_id')->toString();

        $ackKey = "dual-write-proof:{$eventId}:observed";

        Redis::del($ackKey);

        try {
            DB::transaction(function () use (
                $request,
                $afterCommit,
                $ackKey
            ) {
                $event = $this->createEvent($request);

                $dispatch = InspectDualWriteEvent::dispatch(
                    $event->id,
                    $ackKey
                )->onQueue(self::QUEUE);

                if ($afterCommit) {
                    $dispatch->afterCommit();
                } else {
                    // The job is pushed when PendingDispatch is destroyed,
                    // so release it before waiting for the worker.
                    unset($dispatch);
                    // Wait for actual worker execution while the
                    // database transaction remains uncommitted.
                    $deadline = microtime(true) + 20;

                    do {
                        $observation = Redis::get($ackKey);

                        if ($observation !== null) {
                            break;
                        }

                        usleep(100_000);
                    } while (microtime(true) < $deadline);

                    if ($observation === null) {
                        throw new RuntimeException(
                            'Worker acknowledgement timed out.'
                        );
                    }

                    if ($observation !== 'missing') {
                        throw new RuntimeException(
                            'Worker unexpectedly found an uncommitted record.'
                        );
                    }
                }

                throw new RuntimeException(
                    'DUAL_WRITE_INTENTIONAL_ROLLBACK'
                );
            });
        } catch (RuntimeException $exception) {
            if (
                $exception->getMessage() !==
                'DUAL_WRITE_INTENTIONAL_ROLLBACK'
            ) {
                return response()->json([
                    'event_id' => $eventId,
                    'error' => $exception->getMessage(),
                ], 500);
            }
        }

        return response()->json([
            'event_id' => $eventId,
            'transaction_rolled_back' => true,
            'after_commit' => $afterCommit,
            'worker_observation' => Redis::get($ackKey),
        ]);
    }
}
