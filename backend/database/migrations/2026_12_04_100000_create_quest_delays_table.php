<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * When a child put a quest off, and when they took it up again. The phone
 * reports each one as it happens; the time is the server's, on arrival.
 *
 * - snoozed: Snooze on the ring screen; the alarm rings again in 10 minutes.
 * - stopped: Stop for now on the ring screen; the quest waits on the list.
 * - left: the quest's session closed unfinished, by the child or because
 *   the app left the screen and signed them out.
 * - started: the quest's session began.
 *
 * A snoozed or stopped opens a stretch of putting off, and so does a left
 * once the quest has been put off; the next started closes it. The
 * late-point rule counts those stretches (LedgerService::delayedMinutes).
 * Kept apart from alarm_events, every row of which is a notification to the
 * parent.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('quest_delays', function (Blueprint $table) {
            $table->id();
            $table->foreignId('child_id')->constrained()->cascadeOnDelete();
            $table->foreignId('assignment_id')->constrained()->cascadeOnDelete();
            $table->string('kind', 10);
            $table->timestamps();

            $table->index(['assignment_id', 'created_at']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('quest_delays');
    }
};
