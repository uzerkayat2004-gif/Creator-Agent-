import 'dart:io';

import 'package:flutter/services.dart';

/// Android notifications, speech, and deep links. Windows uses local helpers.
class DeviceBridge {
  static const _notify = MethodChannel('studio.creator/notify');
  static const _speech = MethodChannel('studio.creator/speech');
  static const _links = MethodChannel('studio.creator/links');

  static Future<void> showNotification({
    required String title,
    required String body,
    required String deepLink,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _notify.invokeMethod('show', {
        'title': title,
        'body': body,
        'deepLink': deepLink,
      });
    } catch (_) {}
  }

  static Future<String?> consumeLaunchLink() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _links.invokeMethod<String>('consume');
    } catch (_) {
      return null;
    }
  }

  static Future<String?> dictateOnce() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _speech.invokeMethod<String>('listenOnce');
    } catch (_) {
      return null;
    }
  }
}
