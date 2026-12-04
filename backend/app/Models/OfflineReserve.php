<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Support\Carbon;

/**
 * Minutes the server spent ahead of time for one child on one phone, for
 * use while that phone is offline. See the migration and
 * App\Domain\AppLock\OfflineReserves.
 *
 * @property int $child_id
 * @property string $device_key
 * @property int $minutes
 * @property int $set_aside_entry_id
 * @property int|null $minutes_used
 * @property int|null $unlocks_count
 * @property int|null $return_entry_id
 * @property Carbon|null $settled_at
 * @property Carbon $created_at
 */
class OfflineReserve extends Model
{
    protected $fillable = ['child_id', 'device_key', 'minutes', 'set_aside_entry_id'];

    protected function casts(): array
    {
        return [
            'minutes' => 'integer',
            'minutes_used' => 'integer',
            'unlocks_count' => 'integer',
            'settled_at' => 'datetime',
        ];
    }

    public function child(): BelongsTo
    {
        return $this->belongsTo(Child::class);
    }
}
