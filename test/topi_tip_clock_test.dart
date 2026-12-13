import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';

void main() {
  test('tip time: v1 sends ts in seconds, v2 sends t as a clock', () {
    expect(TopiTip.fromJson({'text': 'a', 'ts': 184})!.ts, 184);
    expect(TopiTip.fromJson({'text': 'a', 't': '0:03:04'})!.ts, 184);
    expect(TopiTip.fromJson({'text': 'a', 't': '1:12:20'})!.ts, 4340);
    expect(TopiTip.fromJson({'text': 'a', 't': 'x'})!.ts, isNull);
    expect(TopiTip.fromJson({'text': 'a'})!.ts, isNull);
  });
}
