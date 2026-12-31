import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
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

class VideoQualityOption {
  final String label;
  final String url;
  final bool isHls;
  final int height;
  final int bandwidth;
  final int durationSeconds;
  final double? sizeMb;

  const VideoQualityOption({
    required this.label,
    required this.url,
    required this.isHls,
    required this.height,
    required this.bandwidth,
    this.durationSeconds = 0,
    this.sizeMb,
  });
}

class DetectedVideoInfo {
  String title;
  String? thumbnailUrl;
  int durationSeconds;
  final List<VideoQualityOption> qualities;

  DetectedVideoInfo({
    required this.title,
    this.thumbnailUrl,
    this.durationSeconds = 0,
    required this.qualities,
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

  static const MethodChannel _storageChannel = MethodChannel(
    'com.example.webview_downloader/storage',
  );

  static const String _mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static const List<String> _adKeywords = [
    'ads',
    'preroll',
    'vast',
    'doubleclick',
    'googlesyndication',
    'promo',
    'banner',
    'tracker',
    'analytics',
    'popunder',
    'click',
    'trailer',
  ];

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

  String _pageTitle = 'Video';
  String? _pageThumbnailUrl;
  int _pageDurationSeconds = 0;

  final Set<String> _inspectedCandidateUrls = <String>{};
  final List<VideoQualityOption> _allRawQualities = <VideoQualityOption>[];
  final List<VideoQualityOption> _detectedQualities = <VideoQualityOption>[];
  final List<Map<String, dynamic>> _downloadTasks = <Map<String, dynamic>>[];

  int _maxParallelDownloads = 2;
  int _activeDownloads = 0;
  String _downloadDirectoryPath = '/storage/emulated/0/Download';

  bool get _isDownloading =>
      _activeDownloads > 0 ||
      _downloadTasks.any((Map<String, dynamic> task) => task['queued'] == true);

  @override
  void initState() {
    super.initState();
    _requestInitialPermissions();
  }

  Future<void> _requestInitialPermissions() async {
    if (!Platform.isAndroid) return;
    try {
      await _storageChannel.invokeMethod<bool>(
        'requestStoragePermission',
        <String, dynamic>{'openSettings': false},
      );
    } catch (_) {
      // Ignore if running in widget test or unsupported environment.
    }
  }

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

  void _resetDetectionForPage(String url) {
    _currentUrl = url;
    _pageTitle = 'Video';
    _pageThumbnailUrl = null;
    _pageDurationSeconds = 0;
    _inspectedCandidateUrls.clear();
    _allRawQualities.clear();
    _detectedQualities.clear();
  }

  void _loadUrl(String rawUrl) {
    final String target = _normalizeInputUrl(rawUrl);
    if (target.isEmpty) return;

    _urlFocusNode.unfocus();
    setState(() {
      _showHome = false;
      _urlController.text = target;
      _resetDetectionForPage(target);
    });

    if (_webViewController != null) {
      _webViewController!.loadUrl(
        urlRequest: URLRequest(url: WebUri(target)),
      );
    }
  }

  bool _isValidVideoUrl(String url) {
    final String lower = url.toLowerCase().trim();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return false;
    }

    for (final String kw in _adKeywords) {
      if (lower.contains(kw)) {
        return false;
      }
    }

    final Uri? parsed = Uri.tryParse(lower);
    final String path = parsed?.path ?? lower;

    if (path.endsWith('.ts') && !lower.contains('.m3u8')) {
      return false;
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
      '.vtt',
      '.srt',
    ];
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

  Map<String, String> _requestHeaders() {
    return <String, String>{
      'User-Agent': _mobileUserAgent,
      if (_currentUrl.isNotEmpty) 'Referer': _currentUrl,
    };
  }

  Future<void> _scanPageForVideos(InAppWebViewController controller) async {
    const String js = r'''
      (function() {
        var found = new Set();
        var title = '';
        var thumb = '';
        var duration = 0;
        try {
          var ogTitle = document.querySelector('meta[property="og:title"]');
          var h1 = document.querySelector('h1');
          title = (ogTitle && ogTitle.content) ? ogTitle.content : (h1 && h1.innerText ? h1.innerText : document.title || '');

          var ogImg = document.querySelector('meta[property="og:image"]');
          var twImg = document.querySelector('meta[name="twitter:image"]');
          thumb = (ogImg && ogImg.content) ? ogImg.content : (twImg && twImg.content ? twImg.content : '');

          var ogDur = document.querySelector('meta[property="video:duration"]');
          if (ogDur && ogDur.content) {
            duration = parseInt(ogDur.content, 10) || 0;
          }

          var ogVid = document.querySelector('meta[property="og:video"], meta[property="og:video:url"], meta[property="og:video:secure_url"]');
          if (ogVid && ogVid.content) found.add(ogVid.content);

          var videos = document.querySelectorAll('video');
          videos.forEach(function(v) {
            if (v.src) found.add(v.src);
            if (v.currentSrc) found.add(v.currentSrc);
            if (!thumb && v.poster) thumb = v.poster;
            if (!duration && v.duration && isFinite(v.duration)) {
              duration = Math.round(v.duration);
            }
          });

          var sources = document.querySelectorAll('video source, source');
          sources.forEach(function(s) {
            if (s.src) found.add(s.src);
          });

          // Inspect JS video metadata objects (flashvars, mediaDefinitions, sources, initials)
          function scanObjectForMedia(obj, depth) {
            if (!obj || typeof obj !== 'object' || depth > 4) return;
            try {
              if (Array.isArray(obj)) {
                for (var i = 0; i < obj.length; i++) {
                  scanObjectForMedia(obj[i], depth + 1);
                }
                return;
              }
              if (typeof obj.videoUrl === 'string') found.add(obj.videoUrl);
              if (typeof obj.url === 'string' && (obj.url.indexOf('.mp4') !== -1 || obj.url.indexOf('.m3u8') !== -1)) found.add(obj.url);
              if (typeof obj.src === 'string' && (obj.src.indexOf('.mp4') !== -1 || obj.src.indexOf('.m3u8') !== -1)) found.add(obj.src);
              if (!title && typeof obj.video_title === 'string') title = obj.video_title;
              if (!thumb && typeof obj.image_url === 'string') thumb = obj.image_url;
              if (!duration && obj.video_duration) duration = parseInt(obj.video_duration, 10) || duration;
              if (!duration && obj.duration) duration = parseInt(obj.duration, 10) || duration;
              if (obj.mediaDefinitions) scanObjectForMedia(obj.mediaDefinitions, depth + 1);
              if (obj.sources) scanObjectForMedia(obj.sources, depth + 1);
              if (obj.qualityItems) scanObjectForMedia(obj.qualityItems, depth + 1);
            } catch (e) {}
          }

          for (var key in window) {
            try {
              if (key.indexOf('flashvars') === 0 || key === 'initials' || key === 'xplayerSettings' || key === 'playerObjList') {
                scanObjectForMedia(window[key], 0);
              }
            } catch (e) {}
          }

          var ldScripts = document.querySelectorAll('script[type="application/ld+json"]');
          ldScripts.forEach(function(sc) {
            try {
              var obj = JSON.parse(sc.innerText);
              var list = Array.isArray(obj) ? obj : [obj];
              list.forEach(function(item) {
                if (item && item.contentUrl) found.add(item.contentUrl);
                if (item && !thumb && item.thumbnailUrl) {
                  thumb = Array.isArray(item.thumbnailUrl) ? item.thumbnailUrl[0] : item.thumbnailUrl;
                }
                if (item && !title && item.name) title = item.name;
              });
            } catch (e) {}
          });

          var html = document.documentElement ? document.documentElement.innerHTML : '';
          var regex = /https?:\\?\/\\?\/[^"'\s<>\\]+?\.(?:mp4|m3u8)(?:\?[^"'\s<>\\]*)?/gi;
          var matches = html.match(regex);
          if (matches) {
            matches.forEach(function(m) {
              found.add(m.replace(/\\\//g, '/'));
            });
          }
        } catch (e) {}
        return JSON.stringify({
          title: (title || '').trim(),
          thumb: (thumb || '').trim(),
          duration: duration || 0,
          urls: Array.from(found)
        });
      })();
    ''';

    try {
      final dynamic result = await controller.evaluateJavascript(source: js);
      if (result == null) return;
      final String rawString = result.toString();
      if (rawString.isEmpty || rawString == 'null') return;
      final dynamic decoded = jsonDecode(rawString);
      if (decoded is! Map) return;

      final String extractedTitle = (decoded['title'] ?? '').toString().trim();
      final String extractedThumb = (decoded['thumb'] ?? '').toString().trim();
      final int extractedDur =
          int.tryParse((decoded['duration'] ?? 0).toString()) ?? 0;

      if (mounted) {
        setState(() {
          if (extractedTitle.isNotEmpty) {
            _pageTitle = extractedTitle;
          }
          if (extractedThumb.startsWith('http')) {
            _pageThumbnailUrl = extractedThumb;
          }
          if (extractedDur > _pageDurationSeconds) {
            _pageDurationSeconds = extractedDur;
          }
        });
      }

      final dynamic urls = decoded['urls'];
      if (urls is List) {
        for (final dynamic item in urls) {
          if (item is String) {
            unawaited(_inspectAndAddCandidate(item));
          }
        }
      }
    } catch (_) {
      // Ignore JS evaluation errors on restricted frames.
    }
  }

  Future<void> _inspectAndAddCandidate(String rawUrl) async {
    final String url = rawUrl.trim().replaceAll(r'\/', '/');
    if (!_isValidVideoUrl(url)) return;
    if (_inspectedCandidateUrls.contains(url)) return;
    _inspectedCandidateUrls.add(url);

    final String lower = url.toLowerCase();
    if (lower.contains('.m3u8')) {
      await _inspectHlsPlaylist(url);
    } else if (lower.contains('.mp4')) {
      await _inspectMp4Url(url);
    }
  }

  Future<int> _fetchHlsDurationSeconds(String mediaPlaylistUrl) async {
    try {
      final http.Response resp = await http
          .get(Uri.parse(mediaPlaylistUrl), headers: _requestHeaders())
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return 0;

      double total = 0.0;
      for (final String line in const LineSplitter().convert(resp.body)) {
        final String trimmed = line.trim();
        if (trimmed.startsWith('#EXTINF:')) {
          final String durPart =
              trimmed.substring(8).split(',').first.trim();
          total += double.tryParse(durPart) ?? 0.0;
        }
      }
      return total.round();
    } catch (_) {
      return 0;
    }
  }

  Future<void> _inspectHlsPlaylist(String playlistUrl) async {
    try {
      final http.Response response = await http
          .get(Uri.parse(playlistUrl), headers: _requestHeaders())
          .timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) return;

      final List<String> lines = const LineSplitter().convert(response.body);
      final Uri baseUri = Uri.parse(playlistUrl);
      final List<VideoQualityOption> parsedVariants = <VideoQualityOption>[];

      bool isMaster = false;
      for (int i = 0; i < lines.length; i++) {
        final String line = lines[i].trim();
        if (line.startsWith('#EXT-X-STREAM-INF:')) {
          isMaster = true;
          int bandwidth = 0;
          int height = 0;

          final Match? bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
          if (bwMatch != null) {
            bandwidth = int.tryParse(bwMatch.group(1) ?? '0') ?? 0;
          }

          final Match? resMatch =
              RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
          if (resMatch != null) {
            height = int.tryParse(resMatch.group(2) ?? '0') ?? 0;
          }

          String? nextUrl;
          for (int j = i + 1; j < lines.length; j++) {
            final String candidate = lines[j].trim();
            if (candidate.isNotEmpty && !candidate.startsWith('#')) {
              nextUrl = baseUri.resolve(candidate).toString();
              break;
            }
          }

          if (nextUrl != null && _isValidVideoUrl(nextUrl)) {
            final String label = height > 0
                ? '${height}P'
                : _inferResolutionLabel(nextUrl, bandwidth);
            parsedVariants.add(
              VideoQualityOption(
                label: label,
                url: nextUrl,
                isHls: true,
                height: height > 0 ? height : _inferHeightFromLabel(label),
                bandwidth: bandwidth,
              ),
            );
          }
        }
      }

      if (isMaster && parsedVariants.isNotEmpty) {
        final int durationSec =
            await _fetchHlsDurationSeconds(parsedVariants.first.url);
        if (durationSec > _pageDurationSeconds) {
          _pageDurationSeconds = durationSec;
        }

        final int effectiveDuration =
            durationSec > 0 ? durationSec : _pageDurationSeconds;

        final List<VideoQualityOption> sizedVariants = parsedVariants.map((v) {
          double? sizeMb;
          if (v.bandwidth > 0 && effectiveDuration > 0) {
            sizeMb = (v.bandwidth * effectiveDuration / 8) / (1024 * 1024);
          }
          return VideoQualityOption(
            label: v.label,
            url: v.url,
            isHls: true,
            height: v.height,
            bandwidth: v.bandwidth,
            durationSeconds: effectiveDuration,
            sizeMb: sizeMb,
          );
        }).toList();

        _mergeDetectedQualities(sizedVariants);
      } else {
        double total = 0.0;
        for (final String line in lines) {
          final String trimmed = line.trim();
          if (trimmed.startsWith('#EXTINF:')) {
            final String durPart =
                trimmed.substring(8).split(',').first.trim();
            total += double.tryParse(durPart) ?? 0.0;
          }
        }
        final int durationSec = total.round();
        if (durationSec > _pageDurationSeconds) {
          _pageDurationSeconds = durationSec;
        }

        final String label = _inferResolutionLabel(playlistUrl, 0);
        _mergeDetectedQualities(<VideoQualityOption>[
          VideoQualityOption(
            label: label,
            url: playlistUrl,
            isHls: true,
            height: _inferHeightFromLabel(label),
            bandwidth: 0,
            durationSeconds:
                durationSec > 0 ? durationSec : _pageDurationSeconds,
            sizeMb: null,
          ),
        ]);
      }
    } catch (_) {
      // Ignore unreachable playlists.
    }
  }

  Future<void> _inspectMp4Url(String mp4Url) async {
    try {
      final http.Response headResp = await http
          .head(Uri.parse(mp4Url), headers: _requestHeaders())
          .timeout(const Duration(seconds: 6));
      if (headResp.statusCode >= 400) return;

      final int contentLength =
          int.tryParse(headResp.headers['content-length'] ?? '0') ?? 0;

      final String label = _inferResolutionLabel(mp4Url, 0);
      final double? sizeMb =
          contentLength > 0 ? contentLength / (1024 * 1024) : null;

      _mergeDetectedQualities(<VideoQualityOption>[
        VideoQualityOption(
          label: label,
          url: mp4Url,
          isHls: false,
          height: _inferHeightFromLabel(label),
          bandwidth: 0,
          durationSeconds: _pageDurationSeconds,
          sizeMb: sizeMb,
        ),
      ]);
    } catch (_) {
      // Ignore failed HEAD requests.
    }
  }

  String _inferResolutionLabel(String url, int bandwidth) {
    final Match? m =
        RegExp(r'(\d{3,4})p', caseSensitive: false).firstMatch(url);
    if (m != null) {
      return '${m.group(1)}P';
    }
    if (bandwidth >= 4000000) return '1080P';
    if (bandwidth >= 2000000) return '720P';
    if (bandwidth >= 900000) return '480P';
    if (bandwidth >= 400000) return '360P';
    if (bandwidth > 0) return '240P';
    return 'HD';
  }

  int _inferHeightFromLabel(String label) {
    final Match? m = RegExp(r'(\d+)').firstMatch(label);
    return m != null ? (int.tryParse(m.group(1) ?? '0') ?? 0) : 720;
  }

  void _mergeDetectedQualities(List<VideoQualityOption> incoming) {
    if (!mounted) return;
    setState(() {
      for (final VideoQualityOption next in incoming) {
        final int idx = _allRawQualities.indexWhere((q) => q.url == next.url);
        if (idx == -1) {
          _allRawQualities.add(next);
        } else {
          _allRawQualities[idx] = next;
        }
      }

      // Filter out short clips (< 60s) or tiny files (< 3 MB) if longer/larger videos exist
      final bool hasMainVideo = _allRawQualities.any((VideoQualityOption q) {
        final bool longEnough = q.durationSeconds >= 60;
        final bool bigEnough = q.sizeMb != null && q.sizeMb! >= 3.0;
        return longEnough || bigEnough;
      });

      final List<VideoQualityOption> filtered = hasMainVideo
          ? _allRawQualities.where((VideoQualityOption q) {
              if (q.durationSeconds > 0 && q.durationSeconds < 60) {
                return false;
              }
              if (q.sizeMb != null && q.sizeMb! < 3.0) {
                return false;
              }
              return true;
            }).toList()
          : List<VideoQualityOption>.from(_allRawQualities);

      // Deduplicate by resolution label, keeping longest duration & largest MB
      final Map<String, VideoQualityOption> deduped =
          <String, VideoQualityOption>{};
      for (final VideoQualityOption q in filtered) {
        final VideoQualityOption? existing = deduped[q.label];
        if (existing == null) {
          deduped[q.label] = q;
        } else {
          final int durCmp = q.durationSeconds.compareTo(existing.durationSeconds);
          if (durCmp > 0) {
            deduped[q.label] = q;
          } else if (durCmp == 0) {
            final double nextSize = q.sizeMb ?? 0;
            final double existSize = existing.sizeMb ?? 0;
            if (nextSize > existSize ||
                (nextSize == existSize && q.bandwidth > existing.bandwidth)) {
              deduped[q.label] = q;
            }
          }
        }
      }

      // Sort longest duration & largest file size FIRST, then highest resolution
      final List<VideoQualityOption> sorted = deduped.values.toList()
        ..sort((VideoQualityOption a, VideoQualityOption b) {
          final int durCmp = b.durationSeconds.compareTo(a.durationSeconds);
          if (durCmp != 0) return durCmp;
          final int sizeCmp = (b.sizeMb ?? 0).compareTo(a.sizeMb ?? 0);
          if (sizeCmp != 0) return sizeCmp;
          final int hCmp = b.height.compareTo(a.height);
          if (hCmp != 0) return hCmp;
          return b.bandwidth.compareTo(a.bandwidth);
        });

      _detectedQualities
        ..clear()
        ..addAll(sorted);
    });
  }

  String _formatDuration(int totalSeconds) {
    if (totalSeconds <= 0) return '00:00';
    final int hours = totalSeconds ~/ 3600;
    final int minutes = (totalSeconds % 3600) ~/ 60;
    final int seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  Future<String> _getStorageSummaryText() async {
    try {
      final Map<dynamic, dynamic>? info =
          await _storageChannel.invokeMapMethod<dynamic, dynamic>(
        'getStorageInfo',
        <String, dynamic>{'path': _downloadDirectoryPath},
      );
      if (info == null) return 'Public Downloads';
      final int freeBytes = (info['freeBytes'] as num?)?.toInt() ?? 0;
      final int totalBytes = (info['totalBytes'] as num?)?.toInt() ?? 0;
      if (totalBytes <= 0) return 'Public Downloads';
      final double freeGb = freeBytes / (1024 * 1024 * 1024);
      final double totalGb = totalBytes / (1024 * 1024 * 1024);
      return '${freeGb.toStringAsFixed(1)}GB FREE / ${totalGb.toStringAsFixed(1)}GB';
    } catch (_) {
      return 'Public Downloads';
    }
  }

  String _sanitizeBaseName(String raw) {
    final String cleaned =
        raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (cleaned.isEmpty) {
      return 'video_${DateTime.now().millisecondsSinceEpoch}';
    }
    return cleaned.length > 80 ? cleaned.substring(0, 80) : cleaned;
  }

  Future<void> _showVidMateQualityPicker() async {
    if (_detectedQualities.isEmpty || !mounted) return;

    final String storageSummary = await _getStorageSummaryText();
    if (!mounted) return;

    String customBaseName = _sanitizeBaseName(_pageTitle);
    String currentFolder = _downloadDirectoryPath;
    int selectedIndex = 0;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header Row: Thumbnail + Duration badge | Title | Rename
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                width: 96,
                                height: 64,
                                color: const Color(0xFFE2E8F0),
                                child: _pageThumbnailUrl != null
                                    ? Image.network(
                                        _pageThumbnailUrl!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => const Icon(
                                          Icons.movie_rounded,
                                          color: Color(0xFF64748B),
                                          size: 30,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.movie_rounded,
                                        color: Color(0xFF64748B),
                                        size: 30,
                                      ),
                              ),
                            ),
                            if (_pageDurationSeconds > 0)
                              Positioned(
                                right: 4,
                                bottom: 4,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.78),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    _formatDuration(_pageDurationSeconds),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                customBaseName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF0F172A),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$customBaseName.mp4',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            final String? renamed = await _showRenameDialog(
                              sheetContext,
                              customBaseName,
                            );
                            if (renamed != null && renamed.trim().isNotEmpty) {
                              setSheetState(() {
                                customBaseName = _sanitizeBaseName(renamed);
                              });
                            }
                          },
                          child: const Text(
                            'Rename',
                            style: TextStyle(
                              color: Color(0xFF0284C7),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Divider(color: Color(0xFFE2E8F0), height: 1),
                    const SizedBox(height: 10),

                    // Storage Path Row
                    Row(
                      children: [
                        const Icon(
                          Icons.folder_outlined,
                          color: Color(0xFF475569),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentFolder,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF0F172A),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                storageSummary,
                                style: const TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            final String? updatedPath =
                                await _showChangeFolderDialog(
                              sheetContext,
                              currentFolder,
                            );
                            if (updatedPath != null &&
                                updatedPath.trim().isNotEmpty) {
                              setSheetState(() {
                                currentFolder = updatedPath.trim();
                                _downloadDirectoryPath = currentFolder;
                              });
                            }
                          },
                          child: const Text(
                            'Change',
                            style: TextStyle(
                              color: Color(0xFF0284C7),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Divider(color: Color(0xFFE2E8F0), height: 1),
                    const SizedBox(height: 12),

                    // Video Quality Section Header
                    const Row(
                      children: [
                        Icon(
                          Icons.videocam_rounded,
                          color: _accentRed,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Video',
                          style: TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Radio-button quality list
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 230),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _detectedQualities.length,
                        itemBuilder: (BuildContext context, int index) {
                          final VideoQualityOption q =
                              _detectedQualities[index];
                          final bool isSelected = selectedIndex == index;
                          final String sizeText = q.sizeMb != null
                              ? '${q.sizeMb!.toStringAsFixed(1)} MB'
                              : 'Auto size';
                          final int durSec = q.durationSeconds > 0
                              ? q.durationSeconds
                              : _pageDurationSeconds;
                          final String durText =
                              durSec > 0 ? _formatDuration(durSec) : '--:--';

                          return InkWell(
                            onTap: () {
                              setSheetState(() {
                                selectedIndex = index;
                              });
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                children: [
                                  Icon(
                                    isSelected
                                        ? Icons.radio_button_checked
                                        : Icons.radio_button_unchecked,
                                    color: isSelected
                                        ? _accentRed
                                        : const Color(0xFF94A3B8),
                                    size: 22,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      q.label,
                                      style: const TextStyle(
                                        color: Color(0xFF0F172A),
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFE2E8F0),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      durText,
                                      style: const TextStyle(
                                        color: Color(0xFF0F172A),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'mp4',
                                      style: TextStyle(
                                        color: Color(0xFF475569),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    sizeText,
                                    style: const TextStyle(
                                      color: Color(0xFF475569),
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Full-width pill-shaped red DOWNLOAD button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _accentRed,
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                          elevation: 0,
                        ),
                        onPressed: () {
                          final VideoQualityOption chosen =
                              _detectedQualities[selectedIndex];
                          Navigator.of(sheetContext).pop();
                          _enqueueDownload(
                            chosen,
                            fileName: '$customBaseName.mp4',
                            targetDirectory: currentFolder,
                          );
                        },
                        child: const Text(
                          'DOWNLOAD',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<String?> _showRenameDialog(
    BuildContext context,
    String initialName,
  ) async {
    final TextEditingController controller =
        TextEditingController(text: initialName);
    return showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: _cardColor,
          title: const Text('Rename Video'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Enter file name (without .mp4)',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _accentRed),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  Future<String?> _showChangeFolderDialog(
    BuildContext context,
    String initialFolder,
  ) async {
    final TextEditingController controller =
        TextEditingController(text: initialFolder);
    return showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: _cardColor,
          title: const Text('Download Folder'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: '/storage/emulated/0/Download',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _accentRed),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text),
              child: const Text('Use Folder'),
            ),
          ],
        );
      },
    );
  }

  void _enqueueDownload(
    VideoQualityOption option, {
    required String fileName,
    required String targetDirectory,
  }) {
    final String safeName =
        fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final Map<String, dynamic> task = <String, dynamic>{
      'url': option.url,
      'isHls': option.isHls,
      'quality': option.label,
      'name': safeName,
      'dir': targetDirectory,
      'path': '$targetDirectory/$safeName',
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
          content: Text('Queued: $safeName (${option.label})'),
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

      unawaited(_executeDownload(task));
    }
  }

  Future<String> _publishToPublicDownloads(
    File tempOrDirectFile,
    String targetDirPath,
    String fileName,
  ) async {
    if (!await tempOrDirectFile.exists() ||
        await tempOrDirectFile.length() == 0) {
      throw Exception('Downloaded file is empty');
    }

    final Directory targetDir = Directory(targetDirPath);
    try {
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      final String directPath = '${targetDir.path}/$fileName';
      if (tempOrDirectFile.path != directPath) {
        await tempOrDirectFile.copy(directPath);
        await tempOrDirectFile.delete();
      }
      final File finalFile = File(directPath);
      if (!await finalFile.exists() || await finalFile.length() == 0) {
        throw Exception('Final file verification failed');
      }
      await _triggerMediaScanner(directPath);
      return directPath;
    } catch (_) {
      // Scoped storage fallback via MediaStore.Downloads on Android 10+
      final String? mediaStorePath = await _storageChannel.invokeMethod<String>(
        'saveToMediaStoreDownloads',
        <String, dynamic>{
          'sourcePath': tempOrDirectFile.path,
          'fileName': fileName,
        },
      );
      if (await tempOrDirectFile.exists()) {
        await tempOrDirectFile.delete();
      }
      if (mediaStorePath == null || mediaStorePath.isEmpty) {
        throw Exception('Failed to save to public Downloads');
      }
      return mediaStorePath;
    }
  }

  Future<void> _triggerMediaScanner(String path) async {
    if (!Platform.isAndroid) return;
    try {
      await _storageChannel.invokeMethod<bool>(
        'scanFile',
        <String, dynamic>{'path': path},
      );
    } catch (_) {
      // Ignore scanner errors on non-Android platforms.
    }
  }

  Future<Map<String, String>> _buildDownloadHeaders(String targetUrl) async {
    final String referer = _currentUrl.isNotEmpty ? _currentUrl : targetUrl;
    final Uri? refUri = Uri.tryParse(referer);
    final Map<String, String> headers = <String, String>{
      'User-Agent': _mobileUserAgent,
      'Referer': referer,
      if (refUri != null && refUri.hasScheme && refUri.host.isNotEmpty)
        'Origin': '${refUri.scheme}://${refUri.host}',
      'Connection': 'keep-alive',
    };

    try {
      final CookieManager cookieManager = CookieManager.instance();
      final Map<String, String> cookieMap = <String, String>{};
      for (final String candidateUrl in <String>{
        if (_currentUrl.isNotEmpty) _currentUrl,
        targetUrl,
      }) {
        final List<Cookie> cookies = await cookieManager.getCookies(
          url: WebUri(candidateUrl),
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

  Future<void> _executeDownload(Map<String, dynamic> task) async {
    final String url = task['url'] as String;
    final bool isHls = task['isHls'] == true;
    final String fileName = task['name'] as String;
    final String targetDir = task['dir'] as String;

    final Directory tempRoot = await getTemporaryDirectory();
    final File stagedFile = File(
      '${tempRoot.path}/dl_${DateTime.now().millisecondsSinceEpoch}_$fileName',
    );

    try {
      final Map<String, String> headers = await _buildDownloadHeaders(url);

      if (isHls || url.toLowerCase().contains('.m3u8')) {
        await _downloadAndMergeHls(url, stagedFile, task, headers);
      } else {
        await _downloadDirectMp4(url, stagedFile, task, headers);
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
      _activeDownloads = (_activeDownloads - 1).clamp(0, 999);
      _notifyTasksChanged();
      _processDownloadQueue();
    }
  }

  Future<void> _downloadDirectMp4(
    String url,
    File outputFile,
    Map<String, dynamic> task,
    Map<String, String> headers,
  ) async {
    final Dio dio = Dio();
    await dio.download(
      url,
      outputFile.path,
      options: Options(
        headers: headers,
        followRedirects: true,
        maxRedirects: 5,
      ),
      onReceiveProgress: (int received, int total) {
        if (total > 0) {
          final double pct = (received / total).clamp(0.0, 1.0);
          task['progress'] = pct;
          task['status'] =
              '${(pct * 100).toStringAsFixed(1)}% (${(received / (1024 * 1024)).toStringAsFixed(1)} MB)';
        } else {
          final double mb = received / (1024 * 1024);
          task['status'] = '${mb.toStringAsFixed(1)} MB';
        }
        _notifyTasksChanged();
      },
    );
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

  Future<void> _downloadAndMergeHls(
    String m3u8Url,
    File outputFile,
    Map<String, dynamic> task,
    Map<String, String> headers,
  ) async {
    final http.Client client = http.Client();
    final Directory tempDir = await getTemporaryDirectory();
    final Directory chunkDir = Directory(
      '${tempDir.path}/hls_chunks_${DateTime.now().millisecondsSinceEpoch}',
    );

    try {
      final http.Response playlistResp = await client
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

      const int workerCount = 8;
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

          final String segUrl = segmentUrls[index];
          List<int>? bytes;

          for (int attempt = 0; attempt < 4; attempt++) {
            try {
              final http.Response segResp = await client
                  .get(Uri.parse(segUrl), headers: headers)
                  .timeout(const Duration(seconds: 15));
              if (segResp.statusCode >= 200 &&
                  segResp.statusCode < 300 &&
                  segResp.bodyBytes.isNotEmpty) {
                bytes = segResp.bodyBytes;
                break;
              }
            } catch (_) {
              // Retry on timeout or socket error.
            }
            if (attempt < 3) {
              await Future<void>.delayed(
                Duration(milliseconds: 350 * (attempt + 1)),
              );
            }
          }

          if (bytes != null) {
            final File segFile = File('${chunkDir.path}/seg_$index.ts');
            await segFile.writeAsBytes(bytes, flush: true);
            orderedFiles[index] = segFile;
            succeededCount++;
            totalBytes += bytes.length;
          }

          completedCount++;
          final double progress = (completedCount / segmentUrls.length) * 0.90;
          final String speed = _formatSpeed(totalBytes, stopwatch.elapsed);
          task['progress'] = progress;
          task['status'] =
              '${(progress * 100).toStringAsFixed(0)}% • $speed ($completedCount/${segmentUrls.length})';
          _notifyTasksChanged();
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

      task['progress'] = 0.92;
      task['status'] = 'Remuxing into playable MP4...';
      _notifyTasksChanged();

      final File mergedTsFile = File('${chunkDir.path}/merged.ts');
      final IOSink tsSink = mergedTsFile.openWrite(mode: FileMode.writeOnly);
      try {
        for (final File? segFile in orderedFiles) {
          if (segFile != null && await segFile.exists()) {
            tsSink.add(await segFile.readAsBytes());
          }
        }
        await tsSink.flush();
      } finally {
        await tsSink.close();
      }

      final String primaryCmd =
          '-y -i "${mergedTsFile.path}" -c copy -bsf:a aac_adtstoasc -movflags +faststart "${outputFile.path}"';
      var session = await FFmpegKit.execute(primaryCmd);
      var returnCode = await session.getReturnCode();

      if (!ReturnCode.isSuccess(returnCode)) {
        final String fallbackCmd =
            '-y -i "${mergedTsFile.path}" -c copy -movflags +faststart "${outputFile.path}"';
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

      if (await chunkDir.exists()) {
        await chunkDir.delete(recursive: true);
      }
    } finally {
      client.close();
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
                    final String name = task['name']?.toString() ?? 'video.mp4';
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
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.white54,
                                  ),
                                  onPressed: () {
                                    _downloadTasks.removeAt(index);
                                    _notifyTasksChanged();
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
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
                              'Max Parallel Downloads (Queue)',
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
                      child: ListTile(
                        leading: const Icon(
                          Icons.folder_outlined,
                          color: _progressBlue,
                        ),
                        title: const Text(
                          'Default Download Path',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          _downloadDirectoryPath,
                          style: const TextStyle(color: Colors.white70),
                        ),
                        trailing: TextButton(
                          onPressed: () async {
                            final String? updated =
                                await _showChangeFolderDialog(
                              context,
                              _downloadDirectoryPath,
                            );
                            if (updated != null &&
                                updated.trim().isNotEmpty) {
                              setState(() {
                                _downloadDirectoryPath = updated.trim();
                              });
                              setLocalState(() {});
                            }
                          },
                          child: const Text('Change'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      color: _cardColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: ListTile(
                        leading: const Icon(
                          Icons.verified_user_outlined,
                          color: Colors.greenAccent,
                        ),
                        title: const Text(
                          'Storage Access Permission',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Grant direct access to public Downloads on Android 11+.',
                          style: TextStyle(color: Colors.white60, fontSize: 12),
                        ),
                        trailing: TextButton(
                          onPressed: () async {
                            await _storageChannel.invokeMethod<bool>(
                              'requestStoragePermission',
                              <String, dynamic>{'openSettings': true},
                            );
                          },
                          child: const Text('Grant'),
                        ),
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
    final bool showVideoFab = !_showHome && _detectedQualities.isNotEmpty;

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
            _resetDetectionForPage('');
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
                _resetDetectionForPage('');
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
                    _urlController.text = urlStr;
                    _resetDetectionForPage(urlStr);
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
                    unawaited(_inspectAndAddCandidate(resUrl));
                  }
                },
                onLoadStop:
                    (InAppWebViewController controller, WebUri? url) async {
                  final String urlStr = url?.toString() ?? '';
                  if (urlStr.isNotEmpty) {
                    setState(() {
                      _currentUrl = urlStr;
                      _urlController.text = urlStr;
                    });
                    unawaited(_inspectAndAddCandidate(urlStr));
                  }
                  await _scanPageForVideos(controller);
                },
              ),
        floatingActionButton: showVideoFab
            ? FloatingActionButton(
                backgroundColor: _accentRed,
                foregroundColor: Colors.white,
                onPressed: _showVidMateQualityPicker,
                child: const Icon(Icons.download_rounded, size: 28),
              )
            : null,
      ),
    );
  }
}
