import '../src/rust/api/studio.dart';

/// R30.2: says where the learner is, so that what is recorded next counts on
/// their own day. Call before anything that records what they did.
void tellUtcOffset(Studio studio) => studio.setUtcOffset(
  utcOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
);
