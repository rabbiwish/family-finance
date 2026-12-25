import 'web_push_support.dart';

WebPushSupport webPushSupport() => WebPushSupport.notWeb;

String webDeviceLabel() => '';

void listenToPushWorker({
  required void Function(String category) onPush,
  required void Function() onOpen,
}) {}

Future<String?> takePendingPushRoute() async => null;
