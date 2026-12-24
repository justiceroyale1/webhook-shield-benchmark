<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class WebhookProcessingAttempt extends Model
{
    protected $fillable = [
        'webhook_event_id',
        'outcome',
        'message',
        'attempted_at',
    ];

    protected function casts(): array
    {
        return [
            'attempted_at' => 'datetime',
        ];
    }
}
