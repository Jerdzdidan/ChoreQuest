<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * The points the late-point rule took off an earning, beside the points it
 * kept (`points`). Null when nothing was taken off, and on every row from
 * before the rule. Written once with the row, like the rest of the ledger.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('ledger_entries', function (Blueprint $table) {
            $table->unsignedSmallInteger('points_deducted')->nullable()->after('points');
        });
    }

    public function down(): void
    {
        Schema::table('ledger_entries', function (Blueprint $table) {
            $table->dropColumn('points_deducted');
        });
    }
};
