import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app/full_app.dart';
import 'core/api_client.dart';

void main() {
  const configuredUrl = String.fromEnvironment('PHERK_API_BASE_URL');
  final localHost = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? '10.0.2.2'
      : '127.0.0.1';
  final baseUrl = configuredUrl.isEmpty
      ? 'http://$localHost:8080'
      : configuredUrl;
  runApp(PherkCoffeeApplication(api: ApiClient(Uri.parse(baseUrl))));
}
