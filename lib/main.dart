import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WebViewDownloaderApp());
}

class WebViewDownloaderApp extends StatelessWidget {
  const WebViewDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    const Color bgColor = Color(0xFF0F172A);
    const Color cardColor = Color(0xFF1E293B);
    const Color accentRed = Color(0xFFE11D48);
    const Color progressBlue = Color(0xFF38BDF8);

    return MaterialApp(
      title: 'VidMate Browser Downloader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: bgColor,
        cardColor: cardColor,
        colorScheme: const ColorScheme.dark(
          primary: accentRed,
          secondary: progressBlue,
          surface: cardColor,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: bgColor,
          elevation: 0,
          foregroundColor: Colors.white,
        ),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: cardColor,
          contentTextStyle: TextStyle(color: Colors.white),
          behavior: SnackBarBehavior.floating,
        ),
      ),
      home: const BrowserHomePage(),
    );
  }
}

class QuickSite {
  final String name;
  final String url;
  final IconData icon;
  final Color color;

  const QuickSite({
    required this.name,
    required this.url,
    required this.icon,
    required this.color,
  });
}

class HlsVariant {
  final String label;
  final String url;
  final int bandwidth;
  final int height;

  const HlsVariant({
    required this.label,
    required this.url,
    required this.bandwidth,
    required this.height,
  });
}

class BrowserHomePage extends StatefulWidget {
  const BrowserHomePage({super.key});

  @override
  State<BrowserHomePage> createState() => _BrowserHomePageState();
}

class _BrowserHomePageState extends State<BrowserHomePage> {
  static const Color _bgColor = Color(0xFF0F172A);
  static const Color _cardColor = Color(0xFF1E293B);
  static const Color _accentRed = Color(0xFFE11D48);
  static const Color _progressBlue = Color(0xFF38BDF8);

  static const String _mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static const List<QuickSite> _quickSites = [
    QuickSite(
      name: 'Pornhub',
      url: 'https://www.pornhub.com/',
      icon: Icons.play_circle_filled,
      color: Color(0xFFFF9900),
    ),
    QuickSite(
      name: 'xHamster',
      url: 'https://xhamster2.com/',
      icon: Icons.videocam_rounded,
      color: Color(0xFFE11D48),
    ),
    QuickSite(
      name: 'YouPorn',
      url: 'https://www.youporn.com/',
      icon: Icons.smart_display_rounded,
      color: Color(0xFFEC4899),
    ),
    QuickSite(
      name: 'RedTube',
      url: 'https://www.redtube.com/',
      icon: Icons.movie_creation_rounded,
      color: Color(0xFFDC2626),
    ),
    QuickSite(
      name: 'FreePornVideos',
      url: 'https://www.freepornvideos.xxx/',
      icon: Icons.video_library_rounded,
      color: Color(0xFF38BDF8),
    ),
  ];

  final TextEditingController _urlController = TextEditingController();
  final FocusNode _urlFocusNode = FocusNode();
  final ValueNotifier<int> _tasksNotifier = ValueNotifier<int>(0);

  InAppWebViewController? _webViewController;
  bool _showHome = true;
  int _pageProgress = 0;
  String _currentUrl = '';

  final List<String> _detectedVideos = [];
  final List<Map<String, dynamic>> _downloadTasks = [];

  int _maxParallelDownloads = 2;
  int _activeDownloads = 0;
  bool _autoStartDownload = true;

  bool get _isDownloading =>
      _activeDownloads > 0 ||
      _downloadTasks.any((task) => task['queued'] == true);

  @override
  void dispose() {
    _urlController.dispose();
    _urlFocusNode.dispose();
    _tasksNotifier.dispose();
    super.dispose();
  }

  void _notifyTasksChanged() {
    _tasksNotifier.value++;
    if (mounted) {
      setState(() {});
    }
  }

  String _normalizeInputUrl(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (!trimmed.contains(' ') && trimmed.contains('.')) {
      return 'https://$trimmed';
    }
    return 'https://www.google.com/search?q=${Uri.encodeComponent(trimmed)}';
  }

  void _loadUrl(String rawUrl) {
    final String target = _normalizeInputUrl(rawUrl);
    if (target.isEmpty) return;

    _urlFocusNode.unfocus();
    setState(() {
      _showHome = false;
      _currentUrl = target;
      _urlController.text = target;
      _detectedVideos.clear();
    });

    if (_webViewController != null) {
      _webViewController!.loadUrl(
        urlRequest: URLRequest(url: WebUri(target)),
      );
    }
  }

  bool _isValidVideoUrl(String url) {
    final String lower = url.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return false;
    }
    if (lower.contains('.ts') && !lower.contains('.m3u8')) {
      final Uri? uri = Uri.tryParse(lower);
      if (uri != null && uri.path.endsWith('.ts')) {
        return false;
      }
    }
    const List<String> ignoredExtensions = [
      '.jpg',
      '.jpeg',
      '.png',
      '.gif',
      '.webp',
      '.svg',
      '.ico',
      '.css',
      '.js',
      '.woff',
      '.woff2',
      '.ttf',
      '.json',
    ];
    final Uri? parsed = Uri.tryParse(lower);
    final String path = parsed?.path ?? lower;
    for (final String ext in ignoredExtensions) {
      if (path.endsWith(ext)) {
        return false;
      }
    }
    if (path.contains('favicon')) return false;

    return path.endsWith('.mp4') ||
        path.endsWith('.m3u8') ||
        lower.contains('.mp4?') ||
        lower.contains('.m3u8?');
  }

  void _addDetectedVideo(String url) {
    final String cleaned = url.trim().replaceAll(r'\/', '/');
    if (!_isValidVideoUrl(cleaned)) return;
    if (!_detectedVideos.contains(cleaned)) {
      setState(() {
        _detectedVideos.add(cleaned);
      });
    }
  }

  Future<void> _scanPageForVideos(InAppWebViewController controller) async {
    const String js = '''
      (function() {
        var found = new Set();
        try {
          var videos = document.querySelectorAll('video');
          videos.forEach(function(v) {
            if (v.src) found.add(v.src);
            if (v.currentSrc) found.add(v.currentSrc);
          });
          var sources = document.querySelectorAll('video source, source');
          sources.forEach(function(s) {
            if (s.src) found.add(s.src);
          });
          var html = document.documentElement ? document.documentElement.innerHTML : '';
          var regex = /https?:\\\\/\\\\/[^"'\\\\s<>]+\\\\.(?:mp4|m3u8)(?:\\\\?[^"'\\\\s<>]*)?/gi;
          var matches = html.match(regex);
          if (matches) {
            matches.forEach(function(m) {
              found.add(m.replace(/\\\\\\//g, '/'));
            });
          }
        } catch (e) {}
        return JSON.stringify(Array.from(found));
      })();
    ''';

    try {
      final dynamic result = await controller.evaluateJavascript(source: js);
      if (result == null) return;
      final String rawString = result.toString();
      if (rawString.isEmpty || rawString == 'null') return;
      final dynamic decoded = jsonDecode(rawString);
      if (decoded is List) {
        for (final dynamic item in decoded) {
          if (item is String) {
            _addDetectedVideo(item);
          }
        }
      }
    } catch (_) {
      // Ignore JS evaluation errors on restricted frames.
    }
  }

  Map<String, String> _requestHeaders() {
    return {
      'User-Agent': _mobileUserAgent,
      if (_currentUrl.isNotEmpty) 'Referer': _currentUrl,
    };
  }

  Future<List<HlsVariant>> _parseHlsVariants(String playlistUrl) async {
    try {
      final http.Response response = await http.get(
        Uri.parse(playlistUrl),
        headers: _requestHeaders(),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return [];
      }
      final List<String> lines = const LineSplitter().convert(response.body);
      final List<HlsVariant> variants = [];
      final Uri baseUri = Uri.parse(playlistUrl);

      for (int i = 0; i < lines.length; i++) {
        final String line = lines[i].trim();
        if (line.startsWith('#EXT-X-STREAM-INF:')) {
          int bandwidth = 0;
          int height = 0;
          String label = 'Auto';

          final RegExp bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line) != null
              ? RegExp(r'BANDWIDTH=(\d+)')
              : RegExp(r'AVERAGE-BANDWIDTH=(\d+)');
          final Match? bw = bwMatch.firstMatch(line);
          if (bw != null) {
            bandwidth = int.tryParse(bw.group(1) ?? '0') ?? 0;
          }

          final Match? res = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
          if (res != null) {
            final String w = res.group(1) ?? '';
            final String h = res.group(2) ?? '';
            height = int.tryParse(h) ?? 0;
            label = '${h}p (${w}x$h)';
          } else if (bandwidth > 0) {
            label = '${(bandwidth / 1000).round()} kbps';
          }

          String? nextUrl;
          for (int j = i + 1; j < lines.length; j++) {
            final String candidate = lines[j].trim();
            if (candidate.isNotEmpty && !candidate.startsWith('#')) {
              nextUrl = baseUri.resolve(candidate).toString();
              break;
            }
          }

          if (nextUrl != null) {
            variants.add(
              HlsVariant(
                label: label,
                url: nextUrl,
                bandwidth: bandwidth,
                height: height,
              ),
            );
          }
        }
      }

      variants.sort((a, b) {
        final int heightCmp = b.height.compareTo(a.height);
        if (heightCmp != 0) return heightCmp;
        return b.bandwidth.compareTo(a.bandwidth);
      });
      return variants;
    } catch (_) {
      return [];
    }
  }

  String _pickBestVideoUrl() {
    final List<String> mp4s = _detectedVideos
        .where((u) => u.toLowerCase().contains('.mp4'))
        .toList();
    if (mp4s.isNotEmpty) return mp4s.first;
    return _detectedVideos.first;
  }

  Future<void> _onFabPressed() async {
    if (_detectedVideos.isEmpty) {
      _openDownloadsPage();
      return;
    }

    if (_autoStartDownload) {
      final String chosen = _pickBestVideoUrl();
      if (chosen.toLowerCase().contains('.m3u8')) {
        final List<HlsVariant> variants = await _parseHlsVariants(chosen);
        final String bestHls =
            variants.isNotEmpty ? variants.first.url : chosen;
        _enqueueDownload(bestHls);
      } else {
        _enqueueDownload(chosen);
      }
      return;
    }

    await _showDetectedVideosSheet();
  }

  Future<void> _showDetectedVideosSheet() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.video_collection, color: _accentRed),
                    const SizedBox(width: 8),
                    Text(
                      'Detected Videos (${_detectedVideos.length})',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _detectedVideos.length,
                    separatorBuilder: (_, _) => const Divider(height: 12),
                    itemBuilder: (BuildContext context, int index) {
                      final String videoUrl = _detectedVideos[index];
                      final bool isHls =
                          videoUrl.toLowerCase().contains('.m3u8');
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: _bgColor,
                          child: Icon(
                            isHls ? Icons.hd : Icons.movie,
                            color: isHls ? _progressBlue : _accentRed,
                          ),
                        ),
                        title: Text(
                          isHls ? 'HLS Stream (.m3u8)' : 'MP4 Video (.mp4)',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          videoUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white60,
                          ),
                        ),
                        trailing: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _accentRed,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            Navigator.of(sheetContext).pop();
                            if (isHls) {
                              await _showHlsQualityPicker(videoUrl);
                            } else {
                              _enqueueDownload(videoUrl);
                            }
                          },
                          child: Text(isHls ? 'Quality' : 'Download'),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showHlsQualityPicker(String m3u8Url) async {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: _accentRed),
      ),
    );

    final List<HlsVariant> variants = await _parseHlsVariants(m3u8Url);
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    if (variants.isEmpty) {
      _enqueueDownload(m3u8Url);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select HLS Quality',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: variants.length,
                    itemBuilder: (BuildContext context, int index) {
                      final HlsVariant v = variants[index];
                      return ListTile(
                        leading: const Icon(Icons.high_quality,
                            color: _progressBlue),
                        title: Text(v.label),
                        subtitle: Text(
                          v.bandwidth > 0
                              ? '${(v.bandwidth / 1000).round()} kbps'
                              : 'HLS Playlist',
                          style: const TextStyle(color: Colors.white60),
                        ),
                        trailing: const Icon(Icons.download_rounded,
                            color: _accentRed),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          _enqueueDownload(v.url);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _buildFileName(String url) {
    final int timestamp = DateTime.now().millisecondsSinceEpoch;
    final bool isHls = url.toLowerCase().contains('.m3u8');
    final Uri? uri = Uri.tryParse(url);
    String base = 'video_$timestamp';
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final String last = uri.pathSegments.last;
      if (last.isNotEmpty && last.length <= 40) {
        base = last.replaceAll(RegExp(r'\.(mp4|m3u8)$', caseSensitive: false), '');
      }
    }
    if (base.trim().isEmpty) {
      base = 'video_$timestamp';
    }
    final String ext = isHls ? 'ts' : 'mp4';
    return '${base}_$timestamp.$ext';
  }

  Future<String> _getPublicDownloadPath(String fileName) async {
    final String safeName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    if (Platform.isAndroid) {
      try {
        final Directory downloadsDir = Directory('/storage/emulated/0/Download');
        if (!await downloadsDir.exists()) {
          await downloadsDir.create(recursive: true);
        }
        return '${downloadsDir.path}/$safeName';
      } catch (_) {
        // Fall back to app documents directory if public storage is unavailable.
      }
    }
    final Directory docsDir = await getApplicationDocumentsDirectory();
    return '${docsDir.path}/$safeName';
  }

  void _enqueueDownload(String url) {
    final String fileName = _buildFileName(url);
    final Map<String, dynamic> task = {
      'url': url,
      'name': fileName,
      'path': '',
      'progress': 0.0,
      'status': 'Queued (Waiting...)',
      'queued': true,
      'done': false,
      'error': false,
    };

    _downloadTasks.insert(0, task);
    _notifyTasksChanged();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added to downloads: $fileName'),
          action: SnackBarAction(
            label: 'VIEW',
            textColor: _progressBlue,
            onPressed: _openDownloadsPage,
          ),
        ),
      );
    }

    _processDownloadQueue();
  }

  void _processDownloadQueue() {
    while (_activeDownloads < _maxParallelDownloads) {
      final int nextIndex = _downloadTasks.lastIndexWhere(
        (Map<String, dynamic> t) =>
            t['queued'] == true && t['done'] == false && t['error'] == false,
      );
      if (nextIndex == -1) break;

      final Map<String, dynamic> task = _downloadTasks[nextIndex];
      task['queued'] = false;
      task['status'] = 'Starting...';
      _activeDownloads++;
      _notifyTasksChanged();

      _executeDownload(task);
    }
  }

  Future<void> _executeDownload(Map<String, dynamic> task) async {
    final String url = task['url'] as String;
    final String fileName = task['name'] as String;

    try {
      final String savePath = await _getPublicDownloadPath(fileName);
      task['path'] = savePath;

      if (url.toLowerCase().contains('.m3u8')) {
        await _downloadAndMergeHls(url, savePath, task);
      } else {
        await _downloadDirectMp4(url, savePath, task);
      }

      task['progress'] = 1.0;
      task['status'] = 'Completed';
      task['done'] = true;
      task['error'] = false;
    } catch (e) {
      task['status'] = 'Failed: $e';
      task['error'] = true;
      task['done'] = false;
    } finally {
      _activeDownloads = (_activeDownloads - 1).clamp(0, 999);
      _notifyTasksChanged();
      _processDownloadQueue();
    }
  }

  Future<void> _downloadDirectMp4(
    String url,
    String savePath,
    Map<String, dynamic> task,
  ) async {
    final Dio dio = Dio();
    await dio.download(
      url,
      savePath,
      options: Options(
        headers: _requestHeaders(),
        followRedirects: true,
        maxRedirects: 5,
      ),
      onReceiveProgress: (int received, int total) {
        if (total > 0) {
          final double pct = (received / total).clamp(0.0, 1.0);
          task['progress'] = pct;
          task['status'] = '${(pct * 100).toStringAsFixed(1)}%';
        } else {
          final double mb = received / (1024 * 1024);
          task['status'] = '${mb.toStringAsFixed(1)} MB';
        }
        _notifyTasksChanged();
      },
    );
  }

  Future<void> _downloadAndMergeHls(
    String m3u8Url,
    String savePath,
    Map<String, dynamic> task,
  ) async {
    String targetPlaylistUrl = m3u8Url;
    final List<HlsVariant> masterVariants = await _parseHlsVariants(m3u8Url);
    if (masterVariants.isNotEmpty) {
      targetPlaylistUrl = masterVariants.first.url;
    }

    final http.Response playlistResp = await http.get(
      Uri.parse(targetPlaylistUrl),
      headers: _requestHeaders(),
    );
    if (playlistResp.statusCode < 200 || playlistResp.statusCode >= 300) {
      throw Exception('Playlist HTTP ${playlistResp.statusCode}');
    }

    final Uri baseUri = Uri.parse(targetPlaylistUrl);
    final List<String> lines = const LineSplitter().convert(playlistResp.body);
    final List<String> segmentUrls = [];

    for (final String rawLine in lines) {
      final String line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      segmentUrls.add(baseUri.resolve(line).toString());
    }

    if (segmentUrls.isEmpty) {
      throw Exception('No video segments found in HLS playlist');
    }

    final File outFile = File(savePath);
    final IOSink sink = outFile.openWrite(mode: FileMode.writeOnly);

    try {
      for (int i = 0; i < segmentUrls.length; i++) {
        final http.Response segResp = await http.get(
          Uri.parse(segmentUrls[i]),
          headers: _requestHeaders(),
        );
        if (segResp.statusCode >= 200 && segResp.statusCode < 300) {
          sink.add(segResp.bodyBytes);
        } else {
          throw Exception('Segment ${i + 1} HTTP ${segResp.statusCode}');
        }

        final double progress = (i + 1) / segmentUrls.length;
        task['progress'] = progress;
        task['status'] =
            '${(progress * 100).toStringAsFixed(0)}% (${i + 1}/${segmentUrls.length})';
        _notifyTasksChanged();
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  void _openDownloadsPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) {
          return Scaffold(
            backgroundColor: _bgColor,
            appBar: AppBar(
              title: const Text('Downloads'),
              actions: [
                if (_downloadTasks.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.delete_sweep_outlined),
                    tooltip: 'Clear finished',
                    onPressed: () {
                      _downloadTasks.removeWhere(
                        (Map<String, dynamic> t) =>
                            t['done'] == true || t['error'] == true,
                      );
                      _notifyTasksChanged();
                    },
                  ),
              ],
            ),
            body: ValueListenableBuilder<int>(
              valueListenable: _tasksNotifier,
              builder: (BuildContext context, int _, Widget? _) {
                if (_downloadTasks.isEmpty) {
                  return const Center(
                    child: Text(
                      'No downloads yet.',
                      style: TextStyle(color: Colors.white60, fontSize: 16),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _downloadTasks.length,
                  itemBuilder: (BuildContext context, int index) {
                    final Map<String, dynamic> task = _downloadTasks[index];
                    final bool done = task['done'] == true;
                    final bool error = task['error'] == true;
                    final bool queued = task['queued'] == true;
                    final double progress =
                        (task['progress'] as num?)?.toDouble() ?? 0.0;
                    final String status = task['status']?.toString() ?? '';
                    final String name = task['name']?.toString() ?? 'video';
                    final String path = task['path']?.toString() ?? '';

                    IconData statusIcon = Icons.downloading_rounded;
                    Color iconColor = _progressBlue;
                    if (done) {
                      statusIcon = Icons.check_circle_rounded;
                      iconColor = Colors.greenAccent;
                    } else if (error) {
                      statusIcon = Icons.error_rounded;
                      iconColor = _accentRed;
                    } else if (queued) {
                      statusIcon = Icons.schedule_rounded;
                      iconColor = Colors.amberAccent;
                    }

                    return Card(
                      color: _cardColor,
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(statusIcon, color: iconColor),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                if (done && path.isNotEmpty)
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _accentRed,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                    ),
                                    onPressed: () => OpenFilex.open(path),
                                    child: const Text('OPEN'),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: error ? 1.0 : progress,
                                minHeight: 6,
                                backgroundColor: _bgColor,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  error
                                      ? _accentRed
                                      : (done
                                          ? Colors.greenAccent
                                          : _progressBlue),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              status,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          );
        },
      ),
    );
  }

  void _openSettingsPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) {
          return StatefulBuilder(
            builder: (BuildContext context, StateSetter setLocalState) {
              return Scaffold(
                backgroundColor: _bgColor,
                appBar: AppBar(title: const Text('Settings')),
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      color: _cardColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Max Parallel Downloads',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Choose how many videos can download simultaneously.',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.white60,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              children: List<Widget>.generate(5, (int i) {
                                final int count = i + 1;
                                final bool selected =
                                    _maxParallelDownloads == count;
                                return ChoiceChip(
                                  label: Text('$count'),
                                  selected: selected,
                                  selectedColor: _accentRed,
                                  backgroundColor: _bgColor,
                                  labelStyle: TextStyle(
                                    color: selected
                                        ? Colors.white
                                        : Colors.white70,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  onSelected: (_) {
                                    setState(() {
                                      _maxParallelDownloads = count;
                                    });
                                    setLocalState(() {});
                                    _processDownloadQueue();
                                  },
                                );
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      color: _cardColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: SwitchListTile(
                        title: const Text(
                          'Auto-start download on tap',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Immediately download best available quality without showing a picker.',
                          style: TextStyle(color: Colors.white60, fontSize: 13),
                        ),
                        activeThumbColor: _accentRed,
                        value: _autoStartDownload,
                        onChanged: (bool val) {
                          setState(() {
                            _autoStartDownload = val;
                          });
                          setLocalState(() {});
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildQuickSitesGrid() {
    return Container(
      color: _bgColor,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Quick Sites',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Tap any site to browse and auto-detect downloadable videos.',
            style: TextStyle(fontSize: 13, color: Colors.white60),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: GridView.count(
              crossAxisCount: 3,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 0.92,
              children: _quickSites.map((QuickSite site) {
                return InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _loadUrl(site.url),
                  child: Container(
                    decoration: BoxDecoration(
                      color: _cardColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: site.color.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(site.icon, color: site.color, size: 28),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          site.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) async {
        if (didPop) return;
        if (!_showHome && _webViewController != null) {
          final bool canGoBack = await _webViewController!.canGoBack();
          if (canGoBack) {
            await _webViewController!.goBack();
            return;
          }
          setState(() {
            _showHome = true;
            _detectedVideos.clear();
          });
        }
      },
      child: Scaffold(
        backgroundColor: _bgColor,
        appBar: AppBar(
          titleSpacing: 8,
          leading: IconButton(
            icon: const Icon(Icons.home_outlined),
            tooltip: 'Quick Sites',
            onPressed: () {
              setState(() {
                _showHome = true;
              });
            },
          ),
          title: Container(
            height: 40,
            decoration: BoxDecoration(
              color: _cardColor,
              borderRadius: BorderRadius.circular(24),
            ),
            child: TextField(
              controller: _urlController,
              focusNode: _urlFocusNode,
              textInputAction: TextInputAction.go,
              style: const TextStyle(fontSize: 14, color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Search or enter URL...',
                hintStyle: const TextStyle(color: Colors.white54),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.refresh, size: 20),
                  onPressed: () {
                    if (!_showHome && _webViewController != null) {
                      _webViewController!.reload();
                    } else if (_urlController.text.isNotEmpty) {
                      _loadUrl(_urlController.text);
                    }
                  },
                ),
              ),
              onSubmitted: _loadUrl,
            ),
          ),
          actions: [
            Stack(
              alignment: Alignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.download_for_offline_outlined),
                  tooltip: 'Downloads',
                  onPressed: _openDownloadsPage,
                ),
                if (_isDownloading)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(
                        color: _accentRed,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              tooltip: 'Settings',
              onPressed: _openSettingsPage,
            ),
          ],
          bottom: (!_showHome && _pageProgress > 0 && _pageProgress < 100)
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(3),
                  child: LinearProgressIndicator(
                    value: _pageProgress / 100.0,
                    minHeight: 3,
                    backgroundColor: _bgColor,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      _progressBlue,
                    ),
                  ),
                )
              : null,
        ),
        body: _showHome
            ? _buildQuickSitesGrid()
            : InAppWebView(
                initialUrlRequest: URLRequest(
                  url: WebUri(
                    _currentUrl.isNotEmpty
                        ? _currentUrl
                        : 'https://www.google.com/',
                  ),
                ),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  mediaPlaybackRequiresUserGesture: false,
                  useOnLoadResource: true,
                  userAgent: _mobileUserAgent,
                ),
                onWebViewCreated: (InAppWebViewController controller) {
                  _webViewController = controller;
                },
                onLoadStart: (InAppWebViewController controller, WebUri? url) {
                  final String urlStr = url?.toString() ?? '';
                  setState(() {
                    _currentUrl = urlStr;
                    _urlController.text = urlStr;
                    _detectedVideos.clear();
                  });
                },
                onProgressChanged:
                    (InAppWebViewController controller, int progress) {
                  setState(() {
                    _pageProgress = progress;
                  });
                },
                onLoadResource: (
                  InAppWebViewController controller,
                  LoadedResource resource,
                ) {
                  final String resUrl = resource.url?.toString() ?? '';
                  if (resUrl.isNotEmpty) {
                    _addDetectedVideo(resUrl);
                  }
                },
                onLoadStop:
                    (InAppWebViewController controller, WebUri? url) async {
                  final String urlStr = url?.toString() ?? '';
                  if (urlStr.isNotEmpty) {
                    _addDetectedVideo(urlStr);
                    setState(() {
                      _currentUrl = urlStr;
                      _urlController.text = urlStr;
                    });
                  }
                  await _scanPageForVideos(controller);
                },
              ),
        floatingActionButton: FloatingActionButton(
          backgroundColor: _accentRed,
          foregroundColor: Colors.white,
          onPressed: _onFabPressed,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              const Icon(Icons.download_rounded, size: 28),
              if (_detectedVideos.isNotEmpty)
                Positioned(
                  right: -10,
                  top: -10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: _progressBlue,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _bgColor, width: 1.5),
                    ),
                    child: Text(
                      '${_detectedVideos.length}',
                      style: const TextStyle(
                        color: _bgColor,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
