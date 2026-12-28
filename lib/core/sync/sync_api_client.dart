import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:firebase_auth/firebase_auth.dart';

class SyncApiClient {
  final Dio _dio;

  SyncApiClient({Dio? dio, String baseUrl = 'https://fiscora-api.duckdns.org'})
      : _dio = dio ?? Dio(
          BaseOptions(
            baseUrl: baseUrl,
            // Each entity type is a separate request: long timeouts made an
            // offline sync hang for minutes before giving up.
            connectTimeout: const Duration(seconds: 15),
            sendTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 15),
            contentType: Headers.jsonContentType,
          ),
        ) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          try {
            final token = await FirebaseAuth.instance.currentUser?.getIdToken(false);
            if (token != null) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          } catch (e) {
            // FirebaseAuth might fail or not be configured in testing
            debugPrint('SyncApiClient Interceptor error: $e');
          }

          // Request/response bodies hold the user's transactions: never log them in release builds.
          if (!kDebugMode) return handler.next(options);

          // Generate and log the exact curl command line by line to prevent Logcat truncation
          try {
            final fullPath = options.path.startsWith('http') 
                ? options.path 
                : '${options.baseUrl}${options.path}';
            
            final List<String> curlLines = [];
            curlLines.add('curl -X ${options.method} "$fullPath"');
            
            options.headers.forEach((key, value) {
              final shown = key.toLowerCase() == 'authorization' ? 'Bearer <redacted>' : value;
              curlLines.add('  -H "$key: $shown"');
            });
            
            if (options.data != null) {
              final bodyStr = jsonEncode(options.data);
              curlLines.add("  -d '$bodyStr'");
            }

            debugPrint('\n--- SyncApiClient REQUEST ---');
            debugPrint('URL: ${options.method} $fullPath');
            debugPrint('CURL:');
            for (int i = 0; i < curlLines.length; i++) {
              final isLast = i == curlLines.length - 1;
              debugPrint('${curlLines[i]}${isLast ? "" : " \\"}');
            }
            debugPrint('-----------------------------\n');
          } catch (e) {
            debugPrint('SyncApiClient request log error: $e');
          }

          return handler.next(options);
        },
        onResponse: (response, handler) {
          if (!kDebugMode) return handler.next(response);
          debugPrint('\n--- SyncApiClient RESPONSE ---');
          debugPrint('Status: ${response.statusCode}');
          debugPrint('Path: ${response.requestOptions.path}');
          debugPrint('Data: ${response.data}');
          debugPrint('------------------------------\n');
          return handler.next(response);
        },
        onError: (e, handler) {
          if (!kDebugMode) return handler.next(e);
          debugPrint('\n--- SyncApiClient ERROR ---');
          debugPrint('Path: ${e.requestOptions.path}');
          debugPrint('Status: ${e.response?.statusCode}');
          debugPrint('Message: ${e.message}');
          debugPrint('Response Data: ${e.response?.data}');
          debugPrint('---------------------------\n');
          return handler.next(e);
        },
      ),
    );
  }

  Dio get dio => _dio;

  Future<List<Map<String, dynamic>>> pushBatch(
    String entityType,
    List<Map<String, dynamic>> operations,
  ) async {
    try {
      final response = await _dio.post(
        '/sync/$entityType/batch',
        data: {'operations': operations},
        // A connected but busy server needs longer than an unreachable one.
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = response.data;
        if (data is List) {
          return List<Map<String, dynamic>>.from(data);
        } else if (data is Map && data['results'] is List) {
          return List<Map<String, dynamic>>.from(data['results']);
        }
      }
      throw DioException(
        requestOptions: RequestOptions(path: '/sync/$entityType/batch'),
        response: response,
      );
    } on DioException catch (e) {
      debugPrint('SyncApiClient.pushBatch failed for $entityType: ${e.message}');
      rethrow;
    }
  }

  Future<Map<String, dynamic>> pull(
    String entityType,
    String? sinceCursor, {
    int limit = 200,
  }) async {
    try {
      final queryParams = {
        if (sinceCursor != null) 'since': sinceCursor,
        'limit': limit,
      };
      final response = await _dio.get(
        '/sync/$entityType',
        queryParameters: queryParams,
      );
      if (response.statusCode == 200) {
        return Map<String, dynamic>.from(response.data);
      }
      throw DioException(
        requestOptions: RequestOptions(path: '/sync/$entityType'),
        response: response,
      );
    } on DioException catch (e) {
      debugPrint('SyncApiClient.pull failed for $entityType: ${e.message}');
      rethrow;
    }
  }

  /// Removed accounts the server can bring back.
  Future<List<Map<String, dynamic>>> removedAccounts() async {
    final response = await _dio.get('/accounts/removed');
    return (response.data as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  /// Restores an account and the transactions deleted along with it. They
  /// arrive on this phone with the next sync.
  Future<void> restoreAccount(String serverId) => _dio.post(
        '/accounts/${Uri.encodeComponent(serverId)}/restore',
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
}
