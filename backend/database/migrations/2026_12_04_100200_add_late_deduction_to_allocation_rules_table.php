<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * The late-point rule, per child and off unless the parent turns it on:
 * every `late_deduction_every_hours` hours a quest was put off (Snooze or
 * Stop for now on the ring screen, quest_delays) takes
 * `late_deduction_points` points off it when it is approved, never below
 * nothing. The phone's sliders keep them to 1-12 hours and 1-10 points.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('allocation_rules', function (Blueprint $table) {
            $table->boolean('late_deduction_enabled')->default(false);
            $table->unsignedTinyInteger('late_deduction_every_hours')->default(1);
            $table->unsignedTinyInteger('late_deduction_points')->default(1);
        });
    }

    public function down(): void
    {
        Schema::table('allocation_rules', function (Blueprint $table) {
            $table->dropColumn(['late_deduction_enabled', 'late_deduction_every_hours', 'late_deduction_points']);
        });
    }
};
