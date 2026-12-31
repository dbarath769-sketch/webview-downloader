import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path_provider/path_provider.dart';

class DownloadEngine {
  DownloadEngine._internal() {
    _httpClient = HttpClient()
      ..maxConnectionsPerHost = 12
      ..idleTimeout = const Duration(seconds: 30);
    _persistentClient = IOClient(_httpClient);
    _sharedDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(minutes: 10),
        followRedirects: true,
        maxRedirects: 5,
      ),
    );
  }

  static final DownloadEngine instance = DownloadEngine._internal();

  static const MethodChannel storageChannel = MethodChannel(
    'com.example.webview_downloader/storage',
  );

  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  late final HttpClient _httpClient;
  late final http.Client _persistentClient;
  late final Dio _sharedDio;

  final ValueNotifier<int> tasksVersion = ValueNotifier<int>(0);
  final List<Map<String, dynamic>> tasks = <Map<String, dynamic>>[];

  int maxParallelDownloads = 2;
  int activeDownloads = 0;
  DateTime _lastNotifUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isDownloading =>
      activeDownloads > 0 ||
      tasks.any((Map<String, dynamic> task) => task['queued'] == true);

  void _notify() {
    tasksVersion.value++;
  }

  void setMaxParallelDownloads(int count) {
    maxParallelDownloads = count.clamp(1, 5);
    _processQueue();
  }

  void removeTaskAt(int index) {
    if (index >= 0 && index < tasks.length) {
      tasks.removeAt(index);
      _notify();
    }
  }

  void clearFinished() {
    tasks.removeWhere(
      (Map<String, dynamic> t) => t['done'] == true || t['error'] == true,
    );
    _notify();
  }

  void enqueue({
    required String url,
    required bool isHls,
    required String qualityLabel,
    required String fileName,
    required String targetDirectory,
    required String pageUrl,
  }) {
    final String safeName =
        fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final Map<String, dynamic> task = <String, dynamic>{
      'url': url,
      'isHls': isHls,
      'quality': qualityLabel,
      'name': safeName,
      'dir': targetDirectory,
      'pageUrl': pageUrl,
      'path': '$targetDirectory/$safeName',
      'progress': 0.0,
      'status': 'Queued (Waiting...)',
      'queued': true,
      'done': false,
      'error': false,
    };

    tasks.insert(0, task);
    _notify();
    _processQueue();
  }

  void _processQueue() {
    while (activeDownloads < maxParallelDownloads) {
      final int nextIndex = tasks.lastIndexWhere(
        (Map<String, dynamic> t) =>
            t['queued'] == true && t['done'] == false && t['error'] == false,
      );
      if (nextIndex == -1) break;

      final Map<String, dynamic> task = tasks[nextIndex];
      task['queued'] = false;
      task['status'] = 'Starting...';
      activeDownloads++;
      _notify();

      unawaited(_executeTask(task));
    }

    if (activeDownloads == 0 &&
        !tasks.any((Map<String, dynamic> t) => t['queued'] == true)) {
      unawaited(_stopForegroundService());
    }
  }

  Future<void> _updateForegroundNotification(
    String title,
    String status,
    double progress, {
    bool force = false,
  }) async {
    if (!Platform.isAndroid) return;
    final DateTime now = DateTime.now();
    if (!force &&
        now.difference(_lastNotifUpdate).inMilliseconds < 450) {
      return;
    }
    _lastNotifUpdate = now;
    try {
      await storageChannel.invokeMethod<bool>(
        'startOrUpdateForegroundService',
        <String, dynamic>{
          'title': title,
          'status': status,
          'progress': (progress * 100).round().clamp(0, 100),
        },
      );
    } catch (_) {
      // Ignore on non-Android platforms or tests.
    }
  }

  Future<void> _stopForegroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await storageChannel.invokeMethod<bool>('stopForegroundService');
    } catch (_) {
      // Ignore on non-Android platforms or tests.
    }
  }

  Future<Map<String, String>> _buildHeaders(
    String targetUrl,
    String pageUrl,
  ) async {
    final String referer = pageUrl.isNotEmpty ? pageUrl : targetUrl;
    final Uri? refUri = Uri.tryParse(referer);
    final Map<String, String> headers = <String, String>{
      'User-Agent': mobileUserAgent,
      'Referer': referer,
      if (refUri != null && refUri.hasScheme && refUri.host.isNotEmpty)
        'Origin': '${refUri.scheme}://${refUri.host}',
      'Connection': 'keep-alive',
    };

    try {
      final CookieManager cookieManager = CookieManager.instance();
      final Map<String, String> cookieMap = <String, String>{};
      for (final String candidate in <String>{
        if (pageUrl.isNotEmpty) pageUrl,
        targetUrl,
      }) {
        final List<Cookie> cookies = await cookieManager.getCookies(
          url: WebUri(candidate),
        );
        for (final Cookie c in cookies) {
          cookieMap[c.name] = c.value.toString();
        }
      }
      if (cookieMap.isNotEmpty) {
        headers['Cookie'] = cookieMap.entries
            .map((MapEntry<String, String> e) => '${e.key}=${e.value}')
            .join('; ');
      }
    } catch (_) {
      // Ignore cookie lookup errors on unsupported platforms/tests.
    }
    return headers;
  }

  String _formatSpeed(int totalBytes, Duration elapsed) {
    final double seconds = elapsed.inMilliseconds / 1000.0;
    if (seconds <= 0.05) return '0 KB/s';
    final double bytesPerSec = totalBytes / seconds;
    if (bytesPerSec >= 1024 * 1024) {
      return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
  }

  Future<void> _validateMp4File(File file) async {
    if (!await file.exists()) {
      throw Exception('Output video file does not exist');
    }
    final int size = await file.length();
    if (size < 1024) {
      throw Exception('Downloaded file is too small ($size bytes)');
    }
    final RandomAccessFile raf = await file.open();
    try {
      final List<int> header = await raf.read(16);
      if (header.length < 8) {
        throw Exception('Invalid video header');
      }
      final String firstChar = String.fromCharCode(header[0]);
      if (firstChar == '<' || firstChar == '{') {
        throw Exception('Server returned HTML/JSON instead of video');
      }
      final String boxType = String.fromCharCodes(header.sublist(4, 8));
      const List<String> validBoxes = <String>[
        'ftyp',
        'moov',
        'mdat',
        'wide',
        'free',
      ];
      if (!validBoxes.contains(boxType)) {
        throw Exception('Invalid MP4 container header ($boxType)');
      }
    } finally {
      await raf.close();
    }
  }

  Future<void> _triggerMediaScanner(String path) async {
    if (!Platform.isAndroid) return;
    try {
      await storageChannel.invokeMethod<bool>(
        'scanFile',
        <String, dynamic>{'path': path},
      );
    } catch (_) {
      // Ignore scanner errors.
    }
  }

  Future<String> _publishToPublicDownloads(
    File stagedFile,
    String targetDirPath,
    String fileName,
  ) async {
    if (!await stagedFile.exists() || await stagedFile.length() == 0) {
      throw Exception('Downloaded file is empty');
    }

    final Directory targetDir = Directory(targetDirPath);
    try {
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      final String directPath = '${targetDir.path}/$fileName';
      if (stagedFile.path != directPath) {
        await stagedFile.copy(directPath);
        await stagedFile.delete();
      }
      final File finalFile = File(directPath);
      if (!await finalFile.exists() || await finalFile.length() == 0) {
        throw Exception('Final file verification failed');
      }
      await _triggerMediaScanner(directPath);
      return directPath;
    } catch (_) {
      final String? mediaStorePath = await storageChannel.invokeMethod<String>(
        'saveToMediaStoreDownloads',
        <String, dynamic>{
          'sourcePath': stagedFile.path,
          'fileName': fileName,
        },
      );
      if (await stagedFile.exists()) {
        await stagedFile.delete();
      }
      if (mediaStorePath == null || mediaStorePath.isEmpty) {
        throw Exception('Failed to save to public Downloads');
      }
      return mediaStorePath;
    }
  }

  Future<void> _executeTask(Map<String, dynamic> task) async {
    final String url = task['url'] as String;
    final bool isHls = task['isHls'] == true;
    final String fileName = task['name'] as String;
    final String targetDir = task['dir'] as String;
    final String pageUrl = (task['pageUrl'] ?? '').toString();

    final Directory tempRoot = await getTemporaryDirectory();
    final File stagedFile = File(
      '${tempRoot.path}/dl_${DateTime.now().millisecondsSinceEpoch}_$fileName',
    );

    await _updateForegroundNotification(
      fileName,
      'Starting download...',
      0.0,
      force: true,
    );

    try {
      final Map<String, String> headers = await _buildHeaders(url, pageUrl);

      if (isHls || url.toLowerCase().contains('.m3u8')) {
        await _downloadAndRemuxHls(url, stagedFile, task, headers, fileName);
      } else {
        await _downloadMp4Smart(url, stagedFile, task, headers, fileName);
      }

      await _validateMp4File(stagedFile);

      final String publicPath = await _publishToPublicDownloads(
        stagedFile,
        targetDir,
        fileName,
      );

      task['path'] = publicPath;
      task['progress'] = 1.0;
      task['status'] = 'Completed';
      task['done'] = true;
      task['error'] = false;
    } catch (e) {
      if (await stagedFile.exists()) {
        await stagedFile.delete();
      }
      task['status'] = 'Failed: $e';
      task['error'] = true;
      task['done'] = false;
    } finally {
      activeDownloads = (activeDownloads - 1).clamp(0, 999);
      _notify();
      _processQueue();
    }
  }

  Future<void> _downloadMp4Smart(
    String url,
    File outputFile,
    Map<String, dynamic> task,
    Map<String, String> headers,
    String fileName,
  ) async {
    int totalLength = 0;
    bool supportsRanges = false;

    try {
      final http.Response headResp = await _persistentClient
          .head(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 8));
      totalLength =
          int.tryParse(headResp.headers['content-length'] ?? '0') ?? 0;
      final String acceptRanges =
          (headResp.headers['accept-ranges'] ?? '').toLowerCase();
      supportsRanges = acceptRanges.contains('bytes');
    } catch (_) {
      // Fallback to single-stream Dio download below.
    }

    if (supportsRanges && totalLength > 2 * 1024 * 1024) {
      await _downloadMp4ParallelRanges(
        url,
        outputFile,
        totalLength,
        task,
        headers,
        fileName,
      );
      return;
    }

    final Stopwatch stopwatch = Stopwatch()..start();
    await _sharedDio.download(
      url,
      outputFile.path,
      options: Options(headers: headers),
      onReceiveProgress: (int received, int total) {
        final String speed = _formatSpeed(received, stopwatch.elapsed);
        if (total > 0) {
          final double pct = (received / total).clamp(0.0, 1.0);
          final String status =
              '${(pct * 100).toStringAsFixed(1)}% • $speed (${(received / (1024 * 1024)).toStringAsFixed(1)} MB)';
          task['progress'] = pct;
          task['status'] = status;
          unawaited(_updateForegroundNotification(fileName, status, pct));
        } else {
          final String status =
              '${(received / (1024 * 1024)).toStringAsFixed(1)} MB • $speed';
          task['status'] = status;
          unawaited(_updateForegroundNotification(fileName, status, 0.0));
        }
        _notify();
      },
    );
  }

  Future<void> _downloadMp4ParallelRanges(
    String url,
    File outputFile,
    int totalLength,
    Map<String, dynamic> task,
    Map<String, String> headers,
    String fileName,
  ) async {
    const int chunkCount = 6;
    final int chunkSize = (totalLength / chunkCount).ceil();
    final Directory tempDir = await getTemporaryDirectory();
    final Directory partDir = Directory(
      '${tempDir.path}/mp4_parts_${DateTime.now().millisecondsSinceEpoch}',
    );
    await partDir.create(recursive: true);

    final List<File> partFiles = List<File>.generate(
      chunkCount,
      (int i) => File('${partDir.path}/part_$i.bin'),
    );
    final List<int> chunkDownloaded = List<int>.filled(chunkCount, 0);
    final Stopwatch stopwatch = Stopwatch()..start();

    try {
      await Future.wait(
        List<Future<void>>.generate(chunkCount, (int index) async {
          final int start = index * chunkSize;
          if (start >= totalLength) return;
          final int end = ((index + 1) * chunkSize - 1).clamp(0, totalLength - 1);
          final int expectedBytes = end - start + 1;
          final File partFile = partFiles[index];

          for (int attempt = 0; attempt < 4; attempt++) {
            final int existing =
                await partFile.exists() ? await partFile.length() : 0;
            chunkDownloaded[index] = existing;
            if (existing >= expectedBytes) {
              return;
            }

            final int resumeStart = start + existing;
            final Map<String, String> rangeHeaders = <String, String>{
              ...headers,
              'Range': 'bytes=$resumeStart-$end',
            };

            IOSink? sink;
            try {
              final http.Request req = http.Request('GET', Uri.parse(url))
                ..headers.addAll(rangeHeaders);
              final http.StreamedResponse resp = await _persistentClient
                  .send(req)
                  .timeout(const Duration(seconds: 20));
              if (resp.statusCode != 206 && resp.statusCode != 200) {
                throw HttpException('Range HTTP ${resp.statusCode}');
              }

              sink = partFile.openWrite(mode: FileMode.writeOnlyAppend);
              await for (final List<int> data in resp.stream) {
                sink.add(data);
                chunkDownloaded[index] += data.length;

                final int totalGot = chunkDownloaded.fold<int>(
                  0,
                  (int sum, int v) => sum + v,
                );
                final double pct = (totalGot / totalLength).clamp(0.0, 0.99);
                final String speed =
                    _formatSpeed(totalGot, stopwatch.elapsed);
                final String status =
                    '${(pct * 100).toStringAsFixed(1)}% • $speed (${(totalGot / (1024 * 1024)).toStringAsFixed(1)} MB)';
                task['progress'] = pct;
                task['status'] = status;
                _notify();
                unawaited(
                  _updateForegroundNotification(fileName, status, pct),
                );
              }
              await sink.flush();
              await sink.close();
              sink = null;
              return;
            } catch (_) {
              if (sink != null) {
                await sink.close();
              }
              if (attempt < 3) {
                await Future<void>.delayed(
                  Duration(milliseconds: 400 * (attempt + 1)),
                );
              }
            }
          }
          throw Exception('Chunk ${index + 1} failed after retries');
        }),
      );

      final IOSink outSink = outputFile.openWrite(mode: FileMode.writeOnly);
      try {
        for (int i = 0; i < chunkCount; i++) {
          final File partFile = partFiles[i];
          if (await partFile.exists()) {
            await outSink.addStream(partFile.openRead());
          }
        }
        await outSink.flush();
      } finally {
        await outSink.close();
      }
    } finally {
      if (await partDir.exists()) {
        await partDir.delete(recursive: true);
      }
    }
  }

  Future<void> _downloadAndRemuxHls(
    String m3u8Url,
    File outputFile,
    Map<String, dynamic> task,
    Map<String, String> headers,
    String fileName,
  ) async {
    final Directory tempDir = await getTemporaryDirectory();
    final Directory chunkDir = Directory(
      '${tempDir.path}/hls_chunks_${DateTime.now().millisecondsSinceEpoch}',
    );

    final http.Response playlistResp = await _persistentClient
        .get(Uri.parse(m3u8Url), headers: headers)
        .timeout(const Duration(seconds: 12));
    if (playlistResp.statusCode < 200 || playlistResp.statusCode >= 300) {
      throw Exception('Playlist HTTP ${playlistResp.statusCode}');
    }

    final Uri baseUri = Uri.parse(m3u8Url);
    final List<String> lines = const LineSplitter().convert(playlistResp.body);
    final List<String> segmentUrls = <String>[];

    for (final String rawLine in lines) {
      final String line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      segmentUrls.add(baseUri.resolve(line).toString());
    }

    if (segmentUrls.isEmpty) {
      throw Exception('No video segments found in HLS playlist');
    }

    await chunkDir.create(recursive: true);

    const int workerCount = 10;
    int nextIndex = 0;
    int completedCount = 0;
    int succeededCount = 0;
    int totalBytes = 0;
    final Stopwatch stopwatch = Stopwatch()..start();
    final List<File?> orderedFiles =
        List<File?>.filled(segmentUrls.length, null);

    Future<void> runWorker() async {
      while (true) {
        final int index = nextIndex;
        if (index >= segmentUrls.length) break;
        nextIndex++;

        final File segFile = File('${chunkDir.path}/seg_$index.ts');

        // Never re-download already completed segments
        if (await segFile.exists() && await segFile.length() > 0) {
          orderedFiles[index] = segFile;
          succeededCount++;
          totalBytes += await segFile.length();
          completedCount++;
          continue;
        }

        final String segUrl = segmentUrls[index];
        List<int>? bytes;

        for (int attempt = 0; attempt < 4; attempt++) {
          try {
            final http.Response segResp = await _persistentClient
                .get(Uri.parse(segUrl), headers: headers)
                .timeout(const Duration(seconds: 15));
            if (segResp.statusCode >= 200 &&
                segResp.statusCode < 300 &&
                segResp.bodyBytes.isNotEmpty) {
              bytes = segResp.bodyBytes;
              break;
            }
          } catch (_) {
            // Retry only this failed segment.
          }
          if (attempt < 3) {
            await Future<void>.delayed(
              Duration(milliseconds: 350 * (attempt + 1)),
            );
          }
        }

        if (bytes != null) {
          await segFile.writeAsBytes(bytes, flush: true);
          orderedFiles[index] = segFile;
          succeededCount++;
          totalBytes += bytes.length;
        }

        completedCount++;
        final double progress = (completedCount / segmentUrls.length) * 0.90;
        final String speed = _formatSpeed(totalBytes, stopwatch.elapsed);
        final String status =
            '${(progress * 100).toStringAsFixed(0)}% • $speed ($completedCount/${segmentUrls.length})';
        task['progress'] = progress;
        task['status'] = status;
        _notify();
        unawaited(_updateForegroundNotification(fileName, status, progress));
      }
    }

    await Future.wait(
      List<Future<void>>.generate(
        workerCount < segmentUrls.length ? workerCount : segmentUrls.length,
        (_) => runWorker(),
      ),
    );

    if (succeededCount == 0) {
      throw Exception('All ${segmentUrls.length} HLS segments failed');
    }

    const String remuxStatus = 'Remuxing into playable MP4...';
    task['progress'] = 0.92;
    task['status'] = remuxStatus;
    _notify();
    await _updateForegroundNotification(
      fileName,
      remuxStatus,
      0.92,
      force: true,
    );

    final File mergedTsFile = File('${chunkDir.path}/merged.ts');
    final IOSink tsSink = mergedTsFile.openWrite(mode: FileMode.writeOnly);
    try {
      for (final File? segFile in orderedFiles) {
        if (segFile != null && await segFile.exists()) {
          await tsSink.addStream(segFile.openRead());
        }
      }
      await tsSink.flush();
    } finally {
      await tsSink.close();
    }

    final String primaryCmd =
        '-y -fflags +genpts -i "${mergedTsFile.path}" -c copy -bsf:a aac_adtstoasc -movflags +faststart "${outputFile.path}"';
    var session = await FFmpegKit.execute(primaryCmd);
    var returnCode = await session.getReturnCode();

    if (!ReturnCode.isSuccess(returnCode)) {
      final String fallbackCmd =
          '-y -fflags +genpts -i "${mergedTsFile.path}" -c copy -movflags +faststart "${outputFile.path}"';
      session = await FFmpegKit.execute(fallbackCmd);
      returnCode = await session.getReturnCode();
    }

    if (!ReturnCode.isSuccess(returnCode)) {
      final String? logs = await session.getFailStackTrace();
      throw Exception(
        'FFmpeg remux failed (${returnCode?.getValue()}): ${logs ?? ''}',
      );
    }

    await _validateMp4File(outputFile);

    // Delete temporary .ts segments only after final MP4 is verified
    if (await chunkDir.exists()) {
      await chunkDir.delete(recursive: true);
    }
  }
}
