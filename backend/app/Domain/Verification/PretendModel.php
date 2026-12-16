<?php

namespace App\Domain\Verification;

/**
 * The stand-ins that debug builds of the app use instead of a real model:
 * the fake movement detector (LS-4, version "fake-1") and the stub photo
 * checker ("stub-1"). A tester picks what they report, so whatever they
 * say, a person decides (QA, 16 December 2026). So does a result that
 * names no model at all.
 *
 * Pure: the same version string always gives the same answer.
 */
final class PretendModel
{
    /** How the stand-ins' version strings begin. */
    private const PREFIXES = ['fake', 'stub'];

    public static function is(?string $modelVersion): bool
    {
        $version = strtolower(trim($modelVersion ?? ''));

        if ($version === '') {
            return true;
        }

        foreach (self::PREFIXES as $prefix) {
            if (str_starts_with($version, $prefix)) {
                return true;
            }
        }

        return false;
    }
}
