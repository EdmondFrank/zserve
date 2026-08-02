# Features

## Static File Serving

The server serves static files with automatic MIME type detection based on file extensions.

### Supported MIME Types

#### Text Formats

| Extension | MIME Type |
|-----------|-----------|
| `.html`, `.htm` | `text/html; charset=utf-8` |
| `.css` | `text/css` |
| `.js` | `application/javascript` |
| `.txt` | `text/plain; charset=utf-8` |

#### Image Formats

| Extension | MIME Type |
|-----------|-----------|
| `.jpg`, `.jpeg` | `image/jpeg` |
| `.png` | `image/png` |
| `.gif` | `image/gif` |
| `.webp` | `image/webp` |
| `.avif` | `image/avif` |
| `.svg` | `image/svg+xml` |

#### Video Formats

| Extension | MIME Type |
|-----------|-----------|
| `.mp4` | `video/mp4` |
| `.webm` | `video/webm` |
| `.mkv` | `video/x-matroska` |

#### Audio Formats

| Extension | MIME Type |
|-----------|-----------|
| `.mp3` | `audio/mpeg` |
| `.wav` | `audio/wav` |
| `.ogg` | `audio/ogg` |

#### Documents

| Extension | MIME Type |
|-----------|-----------|
| `.pdf` | `application/pdf` |
| `.zip` | `application/zip` |

Unknown file types are served as `application/octet-stream`.

## Office Document Preview

The server provides rich preview for Office Open XML documents (DOCX, XLSX, XLSM, PPTX) with support for files up to 50 MB.

### DOCX (Word)

- **Inline image rendering** — Images are displayed at their actual positions within the document text, not in a separate gallery
- **Text extraction** — Full document text with paragraph structure preserved
- **Image gallery** — Fallback gallery for images that cannot be positioned inline
- **Lightbox viewer** — Click any image to view it in full size

### XLSX / XLSM (Excel)

- **Multi-sheet support** — Tab-based navigation between worksheets
- **Table rendering** — Full spreadsheet data with headers and cell content
- **Image gallery** — Embedded images displayed in a collapsible gallery

### PPTX (PowerPoint)

- **Slide navigation** — Arrow keys and buttons to navigate between slides
- **Inline images** — Images displayed within each slide's content
- **Text extraction** — Slide text content with structure preserved
- **Lightbox viewer** — Click images to view in full size

## PDF Preview

The server provides rich preview for PDF documents (up to 50 MB) powered by [zpdf](https://github.com/EdmondFrank/zpdf), a high-performance PDF text extraction library.

### Text Extraction

- **Markdown rendering** — PDF text is extracted and converted to Markdown, preserving headings, paragraphs, and structure
- **Page limit** — First 200 pages are extracted for preview
- **Permissive parsing** — Continues extraction even on malformed PDFs

### Document Metadata

The sidebar displays PDF metadata extracted from the document:

- **Title** — From PDF /Info dictionary
- **Author** — From PDF /Info dictionary
- **Page count** — Total pages in the document
- **File size** — Human-readable size

### Outline / Table of Contents

If the PDF contains a `/Outlines` tree (bookmarks), the sidebar displays a navigable table of contents with hierarchical indentation.

### View Modes

- **Rendered view** — Markdown rendered client-side via marked.js with syntax highlighting
- **Source view** — Raw extracted Markdown text
- **Light/dark theme** — Toggle persisted to `localStorage`

### Fallback

PDFs that fail to parse display a fallback page with document metadata and a download button.

## Gherkin Preview

The server provides structured preview for Gherkin feature files (`.feature`, up to 1 MB) powered by [cucumber/gherkin](https://github.com/cucumber/gherkin), the official Gherkin parser.

### Structured Rendering

Feature files are parsed into an AST and rendered as a rich, structured view:

- **Feature** — Name, description, and tags displayed in a prominent header card
- **Background** — Visually distinct section with its steps
- **Scenarios** — Individual cards with color-coded step keywords
- **Scenario Outlines** — Examples rendered as HTML tables
- **Rules** — Grouped sections containing their own backgrounds and scenarios
- **Steps** — Color-coded by keyword: Given (blue), When (amber), Then (green), And/But (gray), `*` (purple)
- **Data Tables** — Rendered as formatted HTML tables within steps
- **Doc Strings** — Displayed in styled code blocks with optional media type

### Statistics

A summary bar shows scenario count, step count, and feature language.

### View Modes

- **Rendered view** — Structured Gherkin AST visualization
- **Source view** — Syntax-highlighted source via highlight.js (`gherkin` language)
- **Light/dark theme** — Toggle persisted to `localStorage`

### Fallback

Files that fail to parse display an error message with a hint to switch to Source view.

## Directory Listings

When accessing a directory path, the server generates an HTML listing with:

- **File/folder names** - Clickable links for navigation
- **File sizes** - Human-readable format (B, KB, MB, GB)
- **Parent directory link** - `..` for navigation
- **Sorted output** - Directories first, then alphabetically

### Example Output

```html
<h1>Directory listing: /project</h1>
<ul>
  <li><a href=".." class="directory">..</a><span class="size">-</span></li>
  <li><a href="/src" class="directory">src/</a><span class="size">-</span></li>
  <li><a href="/README.md" class="file">README.md</a><span class="size">2.5 KB</span></li>
</ul>
```

## Web Editor

A browser-based code editor for text files, powered by [CodeMirror 6](https://codemirror.net/) loaded from CDN.

### Accessing

- Click the ✏️ Edit button next to any text file in directory listings
- Navigate to `/__edit__?file=path` directly

### Features

| Feature | Description |
|---------|-------------|
| **CodeMirror 6** | Full code editor with syntax highlighting, bracket matching, code folding, search, auto-indent, and multiple cursors |
| **Language support** | JavaScript/TypeScript, JSON, HTML, CSS, Python, Markdown, SQL, XML, Go, Rust, Java, PHP, YAML, C/C++ (auto-detected from file extension) |
| **Solarized Dark theme** | Consistent with the web terminal's color palette |
| **Inline content** | File content embedded in the HTML page; no separate API call needed to load |
| **Save** | `Ctrl+S` / `Cmd+S` or Save button sends raw body to `/__edit__/save`; toast notifications for success/error |
| **Dirty state tracking** | Status indicator shows Ready / Modified / Saving / Saved / Error states |
| **File size limit** | Maximum 2 MB for editing |

### Architecture

```
Browser (CodeMirror 6)  ←──HTTP──→  ZServe  ←──File I/O──→  Filesystem
```

| Component | Description |
|-----------|-------------|
| `/__edit__` | Editor HTML page with file content embedded inline (`?file=path`) |
| `/__edit__/save` | Save endpoint — writes raw POST body to file (`?file=path`) |
| `editor_view.zig` | HTML page generator with CodeMirror 6 from CDN, Solarized Dark theme |

## Range Requests

The server supports HTTP Range requests for partial content delivery, enabling:

- **Video streaming** - Seek support in video players
- **Audio streaming** - Play audio files without downloading
- **Resumable downloads** - Resume interrupted downloads
- **Bandwidth efficiency** - Stream only needed portions

### Usage Example

Request:
```http
GET /video.mp4 HTTP/1.1
Host: localhost:8080
Range: bytes=0-1023
```

Response:
```http
HTTP/1.1 206 Partial Content
Content-Type: video/mp4
Content-Length: 1024
Content-Range: bytes 0-1023/10485760
Accept-Ranges: bytes

[binary data]
```

## HTTP Methods

| Method | Support |
|--------|---------|
| `GET` | ✅ Full support |
| `HEAD` | ✅ Full support |
| `POST` | ❌ Not supported |
| `PUT` | ❌ Not supported |
| `DELETE` | ❌ Not supported |

## Logging

Requests are logged to stdout in a simple format:

```
[2026-02-17 15:30:45] GET /index.html 200
[2026-02-17 15:30:46] GET /style.css 200
[2026-02-17 15:30:47] GET /notfound.html 404
```

## Response Headers

The server includes these headers in responses:

| Header | Description |
|--------|-------------|
| `Content-Type` | MIME type of the content |
| `Content-Length` | Size in bytes |
| `Accept-Ranges` | Indicates range request support |
| `Content-Disposition` | Filename for downloads |

### Example Response

```http
HTTP/1.1 200 OK
Content-Type: text/html; charset=utf-8
Content-Length: 1234
Accept-Ranges: bytes
Content-Disposition: inline; filename="index.html"
```

## Web Terminal

An interactive shell accessible directly from the browser, powered by [wterm](https://wterm.dev/) — a Zig/WASM terminal emulator.

### Enabling

```bash
./zig-out/bin/zserve --root . --port 8080 --terminal
```

Disabled by default for security. When enabled, the terminal grants full shell access to the host.

### Accessing

- Navigate to `/__terminal__` directly
- Click the 🖥️ Terminal button in any directory listing
- The terminal opens in the directory you're currently browsing via `?path=` query parameter

### Architecture

```
Browser (wterm DOM)  ←──WebSocket──→  ZServe  ←──PTY──→  user shell ($SHELL)
```

| Component | Description |
|-----------|-------------|
| `/__terminal__` | Terminal HTML page (loads wterm from CDN) |
| `/__terminal__/ws` | WebSocket upgrade endpoint, spawns PTY and relays data |
| `websocket.zig` | RFC 6455 WebSocket handshake, frame read/write |
| `pty.zig` | PTY allocation via `posix_openpt` → `grantpt` → `unlockpt` → `fork` → `login_tty` |
| `terminal.zig` | Bidirectional relay loop using `poll()`, resize message handling |
| `terminal_view.zig` | HTML page with wterm integration, Solarized Dark theme |

### Features

| Feature | Description |
|---------|-------------|
| **CWD initialization** | Terminal opens in the currently browsed directory |
| **Shell detection** | Uses `$SHELL` env var (falls back to `/bin/zsh` on macOS, `/bin/sh` on Linux) |
| **Login shell** | Launches with `-l` flag for full user environment (aliases, PATH, etc.) |
| **Auto-scroll** | Automatically scrolls to bottom on new output |
| **Scroll support** | Full scrollback with themed scrollbar |
| **Scroll-to-bottom** | Floating button appears when scrolled up |
| **Close/Reopen** | Close button frees PTY resources on server; reopen creates a fresh session |
| **Auto-resize** | Terminal adapts to browser window size via ResizeObserver |
| **Resize relay** | Window size changes sent to PTY via JSON `{cols, rows}` messages |
| **Solarized Dark** | Full color palette with proper ANSI color support |
| **Reconnect** | Auto-reconnect with exponential backoff on disconnect |
| **Keyboard shortcuts** | `Ctrl+L` clears screen |

### Security Considerations

The web terminal is **disabled by default**. When enabled:

- Grants full shell access to the host machine
- Runs with the same permissions as the zserve process
- Should only be used on trusted networks
- The server defaults to `127.0.0.1` binding

## Git Integration

The server provides a built-in Git view accessible at `/__git__` from any directory within a Git repository. The view automatically detects the Git root by walking up parent directories.

### Accessing

- Navigate to `/__git__?path=your-project` directly
- Click the 🌿 Git button in any directory listing within a Git repository

### Features

| Feature | Description |
|---------|-------------|
| **Status overview** | Shows current branch and all changed files, separated into Staged Changes and Changes sections |
| **File diffs** | Click any file to view its diff (HEAD vs working tree, or staged diff) |
| **Single-file actions** | Stage (+), unstage (−), or discard (↩) individual files |
| **Multi-select batch operations** | Select multiple files via checkboxes and perform bulk stage, unstage, or discard |
| **Select All** | Quickly select or deselect all files in a section |
| **Commit** | Commit staged changes with a custom message |
| **Push** | Push to a selected remote (auto-detects configured remotes) |
| **Commit history** | Browse recent commits and view commit diffs |
| **Subdirectory support** | Works from any subdirectory within a Git repository |

### Multi-Select Batch Operations

The Git view supports multi-select for efficient bulk operations:

1. **Checkboxes** — Each file in the Staged Changes and Changes sections has a checkbox
2. **Select All** — A "Select All" checkbox in each section's toolbar selects/deselects all files
3. **Bulk actions**:
   - **Staged section**: "Unstage Selected" — moves selected files back to unstaged
   - **Unstaged section**: "Stage Selected" — stages selected files; "Discard Selected" — discards working-tree changes (with confirmation)
4. **Single git command** — Batch operations use a single `git add`/`git reset`/`git restore` command for all selected files, minimizing process spawns

### API Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/__git__` | GET | Git view HTML page |
| `/__git__/diff` | GET | File diff (plain text) |
| `/__git__/commit-diff` | GET | Commit diff (plain text) |
| `/__git__/stage` | POST | Stage a single file (`?file=path`) |
| `/__git__/unstage` | POST | Unstage a single file (`?file=path`) |
| `/__git__/restore` | POST | Discard changes to a single file (`?file=path`) |
| `/__git__/stage-batch` | POST | Stage multiple files (JSON body `{"files":[...]}`) |
| `/__git__/unstage-batch` | POST | Unstage multiple files (JSON body `{"files":[...]}`) |
| `/__git__/restore-batch` | POST | Discard changes to multiple files (JSON body `{"files":[...]}`) |
| `/__git__/commit` | POST | Commit staged changes (JSON body `{"message":"..."}`) |
| `/__git__/remotes` | GET | List configured remotes (JSON) |
| `/__git__/push` | POST | Push to remote (JSON body `{"remote":"...","branch":"..."}`) |
