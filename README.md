# Web HTML Simplifier (`simple_scrape`)

[![Flutter](https://img.shields.io/badge/Flutter-%2302569B.svg?style=flat&logo=Flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/dart-%230175C2.svg?style=flat&logo=dart&logoColor=white)](https://dart.dev)
[![Platform: Desktop](https://img.shields.io/badge/platform-Windows%20%7C%20macOS-lightgrey.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

A lightweight and efficient Flutter desktop tool for recursively crawling websites, stripping bloated HTML overhead (CSS, JS, comments, and non-essential attributes), downloading referenced images, and saving pages locally for clean offline reading or text analysis.

---

## 📌 Features

- 🕷️ **Recursive Crawling & Link Resolution**: Crawls inside the target domain recursively. Resolves relative paths using the current page's URL to prevent missing pages in nested directories.
- 🧹 **HTML Sanitization & Cleansing**:
  - Strips heavy tags (`<script>`, `<style>`, `<iframe>`, `<noscript>`, `<svg>`, `<video>`, `<audio>`, etc.).
  - Extracts and preserves underlying `<img>` tags before stripping parent `<picture>` tags.
  - Recursively removes empty `<div>` tags and strips blank lines to produce a highly compact HTML output.
  - Removes DOM comments.
  - Clears all bloating HTML attributes (like classes, inline styles, IDs) except for essential routing/resource attributes (`href` and `src`).
- 🖼️ **Optional Image Downloader**: Toggles local image saving.
  - *Enabled*: Pulls images inside the target domain and maps their paths in the sanitized HTML to local relative paths.
  - *Disabled*: Automatically rewrites relative image paths into absolute web URLs to ensure they display properly.
- 🤖 **HTML-to-JSON AI Generation**: Option to convert clean HTML pages into Markdown (`.md`) files and then query ChatGPT (`gpt-5.4-nano`) or Gemini (`gemini-flash-lite-latest`) via their APIs to generate highly structured JSON content (`.json`) containing title, summary, and sections. Includes custom API key inputs.
- 🔤 **UTF-8 Auto-Encoding**: Ensures that target page text decodes cleanly without encoding corruption.
- 📂 **Target Folder Selection**: Clean directory picker so you can organize your outputs exactly where you want.
- 📊 **Real-time Status Log**: Interactive console UI tracking crawl logs, successes, and warning lists for failed images.

---

## ⚙️ Getting Started

### Prerequisites

- Flutter SDK (Desktop support enabled)
  - For Windows: Visual Studio with desktop development workload.
  - For macOS: Xcode configured.

### Installation & Run

1. Clone the repository:
   ```bash
   git clone https://github.com/your-username/simple_scrape.git
   cd simple_scrape
   ```

2. Fetch packages and dependencies:
   ```bash
   flutter pub get
   ```

3. Run the desktop application:
   - **Windows**:
     ```bash
     flutter run -d windows
     ```
   - **macOS**:
     ```bash
     flutter run -d macos
     ```

> [!NOTE]
> Web builds (Chrome, Edge, etc.) are unsupported due to local filesystem write restrictions.

---

## 🚀 How to Use

1. Enter your starting target URL (e.g. `https://example.com`).
2. Click on **Select Folder** (フォルダ選択) and choose the destination folder on your machine.
3. Toggle the **Save Images Locally** option if you want to download target images or prefer absolute web URLs.
4. Click on **Start Saving** (保存を開始する) to begin the sanitization pipeline.
5. Watch the status window. Once complete, you will find clean offline mirror folders with all assets inside.

---

## 📂 Project Structure

```text
simple_scrape/
├── lib/
│   └── main.dart          # Main application logic (UI & Crawler/Parser)
├── pubspec.yaml           # Flutter configuration & dependencies
├── GEMINI_MEMO.md         # Original Japanese development notes & memo
└── README.md              # GitHub Repository README
```

---

## 🗺️ Roadmap & Future Enhancements

- [ ] **Multi-threaded Downloading**: Speed up extraction workflows via parallel requests.
- [ ] **Targeted Scraping / Selectors**: Narrow crawler targets down to specific containers (e.g., `<article>`, `#content`).
- [ ] **Asset Deduplication**: Cache shared assets to avoid downloading duplicate images.
- [ ] **Archive & Export**: Compress local archives directly to `.zip`.

---

## 📄 Documentation & License

- Original Japanese memo: [GEMINI_MEMO.md](./GEMINI_MEMO.md)
- This project is open for personal use and modification under the MIT License.