<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/**
 * A quest put off, or taken up again. See the migration for the four kinds.
 */
class QuestDelay extends Model
{
    public const SNOOZED = 'snoozed';

    public const STOPPED = 'stopped';

    public const LEFT = 'left';

    public const STARTED = 'started';

    /** The kinds that start the clock on putting a quest off. */
    public const PUTTING_OFF = [self::SNOOZED, self::STOPPED, self::LEFT];

    public const KINDS = [self::SNOOZED, self::STOPPED, self::LEFT, self::STARTED];

    protected $fillable = ['child_id', 'assignment_id', 'kind'];

    public function child(): BelongsTo
    {
        return $this->belongsTo(Child::class);
    }

    public function assignment(): BelongsTo
    {
        return $this->belongsTo(Assignment::class);
    }
}
