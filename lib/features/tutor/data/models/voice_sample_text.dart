/// Lời đồng ý gia sư đọc trước khi gửi mẫu giọng.
///
/// Đổi nội dung thì đổi [voiceConsentVersion] cùng lúc với server: server lưu
/// phiên bản gia sư đã đồng ý, và app không gửi khi hai bên khác phiên bản.
const String voiceConsentVersion = 'voice-v1';

const String voiceConsentText =
    'Tôi đồng ý cho TopTutor giữ đoạn ghi này để nhận ra giọng của tôi trong '
    'bản ghi các buổi học. Đoạn ghi không dùng vào việc khác, không chia sẻ cho '
    'ai, và tôi xoá được bất cứ lúc nào tại màn hình này.';

/// Đoạn đọc mẫu: khoảng 40 giây, giống lời dạy trong một buổi toán, có số, phân
/// số, câu hỏi và lời khen. Không có tên người.
const String voicePassage =
    'Chào em, hôm nay mình học tiếp về phân số nhé. Tuần trước em làm đúng tám '
    'trên mười câu, như vậy là tốt lắm. Bây giờ mình xem bài số ba. Một cái bánh '
    'được chia thành bốn phần bằng nhau, em ăn một phần. Vậy còn lại bao nhiêu '
    'phần của cái bánh? Em cứ nghĩ đi, không cần vội. Đúng rồi, còn ba phần tư. '
    'Giờ mình cộng ba phần tư với một phần hai. Mẫu số chưa giống nhau nên mình '
    'quy đồng trước, được năm phần tư. Em thấy bước nào khó? Giỏi lắm, em tự tìm '
    'ra chỗ sai rồi. Về nhà em làm thêm bài năm và bài sáu nhé.';
