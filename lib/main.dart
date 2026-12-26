import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const navy = Color(0xFF08051F);
const panel = Color(0xFF15102F);
const purple = Color(0xFFB52CFF);
const cyan = Color(0xFF13D8F5);

void main() => runApp(const SalargetApp());

class SalargetApp extends StatelessWidget {
  const SalargetApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Salarget',
        theme: ThemeData.dark().copyWith(
          scaffoldBackgroundColor: navy,
          colorScheme:
              const ColorScheme.dark(primary: cyan, secondary: purple),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: panel,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide.none,
            ),
            hintStyle: const TextStyle(color: Colors.white38),
          ),
        ),
        home: const HomePage(),
      );
}

class DownloadItem {
  final String name;
  final String path;
  final String url;
  final DateTime date;

  DownloadItem(this.name, this.path, this.url, this.date);

  Map<String, dynamic> toJson() => {
        'name': name,
        'path': path,
        'url': url,
        'date': date.toIso8601String(),
      };

  factory DownloadItem.fromJson(Map<String, dynamic> j) => DownloadItem(
        j['name'],
        j['path'],
        j['url'],
        DateTime.parse(j['date']),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with WidgetsBindingObserver {
  final input = TextEditingController();
  final dio = Dio();

  double progress = 0;
  bool downloading = false;

  String status =
      'Paste a supported video or file link to get started.';

  List<DownloadItem> history = [];

  int tab = 0;

  String? activePath;
  CancelToken? cancelToken;
  String? lastClipboardValue;

  bool autoDetect = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadHistory();
    _checkClipboard();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    input.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboard();
    }
  }

  Future<void> _loadHistory() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getStringList('history') ?? [];

    if (mounted) {
      setState(() {
        history = raw
            .map((e) => DownloadItem.fromJson(jsonDecode(e)))
            .toList();
      });
    }
  }

  Future<void> _saveHistory() async {
    final p = await SharedPreferences.getInstance();

    await p.setStringList(
      'history',
      history.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }

  Future<void> _checkClipboard() async {
    if (!autoDetect) return;

    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final value = data?.text?.trim() ?? '';

      if (value.startsWith('http') &&
          _looksLikeUrl(value) &&
          mounted &&
          value != lastClipboardValue &&
          input.text.trim().isEmpty) {
        lastClipboardValue = value;

        setState(() {
          input.text = value;
        });

        _message('Link detected from clipboard');
      }
    } catch (_) {}
  }

  bool _looksLikeUrl(String s) {
    final u = Uri.tryParse(s);

    return u != null &&
        (u.scheme == 'http' || u.scheme == 'https') &&
        u.host.contains('.');
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);

    if (d?.text != null) {
      setState(() {
        input.text = d!.text!.trim();
      });
    }
  }

  String _fileNameFrom(String url, [String? disposition]) {
    var n = '';

    final match = RegExp(
      r"""filename\*?=(?:UTF-8'')?"?([^;"]+)""",
      caseSensitive: false,
    ).firstMatch(disposition ?? '');

    if (match != null) {
      n = Uri.decodeComponent(match.group(1)!.trim());
    }

    if (n.isEmpty) {
      final uri = Uri.parse(url);

      n = uri.pathSegments.isNotEmpty
          ? uri.pathSegments.last
          : 'salarget_download';
    }

    n = n.replaceAll(
      RegExp(r'[^a-zA-Z0-9._-]'),
      '_',
    );

    if (n.isEmpty) n = 'salarget_download';

    if (!n.contains('.')) n += '.mp4';

    return n;
  }

  Future<String> _uniquePath(String dir, String name) async {
    var candidate = '$dir/$name';
    var i = 1;

    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';

    while (await File(candidate).exists()) {
      candidate = '$dir/$stem ($i)$ext';
      i++;
    }

    return candidate;
  }

  String _normalizePermittedUrl(String raw) {
    final uri = Uri.tryParse(raw);

    if (uri == null) return raw;

    if (uri.host.contains('drive.google.com')) {
      final m = RegExp(r'/file/d/([^/]+)').firstMatch(uri.path);

      final id = m?.group(1) ?? uri.queryParameters['id'];

      if (id != null && id.isNotEmpty) {
        return 'https://drive.google.com/uc?export=download&id=$id';
      }
    }

    return raw;
  }

  Future<void> _download() async {
    final entered = input.text.trim();

    if (!_looksLikeUrl(entered)) {
      _message('Please enter a valid http or https link.');
      return;
    }

    if (downloading) return;

    final url = _normalizePermittedUrl(entered);

    cancelToken = CancelToken();

    setState(() {
      downloading = true;
      progress = 0;
      status = 'Checking link…';
    });

    try {
      Response<dynamic> response;

      try {
        response = await dio.head(
          url,
          options: Options(
            followRedirects: true,
            validateStatus: (s) => s != null && s < 500,
            receiveTimeout: const Duration(seconds: 20),
          ),
        );

        if ((response.statusCode ?? 500) >= 400) {
          throw Exception('HEAD not supported');
        }
      } catch (_) {
        response = await dio.get(
          url,
          options: Options(
            followRedirects: true,
            validateStatus: (s) => s != null && s < 500,
            headers: {'Range': 'bytes=0-0'},
            responseType: ResponseType.stream,
            receiveTimeout: const Duration(seconds: 20),
          ),
        );
      }

      final type =
          (response.headers.value(Headers.contentTypeHeader) ?? '')
              .toLowerCase();

      final disposition =
          response.headers.value('content-disposition') ?? '';

      final likelyMedia =
          type.startsWith('video/') ||
          type.startsWith('audio/') ||
          type.startsWith('image/') ||
          type.startsWith('application/octet-stream') ||
          disposition.toLowerCase().contains('attachment');

      if (!likelyMedia) {
        throw Exception(
          'This is a webpage, not a direct downloadable file. '
          'Use the website’s official Download option, or paste a '
          'permitted direct media/file link.',
        );
      }

      final base = await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();

      final dir = Directory('${base.path}/Salarget');

      await dir.create(recursive: true);

      final name = _fileNameFrom(url, disposition);

      final path = await _uniquePath(dir.path, name);

      if (mounted) {
        setState(() {
          status = 'Downloading…';
        });
      }

      await dio.download(
        url,
        path,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (total > 0 && mounted) {
            setState(() {
              progress = received / total;
            });
          }
        },
        options: Options(
          followRedirects: true,
          receiveTimeout: const Duration(minutes: 10),
        ),
      );

      final item = DownloadItem(
        path.split('/').last,
        path,
        entered,
        DateTime.now(),
      );

      history.insert(0, item);

      await _saveHistory();

      if (mounted) {
        setState(() {
          status = 'Download completed';
          activePath = path;
          tab = 1;
        });
      }
    } on DioException catch (e) {
      final message = CancelToken.isCancel(e)
          ? 'Download cancelled'
          : (e.message ?? 'Network error');

      if (mounted) {
        setState(() {
          status = 'Unable to download: $message';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          status =
              'Unable to download: ${e.toString().replaceFirst('Exception: ', '')}';
        });
      }
    } finally {
      cancelToken = null;

      if (mounted) {
        setState(() {
          downloading = false;
        });
      }
    }
  }

  Future<void> _cancelDownload() async {
    cancelToken?.cancel('User cancelled');
  }

  void _message(String s) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(s),
        backgroundColor: panel,
      ),
    );
  }

  Future<void> _openFile(DownloadItem item) async {
    final f = File(item.path);

    if (!await f.exists()) {
      _message('File is no longer available on this device.');
      return;
    }

    await OpenFilex.open(item.path);
  }

  Future<void> _shareFile(DownloadItem item) async {
    if (await File(item.path).exists()) {
      await Share.shareXFiles(
        [XFile(item.path)],
        text: 'Downloaded with Salarget',
      );
    } else {
      _message('File is no longer available on this device.');
    }
  }

  Future<void> _deleteItem(DownloadItem item) async {
    try {
      final f = File(item.path);

      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}

    history.remove(item);

    await _saveHistory();

    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: tab == 1
            ? _downloads()
            : tab == 2
                ? _settings()
                : _home(),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: panel,
        indicatorColor: cyan.withOpacity(.16),
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.download_rounded),
            label: 'Downloads',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget _home() => SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: Image.asset(
                    'assets/salarget_logo.png',
                    width: 54,
                    height: 54,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 12),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Salarget',
                      style: TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'SMART VIDEO DOWNLOADER',
                      style: TextStyle(
                        fontSize: 9,
                        letterSpacing: 2,
                        color: cyan,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                const Icon(
                  Icons.workspace_premium_rounded,
                  color: Color(0xFFFFD166),
                  size: 27,
                ),
              ],
            ),
            const SizedBox(height: 34),
            const Text(
              'Download anything.',
              style: TextStyle(
                fontSize: 29,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Fast, simple and organized.',
              style: TextStyle(
                color: Colors.white60,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 25),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    Color(0xFF28134A),
                    Color(0xFF102A50),
                  ],
                ),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: cyan.withOpacity(.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'VIDEO / FILE LINK',
                    style: TextStyle(
                      letterSpacing: 1.5,
                      fontSize: 11,
                      color: cyan,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: input,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      hintText: 'Paste your link here…',
                      suffixIcon: IconButton(
                        onPressed: _paste,
                        icon: const Icon(
                          Icons.content_paste_rounded,
                          color: cyan,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: FilledButton.icon(
                      onPressed: downloading ? null : _download,
                      icon: const Icon(Icons.download_rounded),
                      label: Text(
                        downloading ? 'Downloading…' : 'Download Now',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF13BFD9),
                        foregroundColor: navy,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                    ),
                  ),
                  if (downloading || progress > 0) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: progress == 0 ? null : progress,
                      color: cyan,
                      backgroundColor: Colors.white12,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            downloading
                                ? '${(progress * 100).toStringAsFixed(0)}%'
                                : 'Ready',
                            style: const TextStyle(color: cyan),
                          ),
                        ),
                        if (downloading)
                          TextButton(
                            onPressed: _cancelDownload,
                            child: const Text('Cancel'),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    status,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            const Text(
              'SUPPORTED SOURCES',
              style: TextStyle(
                letterSpacing: 1.4,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                'Facebook',
                'Instagram',
                'TikTok',
                'WhatsApp',
                'Threads',
                'Google Drive',
                'Direct Links',
                'Other Websites',
              ]
                  .map(
                    (source) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: panel,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Text(
                        source,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 20),
            const Text(
              'Smart clipboard detection checks for a copied link when you open or return to Salarget. Direct media links are supported; platform pages may require their official download feature.',
              style: TextStyle(
                color: Colors.white38,
                fontSize: 11,
                height: 1.5,
              ),
            ),
          ],
        ),
      );

  Widget _downloads() => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'My Downloads',
              style: TextStyle(
                fontSize: 27,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '${history.length} saved items',
              style: const TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 20),
            Expanded(
              child: history.isEmpty
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.download_for_offline_outlined,
                            size: 58,
                            color: Colors.white24,
                          ),
                          SizedBox(height: 12),
                          Text(
                            'No downloads yet',
                            style: TextStyle(color: Colors.white54),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: history.length,
                      separatorBuilder: (_, __) =>
                          const SizedBox(height: 10),
                      itemBuilder: (c, i) {
                        final x = history[i];

                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: panel,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.video_file_rounded,
                                color: cyan,
                                size: 30,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      x.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      DateFormat(
                                        'MMM d, yyyy • HH:mm',
                                      ).format(x.date),
                                      style: const TextStyle(
                                        color: Colors.white38,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () => _openFile(x),
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  color: cyan,
                                ),
                              ),
                              IconButton(
                                onPressed: () => _shareFile(x),
                                icon: const Icon(
                                  Icons.share_rounded,
                                  color: Colors.white70,
                                ),
                              ),
                              IconButton(
                                onPressed: () => _deleteItem(x),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      );

  Widget _settings() => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Settings',
              style: TextStyle(
                fontSize: 27,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 20),
            _settingTile(
              Icons.palette_outlined,
              'Appearance',
              'Premium dark theme',
            ),
            _settingTile(
              Icons.language_rounded,
              'Language',
              'English',
            ),
            _settingTile(
              Icons.folder_outlined,
              'Save location',
              'App storage / Salarget',
            ),
            _settingTile(
              Icons.info_outline,
              'About Salarget',
              'Version 1.0.0',
            ),
            SwitchListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14),
              activeColor: cyan,
              title: const Text('Smart clipboard detection'),
              subtitle: const Text(
                'Detect copied links when Salarget opens',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                ),
              ),
              value: autoDetect,
              onChanged: (v) => setState(() => autoDetect = v),
            ),
            const Spacer(),
            const Text(
              'Salarget supports downloads only when the source permits it. It does not bypass private access, DRM, logins or platform restrictions.',
              style: TextStyle(
                color: Colors.white38,
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ],
        ),
      );

  Widget _settingTile(IconData i, String t, String s) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          children: [
            Icon(i, color: cyan),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    s,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}
