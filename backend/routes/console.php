<?php

use App\Domain\Verification\UprightPhoto;
use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Storage;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

// One-off for photos stored before uploads were turned upright (QA of
// 6 December 2026): every chore photo under storage/app/private/submissions
// is saved upright with its metadata dropped. Safe to run again: a photo
// with no metadata left is skipped, so none is re-saved twice.
Artisan::command('photos:upright', function () {
    $disk = Storage::disk('local');
    $fixed = 0;
    $left = 0;
    foreach ($disk->allFiles('submissions') as $file) {
        UprightPhoto::fix($disk->path($file)) ? $fixed++ : $left++;
    }
    $this->info("{$fixed} photos saved upright without metadata; {$left} left as they were.");
})->purpose('Turn stored chore photos upright and drop their metadata');
