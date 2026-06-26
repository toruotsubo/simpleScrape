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
  final TextEditingController _chatGptApiKeyController = TextEditingController();
  final TextEditingController _geminiApiKeyController = TextEditingController();
  String? _selectedDirectory;
  bool _isCrawling = false;
  bool _saveImagesLocally = true;
  bool _generateJsonFromHtml = false;
  String _selectedAiService = 'ChatGPT';
  String _statusMessage = '設定を完了して開始してください。';

  final Set<String> _visitedUrls = {};
  final List<String> _failedImages = [];
  final List<String> _failedAiConversions = [];
  late String _baseDomain;

  @override
  void dispose() {
    _urlController.dispose();
    _chatGptApiKeyController.dispose();
    _geminiApiKeyController.dispose();
    super.dispose();
  }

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
      'script', 'style', 'iframe', 'noscript', 'svg', 'video', 'audio', 'footer', 'nav', 'meta', 'link'
    ];

    // 不要タグの完全削除
    for (var tagName in ignoredTags) {
      var elements = document.getElementsByTagName(tagName);
      for (var i = elements.length - 1; i >= 0; i--) {
        elements[i].remove();
      }
    }

    // headerタグの処理
    var headerElements = document.getElementsByTagName('header');
    for (var i = headerElements.length - 1; i >= 0; i--) {
      var header = headerElements[i];
      var hElements = <dom.Element>[];
      for (var descendant in header.querySelectorAll('*')) {
        var name = descendant.localName;
        if (name != null &&
            name.length == 2 &&
            name.startsWith('h') &&
            '123456'.contains(name[1])) {
          hElements.add(descendant);
        }
      }

      if (hElements.isNotEmpty) {
        // hタグ以外の全子孫タグを削除し、自身をdivタグに変更。
        // hタグを退避させるために、親から切り離す。
        for (var h in hElements) {
          h.remove();
        }

        // 新しい div 要素を作成し、退避した hタグをすべて追加
        var divElement = dom.Element.tag('div');
        for (var h in hElements) {
          divElement.append(h);
        }

        // header の属性を div にコピー
        divElement.attributes.addAll(header.attributes);

        // 親要素の中で header を div に置換
        var parent = header.parent;
        if (parent != null) {
          var index = parent.nodes.indexOf(header);
          if (index != -1) {
            parent.nodes[index] = divElement;
          }
        }
      } else {
        // 子孫にhタグがない場合、自身を削除
        header.remove();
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

  // HTMLからMarkdownを生成する
  String _htmlToMarkdown(dom.Document document) {
    var body = document.body;
    if (body == null) return '';
    String md = _convertToMarkdown(body);
    
    // 不要な連続スペースや連続改行のトリミング・規格化
    md = md.replaceAll(RegExp(r' +'), ' ');
    md = md.replaceAll(RegExp(r'\n +'), '\n');
    md = md.replaceAll(RegExp(r' +\n'), '\n');
    md = md.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return md.trim();
  }

  // ノードを再帰的にMarkdown表現に変換する
  String _convertToMarkdown(dom.Node node) {
    if (node is dom.Text) {
      String text = node.text;
      if (text.trim().isEmpty) {
        return ' ';
      }
      return text.replaceAll(RegExp(r'\s+'), ' ');
    }
    if (node is! dom.Element) {
      return '';
    }

    var element = node;
    var tagName = element.localName;

    var childrenMarkdown = '';
    for (var child in element.nodes) {
      childrenMarkdown += _convertToMarkdown(child);
    }

    childrenMarkdown = childrenMarkdown.replaceAll(RegExp(r' +'), ' ');

    switch (tagName) {
      case 'h1':
        return '\n# ${childrenMarkdown.trim()}\n';
      case 'h2':
        return '\n## ${childrenMarkdown.trim()}\n';
      case 'h3':
        return '\n### ${childrenMarkdown.trim()}\n';
      case 'h4':
        return '\n#### ${childrenMarkdown.trim()}\n';
      case 'h5':
        return '\n##### ${childrenMarkdown.trim()}\n';
      case 'h6':
        return '\n###### ${childrenMarkdown.trim()}\n';
      case 'p':
        return '\n${childrenMarkdown.trim()}\n';
      case 'br':
        return '\n';
      case 'strong':
      case 'b':
        var content = childrenMarkdown.trim();
        return content.isEmpty ? '' : '**$content**';
      case 'em':
      case 'i':
        var content = childrenMarkdown.trim();
        return content.isEmpty ? '' : '*$content*';
      case 'a':
        var href = element.attributes['href'] ?? '';
        var text = childrenMarkdown.trim();
        if (text.isEmpty && href.isEmpty) return '';
        if (href.isEmpty) return text;
        return '[$text]($href)';
      case 'img':
        var src = element.attributes['src'] ?? '';
        var alt = element.attributes['alt'] ?? '';
        return '![${alt.trim()}]($src)';
      case 'li':
        return '\n- ${childrenMarkdown.trim()}';
      case 'ul':
      case 'ol':
        return '\n$childrenMarkdown\n';
      case 'div':
        return '\n$childrenMarkdown\n';
      case 'head':
      case 'style':
      case 'script':
      case 'meta':
      case 'title':
        return '';
      default:
        return childrenMarkdown;
    }
  }

  // AIを使用してMarkdownをJSONに変換する
  Future<String> _generateJsonWithAi(String markdown) async {
    final apiKey = _selectedAiService == 'ChatGPT'
        ? _chatGptApiKeyController.text.trim()
        : _geminiApiKeyController.text.trim();

    final systemPrompt = "Convert the following Markdown text of a webpage into a structured JSON object.\n"
        "The JSON must follow this schema:\n"
        "{\n"
        "  \"title\": \"The main title of the page.\",\n"
        "  \"summary\": \"A brief introductory text or description extracted verbatim from the page. If none exists, leave as empty string.\",\n"
        "  \"sections\": [\n"
        "    {\n"
        "      \"heading\": \"The heading of the section, verbatim.\",\n"
        "      \"content\": \"The content of the section, verbatim.\"\n"
        "    }\n"
        "  ]\n"
        "}\n\n"
        "CRITICAL RULES:\n"
        "1. NO REWRITING: Do not paraphrase, summarize, or alter any text. All values in the JSON (title, summary, heading, content) must be exact verbatim substrings from the input Markdown.\n"
        "2. NO TRANSLATION: Do not translate any text. Keep every single field in its original language exactly as it appears in the input. For example, if a section heading is in English but the content is in Japanese, keep the heading in English and the content in Japanese. Do not unify the language.\n"
        "3. NO HALLUCINATION: Do not add, generate, or infer any text that is not in the original Markdown. If a value (like the title or summary) cannot be found, use an empty string (\"\").\n"
        "4. OUTPUT FORMAT: Output ONLY the raw JSON structure, without any markdown formatting wrappers (like ```json).";

    final prompt = "$systemPrompt\n\nMarkdown Content:\n$markdown";

    if (_selectedAiService == 'ChatGPT') {
      final response = await http.post(
        Uri.parse('https://api.openai.com/v1/chat/completions'),
        headers: {
          'Authorization': 'Bearer $apiKey',
          'Content-Type': 'application/json; charset=utf-8',
        },
        body: jsonEncode({
          'model': 'gpt-5.4-nano',
          'messages': [
            {'role': 'user', 'content': prompt}
          ],
          'response_format': {'type': 'json_object'},
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final content = data['choices'][0]['message']['content'] as String;
        return content;
      } else {
        throw Exception('ChatGPT API error (Status: ${response.statusCode}): ${response.body}');
      }
    } else {
      // Gemini
      final response = await http.post(
        Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-lite-latest:generateContent?key=$apiKey'),
        headers: {
          'Content-Type': 'application/json; charset=utf-8',
        },
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
          'generationConfig': {
            'responseMimeType': 'application/json',
          },
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final content = data['candidates'][0]['content']['parts'][0]['text'] as String;
        return content;
      } else if (response.statusCode == 429) {
        throw GeminiRateLimitException('Gemini API Rate Limit Exceeded (429): ${response.body}');
      } else {
        throw Exception('Gemini API error (Status: ${response.statusCode}): ${response.body}');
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
      _failedAiConversions.clear();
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

          // HTMLからMarkdownを生成して保存（オプション）
          if (_generateJsonFromHtml) {
            String markdown = _htmlToMarkdown(document);
            String mdSavePath = p.setExtension(htmlSavePath, '.md');
            final mdFile = File(mdSavePath);
            await mdFile.parent.create(recursive: true);
            await mdFile.writeAsString(markdown);

            // AIにMarkdownを渡してJSON化して保存
            bool isSuccess = false;
            while (!isSuccess && _isCrawling) {
              try {
                setState(() => _statusMessage = 'AIでJSON変換中: $currentUrl');
                String jsonContent = await _generateJsonWithAi(markdown);
                String jsonSavePath = p.setExtension(htmlSavePath, '.json');
                final jsonFile = File(jsonSavePath);
                await jsonFile.parent.create(recursive: true);
                await jsonFile.writeAsString(jsonContent);
                isSuccess = true;
              } on GeminiRateLimitException catch (rateLimitError) {
                print('Gemini 429検知: $rateLimitError');
                for (int i = 60; i > 0; i--) {
                  if (!_isCrawling) break;
                  setState(() => _statusMessage = 'Gemini API制限(429)のため待機中... 再試行まであと $i 秒\nURL: $currentUrl');
                  await Future.delayed(const Duration(seconds: 1));
                }
              } catch (aiError) {
                print('AI JSON変換エラー: $aiError');
                final errorMessage = aiError.toString().split('\n').first;
                _failedAiConversions.add('- $currentUrl\n  (エラー: $errorMessage)');
                isSuccess = true;
              }
            }
          }
        }
      }

      // ログファイルの作成
      if (_failedAiConversions.isNotEmpty && _selectedDirectory != null) {
        try {
          final logFile = File(p.join(_selectedDirectory!, 'failed_json_conversions.txt'));
          await logFile.parent.create(recursive: true);
          await logFile.writeAsString(
            '【AI JSON変換失敗リスト】\n'
            '生成日時: ${DateTime.now().toIso8601String()}\n\n'
            '${_failedAiConversions.join('\n\n')}'
          );
        } catch (e) {
          print('エラーログの書き出しに失敗しました: $e');
        }
      }

      setState(() {
        _isCrawling = false;
        String summary = 'すべてのページの保存が完了しました。（計 ${_visitedUrls.length} ページ）';
        if (_failedImages.isNotEmpty) {
          summary += '\n\n【画像ダウンロード失敗: ${_failedImages.length}件】\n' + _failedImages.join('\n');
        }
        if (_failedAiConversions.isNotEmpty) {
          summary += '\n\n【AI JSON変換失敗: ${_failedAiConversions.length}件】\n' + _failedAiConversions.join('\n');
          summary += '\n\n※ 詳細は保存先フォルダの failed_json_conversions.txt をご確認ください。';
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

  bool get _isStartButtonDisabled {
    if (_isCrawling) return false;
    if (_urlController.text.trim().isEmpty) return true;
    if (_selectedDirectory == null || _selectedDirectory!.isEmpty) return true;
    if (_generateJsonFromHtml) {
      if (_selectedAiService == 'ChatGPT') {
        return _chatGptApiKeyController.text.trim().isEmpty;
      } else if (_selectedAiService == 'Gemini') {
        return _geminiApiKeyController.text.trim().isEmpty;
      }
    }
    return false;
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
              onChanged: (text) => setState(() {}),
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
            const SizedBox(height: 12),

            // HTMLからJSONを生成するオプション
            Card(
              elevation: 0,
              color: const Color.fromRGBO(76, 175, 80, 0.05),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Color.fromRGBO(76, 175, 80, 0.2)),
              ),
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text(
                      'HTMLからJSONを生成する',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey),
                    ),
                    subtitle: const Text('HTMLファイルと並行して、JSONデータをAIを利用して生成します'),
                    value: _generateJsonFromHtml,
                    onChanged: _isCrawling
                        ? null
                        : (bool value) {
                            setState(() {
                              _generateJsonFromHtml = value;
                            });
                          },
                    secondary: const Icon(Icons.code, color: Colors.green),
                  ),
                  if (_generateJsonFromHtml) ...[
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.psychology, color: Colors.green),
                              const SizedBox(width: 16),
                              const Text(
                                '使用するAIサービス:',
                                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: _selectedAiService,
                                    isExpanded: true,
                                    icon: const Icon(Icons.arrow_drop_down, color: Colors.green),
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'ChatGPT',
                                        child: Text('ChatGPT'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'Gemini',
                                        child: Text('Gemini'),
                                      ),
                                    ],
                                    onChanged: _isCrawling
                                        ? null
                                        : (String? newValue) {
                                            if (newValue != null) {
                                              setState(() {
                                                _selectedAiService = newValue;
                                              });
                                            }
                                          },
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _selectedAiService == 'ChatGPT'
                                ? _chatGptApiKeyController
                                : _geminiApiKeyController,
                            decoration: InputDecoration(
                              labelText: '$_selectedAiService API キー',
                              border: const OutlineInputBorder(),
                              hintText: _selectedAiService == 'ChatGPT'
                                  ? 'sk-...'
                                  : 'AIzaSy...',
                              prefixIcon: const Icon(Icons.key, color: Colors.green),
                            ),
                            obscureText: true,
                            enabled: !_isCrawling,
                            onChanged: (text) => setState(() {}),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),

            // 実行 / 停止ボタン
            ElevatedButton(
              onPressed: _isStartButtonDisabled
                  ? null
                  : (_isCrawling
                      ? () => setState(() { _isCrawling = false; _statusMessage = '停止中...'; })
                      : _startCrawl),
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

class GeminiRateLimitException implements Exception {
  final String message;
  GeminiRateLimitException(this.message);
  @override
  String toString() => message;
}
