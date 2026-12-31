import 'package:flutter_test/flutter_test.dart';

import 'package:webview_downloader/main.dart';

void main() {
  testWidgets('Renders Quick Sites home screen', (WidgetTester tester) async {
    await tester.pumpWidget(const WebViewDownloaderApp());

    expect(find.text('Quick Sites'), findsOneWidget);
    expect(find.text('Pornhub'), findsOneWidget);
    expect(find.text('xHamster'), findsOneWidget);
    expect(find.text('YouPorn'), findsOneWidget);
    expect(find.text('RedTube'), findsOneWidget);
    expect(find.text('FreePornVideos'), findsOneWidget);
  });
}
