/// How a ringing sound gets louder: from [startVolume] up to full over
/// [rampUp], rather than starting at full. The users are four to ten.
///
/// The sounds themselves are the phone's own alarm sounds and music added
/// on it (AlarmSounds).
const rampUp = Duration(seconds: 10);
const startVolume = 0.15;

/// The volume [elapsed] into a ramp: [startVolume] at the start, rising in a
/// straight line to 1 at [rampUp], and 1 from then on.
double rampedVolume(Duration elapsed, {Duration over = rampUp}) {
  if (elapsed <= Duration.zero) return startVolume;
  if (elapsed >= over) return 1;
  return startVolume + (1 - startVolume) * elapsed.inMilliseconds / over.inMilliseconds;
}
