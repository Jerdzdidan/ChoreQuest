<?php

namespace App\Domain\Verification;

use GdImage;

/**
 * A chore photo saved upright, with nothing kept but its pixels.
 *
 * A phone saves a JPEG the way its sensor lies, 640 x 480 landscape, and
 * writes the turn that shows it upright in an EXIF flag. Some screens honour
 * the flag and some do not, so a Before or After photo could show sideways
 * (QA, 6 December 2026). Here the turn is baked into the pixels and the
 * photo is saved again with no metadata at all, which also drops the
 * phone's make, model, times and any location from a picture of a child
 * inside their home (CLAUDE.md rule 7).
 *
 * Works on the stored file in place, with PHP's gd and exif extensions.
 * Only JPEG, which is what the phone's camera saves, is rewritten. A JPEG
 * that already has no metadata is left alone, so running this twice does
 * not lose quality twice, and a file gd cannot read stays as it was.
 */
final class UprightPhoto
{
    /** The re-saved photo's JPEG quality. */
    private const QUALITY = 90;

    /**
     * Rewrites the JPEG at $path upright and without metadata. True when it
     * did; false when there was nothing to do or it could not.
     */
    public static function fix(string $path): bool
    {
        if (! self::hasMetadata($path)) {
            return false;
        }

        $image = @imagecreatefromjpeg($path);
        if (! $image instanceof GdImage) {
            return false;
        }

        // A turn gd could not make leaves the photo and its flag as they
        // were, rather than saving it sideways with the flag gone.
        $upright = self::turn($image, self::orientation($path));
        if ($upright === null) {
            return false;
        }

        // Written beside the original and moved over it, so a failure half
        // way leaves the photo the parent will see intact.
        $temp = $path.'.upright';
        if (! imagejpeg($upright, $temp, self::QUALITY)) {
            @unlink($temp);

            return false;
        }

        if (! rename($temp, $path)) {
            @unlink($temp);

            return false;
        }

        return true;
    }

    /**
     * Whether $path is a JPEG carrying metadata: any APP1 to APP15 segment
     * (EXIF, XMP, IPTC and the like) before its pixels. A file that is not
     * a JPEG answers false.
     */
    private static function hasMetadata(string $path): bool
    {
        $file = @fopen($path, 'rb');
        if ($file === false) {
            return false;
        }

        try {
            if (fread($file, 2) !== "\xFF\xD8") {
                return false;
            }

            while (true) {
                // A marker is 0xFF and a code; extra 0xFF bytes may pad it.
                if (fread($file, 1) !== "\xFF") {
                    return false;
                }
                do {
                    $byte = fread($file, 1);
                } while ($byte === "\xFF");
                if ($byte === false || $byte === '') {
                    return false;
                }

                $code = ord($byte);
                if ($code === 0xDA || $code === 0xD9) {
                    // The pixels (or the end) start here: no metadata found.
                    return false;
                }
                if ($code >= 0xE1 && $code <= 0xEF) {
                    return true;
                }

                $length = fread($file, 2);
                if ($length === false || strlen($length) < 2) {
                    return false;
                }
                fseek($file, unpack('n', $length)[1] - 2, SEEK_CUR);
            }
        } finally {
            fclose($file);
        }
    }

    /** The EXIF orientation flag, 1 (already upright) when there is none. */
    private static function orientation(string $path): int
    {
        $exif = @exif_read_data($path);
        $flag = is_array($exif) ? (int) ($exif['Orientation'] ?? 1) : 1;

        return $flag >= 1 && $flag <= 8 ? $flag : 1;
    }

    /**
     * The image as the flag says to show it, or null when gd cannot turn
     * it. imagerotate turns anticlockwise, so -90 is a quarter turn
     * clockwise.
     */
    private static function turn(GdImage $image, int $orientation): ?GdImage
    {
        $rotation = match ($orientation) {
            3 => 180,
            5, 6 => -90,
            7, 8 => 90,
            default => 0,
        };
        if ($rotation !== 0) {
            $image = imagerotate($image, $rotation, 0);
            if (! $image instanceof GdImage) {
                return null;
            }
        }

        $flip = match ($orientation) {
            2, 5, 7 => IMG_FLIP_HORIZONTAL,
            4 => IMG_FLIP_VERTICAL,
            default => null,
        };
        if ($flip !== null && ! imageflip($image, $flip)) {
            return null;
        }

        return $image;
    }
}
