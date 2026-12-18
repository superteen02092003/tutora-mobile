import 'package:flutter/widgets.dart';

/// Navigator gốc (GoRouter `observers`) báo cho một màn khi màn phía trên nó
/// đóng lại, để màn đó tự tải lại khi gia sư quay về (`RouteAware.didPopNext`).
/// Chỉ màn trang (PageRoute): hộp thoại và sheet đóng lại không tính.
final appRouteObserver = RouteObserver<PageRoute<dynamic>>();
