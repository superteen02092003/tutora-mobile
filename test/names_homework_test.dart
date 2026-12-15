import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_detail_screen.dart';

void main() {
  test('a "no homework" sentence is not a decision', () {
    expect(namesHomework(''), isFalse);
    expect(namesHomework('Không có'), isFalse);
    expect(namesHomework('Không có bài tập về nhà.'), isFalse);
    expect(
      namesHomework(
        'Bản ghi chưa ghi nhận bài tập về nhà; phụ huynh hỏi gia sư nếu cần.',
      ),
      isFalse,
    );
    expect(namesHomework('Làm bài 3 và 4 trang 12.'), isTrue);
  });
}
