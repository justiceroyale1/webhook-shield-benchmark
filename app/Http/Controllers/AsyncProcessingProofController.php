<?php

namespace App\Http\Controllers;

use App\Services\ExperimentWorkService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class AsyncProcessingProofController
{
    /**
     * Plain Laravel: does all the work before replying.
     */
    public function inline(Request $request): JsonResponse
    {
        ExperimentWorkService::process(
            'stripe',
            $request->string('id')->toString(),
            $request->integer('data.object.work_seconds'),
        );

        return response()->json(['status' => 'processed']);
    }
}
