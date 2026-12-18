<?php

use App\Http\Controllers\Api\AccountController;
use App\Http\Controllers\Api\AlarmController;
use App\Http\Controllers\Api\AlarmTicketController;
use App\Http\Controllers\Api\AllocationRuleController;
use App\Http\Controllers\Api\AppLockPhoneController;
use App\Http\Controllers\Api\AppRuleController;
use App\Http\Controllers\Api\AppUnlockController;
use App\Http\Controllers\Api\AssignmentController;
use App\Http\Controllers\Api\AuthController;
use App\Http\Controllers\Api\ChildAuthController;
use App\Http\Controllers\Api\ChildChoresController;
use App\Http\Controllers\Api\ChildController;
use App\Http\Controllers\Api\ChoreTemplateController;
use App\Http\Controllers\Api\DeviceStatusController;
use App\Http\Controllers\Api\FamilyQuestController;
use App\Http\Controllers\Api\LedgerController;
use App\Http\Controllers\Api\ModelConfigController;
use App\Http\Controllers\Api\MyScheduleController;
use App\Http\Controllers\Api\MyAvatarController;
use App\Http\Controllers\Api\MyCosmeticsController;
use App\Http\Controllers\Api\NotificationController;
use App\Http\Controllers\Api\OfflineReserveController;
use App\Http\Controllers\Api\PasswordResetController;
use App\Http\Controllers\Api\ProgressController;
use App\Http\Controllers\Api\QuestDelayController;
use App\Http\Controllers\Api\ReviewController;
use App\Http\Controllers\Api\ScreenTimeController;
use App\Http\Controllers\Api\SessionController;
use App\Http\Controllers\Api\SubmissionController;
use App\Http\Controllers\Api\TimezoneController;
use Illuminate\Support\Facades\Route;

Route::get('/health', fn () => response()->json([
    'service' => 'ChoreQuest API',
    'status' => 'ok',
    'time' => now()->toIso8601String(),
]));

/*
|--------------------------------------------------------------------------
| Public
|--------------------------------------------------------------------------
*/

Route::post('/register', [AuthController::class, 'register'])->middleware('throttle:6,1');
Route::post('/login', [AuthController::class, 'login'])->middleware('throttle:6,1');
// A parent's PIN, on a phone where they signed in with their password (PA-2).
Route::post('/parent/pin-login', [AuthController::class, 'pinLogin'])->middleware('throttle:6,1');
// A forgotten password, reset with a 6-digit code sent by email (PA-3).
Route::post('/password/forgot', [PasswordResetController::class, 'forgot'])->middleware('throttle:6,1');
Route::post('/password/verify-code', [PasswordResetController::class, 'verifyCode'])->middleware('throttle:6,1');
Route::post('/password/reset', [PasswordResetController::class, 'reset'])->middleware('throttle:6,1');

Route::get('/households/{householdCode}/children', [ChildAuthController::class, 'roster'])
    ->middleware('throttle:20,1');
Route::post('/child/login', [ChildAuthController::class, 'login'])
    ->middleware('throttle:10,1');

// App Lock's watcher on a phone, with no one signed in: what it found
// (AL-4). It proves which phone it is with the ticket it was given when
// App Lock was turned on there.
Route::post('/app-lock/status', [AppLockPhoneController::class, 'status'])
    ->middleware('throttle:app-lock-status');

/*
|--------------------------------------------------------------------------
| Either identity
|--------------------------------------------------------------------------
*/

// A parent or a child, never a phone's alarm ticket (below).
Route::middleware(['auth:sanctum', 'ability:parent,child'])->group(function () {
    Route::get('/me', [AuthController::class, 'me']);
    Route::post('/logout', [AuthController::class, 'logout']);
    // The phone's timezone, sent at sign-in; days are counted in it.
    Route::patch('/me/timezone', [TimezoneController::class, 'update']);

    // The movement model's thresholds, tunable without a rebuild (BE-6).
    Route::get('/model-config', [ModelConfigController::class, 'show']);

    // This phone's App Lock rules (AL-2), read by the phone whoever is
    // signed in on it.
    Route::get('/app-rules', [AppRuleController::class, 'index']);
});

/*
|--------------------------------------------------------------------------
| Parent only
|--------------------------------------------------------------------------
|
| `abilities:parent` is what stops a child-user from reaching the settings
| that govern their own rewards. A child token is rejected here with 403
| before any controller runs.
|
*/

Route::middleware(['auth:sanctum', 'abilities:parent'])->group(function () {
    // The parent's own account: name, email, picture, password.
    Route::patch('/me', [AccountController::class, 'update']);
    // The sign-in PIN (PA-2). Setting one asks for the password.
    Route::put('/me/pin', [AccountController::class, 'setPin'])->middleware('throttle:pin-change');
    Route::delete('/me/pin', [AccountController::class, 'removePin']);

    Route::apiResource('children', ChildController::class);

    // This phone's alarm tickets for every child of the household, so it
    // rings their quests with no one signed in (AlarmTickets).
    Route::post('/alarm-tickets', [AlarmTicketController::class, 'store'])->middleware('throttle:20,1');

    // The age-graded catalogue. ?child_id= filters it to that child's band.
    Route::get('/chores', [ChoreTemplateController::class, 'index']);
    // A chore the parent makes up (PS-2): seen only by them, checked only
    // by them.
    Route::post('/chores/custom', [ChoreTemplateController::class, 'storeCustom']);

    // Assignments: which chores this child has, for how many points, when.
    Route::get('/assignments', [AssignmentController::class, 'index']);
    Route::post('/assignments', [AssignmentController::class, 'store']);
    Route::patch('/assignments/{assignment}', [AssignmentController::class, 'update']);
    Route::delete('/assignments/{assignment}', [AssignmentController::class, 'destroy']);

    // Exchange rate, both caps, and both confidence thresholds.
    Route::get('/children/{child}/rule', [AllocationRuleController::class, 'show']);
    Route::patch('/children/{child}/rule', [AllocationRuleController::class, 'update']);

    // Review queue. ?scope=all includes submissions the model decided on its
    // own, so a parent can audit and overturn those too.
    Route::get('/reviews', [ReviewController::class, 'index']);
    Route::post('/submissions/{submission}/decide', [ReviewController::class, 'decide']);
    Route::get('/submissions/{submission}/photo', [ReviewController::class, 'photo']);

    // Screen-time report and running ledger for one child.
    Route::get('/children/{child}/report', [LedgerController::class, 'report']);

    // One child's figures for the Activity tab: completion, streak, XP, week.
    Route::get('/children/{child}/activity', [ProgressController::class, 'activity']);

    // One child's chores for the Chores tab: finished this week, missed
    // today, and the daily and one-time ones still given.
    Route::get('/children/{child}/chores', [ChildChoresController::class, 'show']);

    // Quests the whole household works on together (F1, F2).
    Route::get('/family-quests', [FamilyQuestController::class, 'index']);
    Route::post('/family-quests', [FamilyQuestController::class, 'store']);
    Route::delete('/family-quests/{familyQuest}', [FamilyQuestController::class, 'destroy']);

    // One notification per photo sent, from the submissions themselves.
    Route::get('/notifications', [NotificationController::class, 'index']);
    Route::post('/notifications/seen', [NotificationController::class, 'seen']);

    // App Lock (AL-2): set this phone's apps to Open, Earned time or
    // Grown-ups only, and the record of locked apps opened. A grown-up
    // opening one is recorded here, with the token their PIN just earned,
    // before the phone opens it (rule 10).
    Route::patch('/app-rules', [AppRuleController::class, 'update']);
    Route::get('/app-unlocks', [AppUnlockController::class, 'index']);
    Route::post('/app-unlocks', [AppUnlockController::class, 'store']);
    // The phones App Lock is on for, and turning it on or off on this one
    // (AL-4).
    Route::get('/app-lock/phones', [AppLockPhoneController::class, 'index']);
    Route::put('/app-lock/phones', [AppLockPhoneController::class, 'update']);
    Route::delete('/app-lock/phones', [AppLockPhoneController::class, 'destroy']);
});

/*
|--------------------------------------------------------------------------
| Child only
|--------------------------------------------------------------------------
*/

Route::middleware(['auth:sanctum', 'abilities:child'])->group(function () {
    // Today's chores for the signed-in child.
    Route::get('/my/chores', [AssignmentController::class, 'today']);

    Route::post('/submissions', [SubmissionController::class, 'store']);
    Route::get('/my/submissions', [SubmissionController::class, 'mine']);
    Route::get('/my/balance', [LedgerController::class, 'balance']);
    Route::post('/my/consume', [LedgerController::class, 'consume']);

    // XP and the rest of the game layer, derived from approvals.
    Route::get('/my/progress', [ProgressController::class, 'mine']);

    // The household's shared quests, as a child sees them (F3).
    Route::get('/my/family-quests', [FamilyQuestController::class, 'mine']);

    // A child choosing their own animal from those their level unlocks.
    Route::patch('/my/avatar', [MyAvatarController::class, 'update']);

    // Cosmetics: what a child has unlocked. The app reports what its level
    // unlocks; the server records each item once.
    Route::get('/my/cosmetics', [MyCosmeticsController::class, 'index']);
    Route::post('/my/cosmetics', [MyCosmeticsController::class, 'store']);
    // Put on one item the child owns: one per category at a time.
    Route::patch('/my/cosmetics', [MyCosmeticsController::class, 'update']);

    // Whether this phone is ready to ring (BE-9).
    Route::post('/my/device-status', [DeviceStatusController::class, 'store']);

    // The grown-up stop: the parent's password on the child's phone (BE-10).
    // Rate-limited, as a password check must be.
    Route::post('/alarm/override', [AlarmController::class, 'override'])->middleware('throttle:alarm-override');

    // One minute of an Earned time app, spent by the server (AL-2, rule 9).
    Route::post('/screen-time/minutes', [ScreenTimeController::class, 'store'])->middleware('throttle:screen-time');
    // The minutes kept on this phone for offline use: what it used of the
    // last ones, and the next ones set aside (rule 9).
    Route::post('/screen-time/reserve', [OfflineReserveController::class, 'store'])->middleware('throttle:30,1');
});

/*
|--------------------------------------------------------------------------
| A child, or the phone's alarm ticket for that child
|--------------------------------------------------------------------------
|
| A phone keeps ringing the quests of every child who signed in on it after
| they are signed out, so it holds a ticket per child with the `schedule`
| ability (issued at child sign-in). These routes are all it opens:
| reading that child's schedule, the ring screen's Snooze and Stop, the
| report of an alarm that rang its longest, and the quest session a child
| starts from the ring screen, which asks for no PIN.
| Every other child route still demands `child`, and every parent route
| `parent`.
|
*/

Route::middleware(['auth:sanctum', 'ability:child,schedule'])->group(function () {
    // Everything the phone needs to arm its alarms offline (BE-7).
    Route::get('/my/schedule', [MyScheduleController::class, 'show']);

    // A quest put off or taken up again, for the late-point rule.
    Route::post('/my/quest-delays', [QuestDelayController::class, 'store'])->middleware('throttle:60,1');

    // An alarm that timed out, or a camera that was missing (DV-7, DV-12).
    // The ring screen reports a timeout with no one signed in.
    Route::post('/my/alarm-events', [AlarmController::class, 'report']);

    // A finished live quest session: Before, After and the evidence (BE-2).
    // Credited here only when the server approves it on strong evidence
    // (EvidenceRouter); otherwise only a parent's approval credits it.
    // The ticket sends one for a quest started from its ringing alarm with
    // no PIN (QA, 16 December 2026), and that one always waits for a parent.
    Route::post('/quest-sessions', [SessionController::class, 'store']);
});
