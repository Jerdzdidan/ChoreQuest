<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * A child's offline reserve on one phone: a few earned minutes the server
 * spent ahead of time, so a locked app can still open there while the phone
 * cannot reach the server (rule 9, as amended).
 *
 * Setting a reserve aside writes one -minutes 'offline_reserve' row
 * (set_aside_entry_id). The phone counts those minutes down and never more.
 * When it is back online it reports how many it used; the reserve is then
 * settled: a +minutes 'reserve_return' row gives the whole reserve back
 * (return_entry_id), a 'consumed' row spends what was used, and each app it
 * opened is recorded in app_unlocks. minutes_used and unlocks_count keep
 * what that report said, so a report sent again after a lost answer is not
 * counted twice.
 *
 * At most one reserve per child and phone is open (settled_at null). The
 * ledger rows are never changed; only this row is, once, when it settles.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('offline_reserves', function (Blueprint $table) {
            $table->id();
            $table->foreignId('child_id')->constrained()->cascadeOnDelete();
            $table->string('device_key', 64);
            $table->unsignedSmallInteger('minutes');
            $table->foreignId('set_aside_entry_id')->constrained('ledger_entries')->cascadeOnDelete();
            $table->unsignedSmallInteger('minutes_used')->nullable();
            $table->unsignedSmallInteger('unlocks_count')->nullable();
            $table->foreignId('return_entry_id')->nullable()->constrained('ledger_entries')->cascadeOnDelete();
            $table->timestamp('settled_at')->nullable();
            $table->timestamps();

            $table->index(['child_id', 'device_key', 'settled_at']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('offline_reserves');
    }
};
