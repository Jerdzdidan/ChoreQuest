<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Alarm sounds come from the phone now, not from files bundled in the app,
 * so a ringtone key carries a name:
 *
 * - default: the ringing phone's own alarm sound, and the new default.
 * - sound:<title>: one of the phone's alarm sounds, found by its title on
 *   the phone that rings, or that phone's default when it has no such sound.
 * - music:<file name>: music added from the phone's files, kept on that phone
 *   only; any other phone rings its default.
 *
 * Keys from before (classic, steel_drums, ...) stay as they are and ring the
 * phone's default.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('assignments', function (Blueprint $table) {
            $table->string('ringtone_key', 120)->default('default')->change();
        });
    }

    public function down(): void
    {
        Schema::table('assignments', function (Blueprint $table) {
            $table->string('ringtone_key', 30)->default('classic')->change();
        });
    }
};
