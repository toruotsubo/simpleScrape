import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:html/parser.dart' as parser;
import 'package:html/dom.dart' as dom;
import 'package:path/path.dart' as p;

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Web HTML Simplifier',
      theme: ThemeData(primarySwatch: Colors.blue, useMaterial3: true),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _urlController = TextEditingController(text: 'https://example.com');
  String? _selectedDirectory;
  bool _isCrawling = false;
  bool _saveImagesLocally = true;
  String _statusMessage = '設定を完了して開始してください。';

  final Set<String> _visitedUrls = {};
  final List<String> _failedImages = [];
  late String _baseDomain;

  // 1. 保存先フォルダを選択するダイアログ
  Future<void> _pickDirectory() async {
    try {
      String? selectedPath = await FilePicker.platform.getDirectoryPath();
      if (selectedPath != null) {
        setState(() {
          _selectedDirectory = selectedPath;
          _statusMessage = '保存先を選択しました。';
        });
      } else {
        setState(() => _statusMessage = 'フォルダ選択がキャンセルされました。');
      }
    } catch (e) {
      setState(() {
        _statusMessage = 'エラー: フォルダ選択ダイアログを開けませんでした。\n'
            '理由: $e\n\n'
            '※Webブラウザ（Chrome/Edge等）で実行していませんか？デスクトップ版(Windows等)で実行してください。';
      });
    }
  }

  // 2. HTMLをシンプル化するクレンジング処理
  String _simplifyHtml(dom.Document document) {
    // コメントの削除
    _removeComments(document);

    // pictureタグを処理（直下のimgタグを残してpicture自体は削除）
    var pictureElements = document.getElementsByTagName('picture');
    for (var i = pictureElements.length - 1; i >= 0; i--) {
      var picture = pictureElements[i];
      var imgElements = picture.children.where((child) => child.localName == 'img').toList();
      var parent = picture.parent;
      if (parent != null) {
        var index = parent.nodes.indexOf(picture);
        if (index != -1) {
          for (var img in imgElements) {
            parent.nodes.insert(index, img);
            index++;
          }
        }
      }
      picture.remove();
    }

    // 削除対象の不要タグ一覧
    List<String> ignoredTags = [
      'script', 'style', 'iframe', 'noscript', 'svg', 'video', 'audio', 'header', 'footer', 'nav', 'meta', 'link'
    ];

    // 不要タグの完全削除
    for (var tagName in ignoredTags) {
      var elements = document.getElementsByTagName(tagName);
      for (var i = elements.length - 1; i >= 0; i--) {
        elements[i].remove();
      }
    }

    // <meta charset="UTF-8"> を head の最初に追加
    var head = document.head;
    if (head == null) {
      head = dom.Element.tag('head');
      document.nodes.insert(0, head);
    }
    var metaCharset = dom.Element.tag('meta')..attributes['charset'] = 'UTF-8';
    head.nodes.insert(0, metaCharset);

    // すべての要素の属性（classやstyleなど）を削除、hrefだけ残す
    var allElements = document.querySelectorAll('*');
    for (var element in allElements) {
      // charset属性を持つmetaタグ（自分が追加したもの）は保護する
      if (element.localName == 'meta' && element.attributes.containsKey('charset')) {
        continue;
      }

      String? href = element.attributes['href'];
      String? src = element.attributes['src'];
      element.attributes.clear();
      if (href != null) {
        element.attributes['href'] = href;
      }
      if (src != null) {
        element.attributes['src'] = src;
      }
    }

    // 空のdiv要素を削除
    if (document.documentElement != null) {
      _removeEmptyDivs(document.documentElement!);
    }

    // 空白行の削除
    String cleanHtml = document.outerHtml;
    cleanHtml = cleanHtml
        .split('\n')
        .map((line) => line.trimRight())
        .where((line) => line.trim().isNotEmpty)
        .join('\n');

    return cleanHtml;
  }

  // 再帰的に空のdiv要素を削除する
  void _removeEmptyDivs(dom.Element element) {
    for (var i = element.children.length - 1; i >= 0; i--) {
      _removeEmptyDivs(element.children[i]);
    }

    if (element.localName == 'div') {
      if (element.children.isEmpty && element.text.trim().isEmpty) {
        element.remove();
      }
    }
  }

  // 再帰的にコメントノードを削除する
  void _removeComments(dom.Node node) {
    for (var i = node.nodes.length - 1; i >= 0; i--) {
      var child = node.nodes[i];
      if (child.nodeType == dom.Node.COMMENT_NODE) {
        child.remove();
      } else {
        _removeComments(child);
      }
    }
  }

  // 3. 安全なファイル名を生成
  String _generateFilePath(String url, {bool isHtml = true}) {
    Uri uri = Uri.parse(url);
    String path = uri.path;

    if (isHtml) {
      if (path.isEmpty || path.endsWith('/')) {
        path += 'index.html';
      } else if (!path.endsWith('.html') && !path.endsWith('.htm')) {
        path += '.html';
      }
    } else {
      if (path.isEmpty || path.endsWith('/')) {
        path += 'image.png';
      }
    }

    // OSのファイル名禁止文字を置換
    path = path.replaceAll(RegExp(r'[\\:*?"<>|]'), '_');
    // ホスト名とパスを結合。pathは常に / で始まるので、直後の文字から結合
    return p.join(_selectedDirectory!, uri.host, path.startsWith('/') ? path.substring(1) : path);
  }

  // 4. クロールの実行コアロジック
  Future<void> _startCrawl() async {
    String startUrl = _urlController.text.trim();
    if (startUrl.isEmpty || _selectedDirectory == null) {
      setState(() => _statusMessage = 'URLと保存先フォルダを入力してください。');
      return;
    }

    setState(() {
      _isCrawling = true;
      _statusMessage = 'クロールを開始します...';
      _visitedUrls.clear();
      _failedImages.clear();
    });

    try {
      Uri startUri = Uri.parse(startUrl);
      _baseDomain = startUri.host;
      List<String> queue = [startUrl];

      while (queue.isNotEmpty) {
        if (!_isCrawling) break; // 途中停止用

        String currentUrl = queue.removeAt(0);
        if (_visitedUrls.contains(currentUrl)) continue;

        setState(() => _statusMessage = '保存中: $currentUrl');

        // サーバー負荷軽減のためのウェイト（1秒）
        await Future.delayed(const Duration(seconds: 1));

        final response = await http.get(Uri.parse(currentUrl));
        if (response.statusCode == 200) {
          // 文字化け対策: http.Response.body は charset 指定がないと ISO-8859-1 と誤認されるため、
          // bodyBytes から明示的に UTF-8 としてデコードします。
          final responseBody = utf8.decode(response.bodyBytes, allowMalformed: true);
          _visitedUrls.add(currentUrl);

          var document = parser.parse(responseBody);
          String htmlSavePath = _generateFilePath(currentUrl, isHtml: true);

          // 5. 画像の処理とダウンロード
          var images = document.getElementsByTagName('img');
          for (var img in images) {
            String? src = img.attributes['src'];
            if (src != null) {
              try {
                // 相対パスを絶対URLへ解決
                Uri imageUri = Uri.parse(currentUrl).resolve(src);
                if (_saveImagesLocally) {
                  if ((imageUri.scheme == 'http' || imageUri.scheme == 'https') &&
                      imageUri.host == _baseDomain) {
                    String imageSavePath = _generateFilePath(imageUri.toString(), isHtml: false);

                    // 画像の取得と保存
                    final imgRes = await http.get(imageUri);
                    if (imgRes.statusCode == 200) {
                      final imgFile = File(imageSavePath);
                      await imgFile.parent.create(recursive: true);
                      await imgFile.writeAsBytes(imgRes.bodyBytes);

                      // HTML内のパスを相対パスに書き換え
                      String relativeSrc = p.relative(imageSavePath, from: p.dirname(htmlSavePath));
                      img.attributes['src'] = relativeSrc.replaceAll('\\', '/');
                    } else {
                      _failedImages.add('$src (Status: ${imgRes.statusCode})');
                    }
                  }
                } else {
                  // 保存しない場合は、絶対URLに書き換え
                  img.attributes['src'] = imageUri.toString();
                }
              } catch (e) {
                _failedImages.add('$src (Error: $e)');
                print('画像保存エラー: $e');
              }
            }
          }

          // 6. リンクの抽出 (HTMLシンプル化の前に実行)
          var anchorTags = document.getElementsByTagName('a');
          for (var anchor in anchorTags) {
            String? href = anchor.attributes['href'];
            if (href != null) {
              // 相対パスを絶対パスへ解決
              Uri resolvedUri = Uri.parse(currentUrl).resolve(href);
              String resolvedUrl = resolvedUri.toString().split('#')[0]; // フラグメント除去

              if (resolvedUri.host == _baseDomain &&
                  (resolvedUri.scheme == 'http' || resolvedUri.scheme == 'https')) {
                if (!_visitedUrls.contains(resolvedUrl) && !queue.contains(resolvedUrl)) {
                  queue.add(resolvedUrl);
                }
              }
            }
          }

          // 7. HTMLシンプル化と保存
          String cleanHtml = _simplifyHtml(document);
          final file = File(htmlSavePath);
          await file.parent.create(recursive: true);
          await file.writeAsString(cleanHtml);
        }
      }
      setState(() {
        _isCrawling = false;
        String summary = 'すべてのページの保存が完了しました。（計 ${_visitedUrls.length} ページ）';
        if (_failedImages.isNotEmpty) {
          summary += '\n\n【画像ダウンロード失敗: ${_failedImages.length}件】\n' + _failedImages.join('\n');
        }
        _statusMessage = summary;
      });
    } catch (e) {
      setState(() {
        _isCrawling = false;
        _statusMessage = 'エラーが発生しました: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Web HTML シンプル一括保存')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // URL 入力欄
            TextField(
              controller: _urlController,
              decoration: const InputDecoration(
                labelText: '対象のトップURL',
                border: OutlineInputBorder(),
                hintText: 'https://example.com',
              ),
              enabled: !_isCrawling,
            ),
            const SizedBox(height: 16),

            // フォルダ選択行
            Row(
              children: [
                Expanded(
                  child: Text(
                    _selectedDirectory ?? '保存先フォルダが選択されていません',
                    style: TextStyle(color: _selectedDirectory == null ? Colors.red : Colors.black87),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: _isCrawling ? null : _pickDirectory,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('フォルダ選択'),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // 画像のローカル保存オプション
            Card(
              elevation: 0,
              color: const Color.fromRGBO(33, 150, 243, 0.05),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Color.fromRGBO(33, 150, 243, 0.2)),
              ),
              child: SwitchListTile(
                title: const Text(
                  '画像をローカルに保存する',
                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey),
                ),
                subtitle: const Text('オフの場合、画像のsrc属性はインターネット上の絶対URLに変換されます'),
                value: _saveImagesLocally,
                onChanged: _isCrawling
                    ? null
                    : (bool value) {
                        setState(() {
                          _saveImagesLocally = value;
                        });
                      },
                secondary: const Icon(Icons.image, color: Colors.blue),
              ),
            ),
            const SizedBox(height: 24),

            // 実行 / 停止ボタン
            ElevatedButton(
              onPressed: _isCrawling
                ? () => setState(() { _isCrawling = false; _statusMessage = '停止中...'; })
                : _startCrawl,
              style: ElevatedButton.styleFrom(
                backgroundColor: _isCrawling ? Colors.red : Colors.blue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child: Text(_isCrawling ? '処理を停止' : '保存を開始する'),
            ),
            const SizedBox(height: 24),

            // ステータス表示エリア
            const Text('ステータス:', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey[200],
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    _statusMessage,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
