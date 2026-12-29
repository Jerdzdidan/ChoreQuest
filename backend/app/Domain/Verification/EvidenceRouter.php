<?php

namespace App\Domain\Verification;

/**
 * Where a finished quest session goes: approved at once, or to a grown-up
 * (QA 6 December, slice C).
 *
 * Approved at once only when every one of these holds:
 *
 * - the movement model checks this chore and watched the session (mode
 *   lstm, the model never sat out);
 * - the chore's auto_approve switch in the model config is on. It is off
 *   until the chore has passed its check on a real phone;
 * - the phone watched for this chore: the evidence names the same key;
 * - a real model watched: the evidence names its version, and it is not a
 *   debug build's fake detector (PretendModel);
 * - the evidence is strong: class probability, seconds of matching
 *   movement and scene change are each measured and at or over their
 *   bands, the same bands under which a parent sees "Check carefully";
 * - nothing else is in doubt: no doubt flag below, what the phone counted
 *   did not look more like another chore, the room fitted where the phone
 *   could tell, and no more matching seconds than the session lasted.
 *
 * Anything else waits for a parent, as every session did before. It never
 * sends a session back by itself: weak evidence is a reason for a person
 * to look, not a verdict. An automatic approval is still the parent's to
 * undo (ReviewController::decide).
 *
 * Pure: no clock, no database, no config read. The switch and the bands
 * arrive as arguments, so the same evidence always routes the same way.
 */
final class EvidenceRouter
{
    /** Evidence flags any one of which sends the session to a grown-up. */
    private const DOUBTS = [
        'model_unavailable',
        'no_strap',
        'no_back_camera',
        'chore_not_in_model',
        'camera_flipped',
        'camera_fallback',
    ];

    /**
     * @param  bool  $motion  whether the server counts the model's figures:
     *                        a movement-checked chore the model watched
     * @param  bool  $autoApprove  the chore's switch in the model config
     * @param  string|null  $choreKey  the chore's catalogue key
     * @param  array<string, mixed>  $evidence  as Evidence::clean leaves it
     * @param  array{probability: float, active_seconds: int, scene_change: float}  $bands
     */
    public function route(bool $motion, bool $autoApprove, ?string $choreKey, array $evidence, array $bands): string
    {
        if (! $motion || ! $autoApprove || $choreKey === null) {
            return Routing::PENDING_REVIEW;
        }

        if (($evidence['chore_key'] ?? null) !== $choreKey) {
            return Routing::PENDING_REVIEW;
        }

        // A tester chose what the fake detector reported: never approved by
        // the machine.
        $version = $evidence['model_version'] ?? null;
        if (! is_string($version) || PretendModel::is($version)) {
            return Routing::PENDING_REVIEW;
        }

        foreach (self::DOUBTS as $flag) {
            if (($evidence[$flag] ?? false) === true) {
                return Routing::PENDING_REVIEW;
            }
        }

        if (isset($evidence['looked_more_like']) || ($evidence['scene_fits'] ?? null) === false) {
            return Routing::PENDING_REVIEW;
        }

        $probability = $evidence['mean_probability'] ?? null;
        $active = $evidence['active_seconds'] ?? null;
        $scene = $evidence['scene_change'] ?? null;
        $session = $evidence['session_seconds'] ?? null;

        // Strong means measured: a figure the phone could not take is not
        // held against the child, but it cannot approve anything either.
        if ($probability === null || $active === null || $scene === null || $session === null) {
            return Routing::PENDING_REVIEW;
        }

        if ($active > $session) {
            return Routing::PENDING_REVIEW;
        }

        return self::weak($probability, $active, $scene, $bands)
            ? Routing::PENDING_REVIEW
            : Routing::AUTO_APPROVED;
    }

    /**
     * Whether a motion-checked session's evidence is weak: any figure under
     * its band. A scene change the phone could not measure is not held
     * against it here; route() asks for it separately.
     *
     * @param  array{probability: float, active_seconds: int, scene_change: float}  $bands
     */
    public static function weak(?float $probability, ?int $activeSeconds, ?float $sceneChange, array $bands): bool
    {
        return ($probability ?? 0.0) < $bands['probability']
            || ($activeSeconds ?? 0) < $bands['active_seconds']
            || ($sceneChange !== null && $sceneChange < $bands['scene_change']);
    }
}
