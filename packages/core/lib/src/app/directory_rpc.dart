import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'school_directory.dart';

/// ينادي دالة الدليل [function] بالمفتاح العام ويعيد الردّ كما هو. انقطاع الشبكة أو المهلة يرمي
/// [DirectoryException] بـ`offline`؛ وتفسير الحالة (404، 429…) على المنادي.
Future<http.Response> directoryRpc(
  http.Client client,
  DirectoryConfig config,
  String function,
  Map<String, Object?> body, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  try {
    return await client
        .post(
          Uri.parse(
            '${config.url.replaceAll(RegExp(r'/+$'), '')}/rest/v1/rpc/$function',
          ),
          headers: {
            'apikey': config.key,
            if (config.key.startsWith('eyJ'))
              'Authorization': 'Bearer ${config.key}',
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(timeout);
  } on TimeoutException {
    throw const DirectoryException(DirectoryFailure.offline);
  } on SocketException {
    throw const DirectoryException(DirectoryFailure.offline);
  } on http.ClientException {
    throw const DirectoryException(DirectoryFailure.offline);
  }
}

/// هل رفض الدليل لكثرة الطلبات؟
bool directoryRateLimited(http.Response response) =>
    response.statusCode == 429 || response.body.contains('rate_limited');

/// جسم الردّ JSON، أو يرمي [DirectoryException] بـ`unavailable` إن كان تالفاً.
Object? directoryJson(http.Response response) {
  try {
    return jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw const DirectoryException(DirectoryFailure.unavailable);
  }
}
