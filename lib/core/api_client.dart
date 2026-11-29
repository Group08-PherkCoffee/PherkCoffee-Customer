import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiError implements Exception {
  const ApiError(
    this.message, {
    this.code,
    this.status = 0,
    this.fields = const {},
  });
  final String message;
  final String? code;
  final int status;
  final Map<String, String> fields;
  @override
  String toString() => message;
}

class ApiClient {
  ApiClient(this.baseUri, {this.token, http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  final Uri baseUri;
  String? token;
  void Function()? onSessionExpired;
  final http.Client _http;
  static const _timeout = Duration(seconds: 12);

  Uri _uri(String path, [Map<String, String>? query]) => baseUri.replace(
    path: [
      ...baseUri.pathSegments.where((part) => part.isNotEmpty),
      ...path.split('/').where((part) => part.isNotEmpty),
    ].join('/'),
    queryParameters: query,
  );

  Map<String, String> get _headers => {
    'content-type': 'application/json',
    if (token != null && token!.isNotEmpty) 'authorization': 'Bearer $token',
  };

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) =>
      _send(() => _http.get(_uri(path, query), headers: _headers));

  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, Object?> body = const {},
  ]) => _send(
    () => _http.post(_uri(path), headers: _headers, body: jsonEncode(body)),
  );

  Future<Map<String, dynamic>> patch(String path, Map<String, Object?> body) =>
      _send(
        () =>
            _http.patch(_uri(path), headers: _headers, body: jsonEncode(body)),
      );

  Future<void> delete(String path) async {
    await _send(() => _http.delete(_uri(path), headers: _headers));
  }

  Future<Map<String, dynamic>> _send(
    Future<http.Response> Function() request,
  ) async {
    final session = token;
    try {
      return _decode(await request().timeout(_timeout));
    } on ApiError catch (error) {
      if (error.status == 401 &&
          error.code == 'UNAUTHENTICATED' &&
          session != null &&
          token == session) {
        token = null;
        onSessionExpired?.call();
      }
      rethrow;
    } on TimeoutException {
      throw const ApiError(
        'The PherkCoffee API took too long to respond. Try again.',
        code: 'API_TIMEOUT',
      );
    } on http.ClientException {
      throw const ApiError(
        'Could not reach the PherkCoffee API. Check that the API server is running and reachable.',
        code: 'API_UNREACHABLE',
      );
    }
  }

  Map<String, dynamic> _decode(http.Response response) {
    Map<String, dynamic> data = const {};
    if (response.body.isNotEmpty) {
      try {
        data = jsonDecode(response.body) as Map<String, dynamic>;
      } catch (_) {
        throw ApiError(
          'The server returned an unreadable response.',
          status: response.statusCode,
        );
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = data['error'] as Map<String, dynamic>?;
      final rawFields = error?['fields'] as Map<String, dynamic>?;
      throw ApiError(
        error?['message'] as String? ??
            'Request failed (${response.statusCode}).',
        code: error?['code'] as String?,
        status: response.statusCode,
        fields:
            rawFields?.map((key, value) => MapEntry(key, value.toString())) ??
            const {},
      );
    }
    return data;
  }
}
