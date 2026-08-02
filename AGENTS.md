# AGENTS.md

This document provides guidance for AI agents working with this codebase.

## Project Overview

Local Server is a lightweight HTTP file server written in Zig 0.16. It serves static files and provides directory listings with a web interface.

## Build Commands

```bash
# Build the project
zig build

# Run tests
zig build test

# Run the server
zig build run -- --root . --port 8080

# Build with optimizations
zig build -Doptimize=ReleaseFast

# Run the server with web terminal enabled
zig build run -- --root . --port 8080 --terminal
```

## Code Architecture

### Module Structure

The codebase is organized into modular components:

| Module | Purpose |
|--------|---------|
| `main.zig` | Entry point, server initialization, connection loop |
| `handler.zig` | HTTP connection handling, request routing |
| `http.zig` | HTTP protocol parsing, response generation |
| `directory.zig` | Directory listing HTML generation |
| `editor_view.zig` | Web-based code editor HTML page (CodeMirror 6 from CDN) |
| `file_server.zig` | File serving with Range request support |
| `markdown.zig` | Markdown preview rendering |
| `ooxml_preview.zig` | Office Open XML preview (DOCX, XLSX, PPTX) |
| `legacy_preview.zig` | Legacy Office preview (DOC, XLS, PPT) |
| `pdf_preview.zig` | PDF preview via zpdf text extraction |
| `gherkin_preview.zig` | Gherkin feature file preview via cucumber/gherkin |
| `url.zig` | URL encoding/decoding, path normalization |
| `mime_types.zig` | MIME type detection from file extensions |
| `logger.zig` | Request logging utilities |
| `params.zig` | CLI argument parsing |
| `server_context.zig` | Server state management |
| `websocket.zig` | WebSocket protocol (RFC 6455) handshake, frame read/write |
| `pty.zig` | Pseudo-terminal allocation (posix_openpt, fork, login_tty) |
| `terminal.zig` | Terminal session relay (WebSocket ↔ PTY bidirectional) |
| `terminal_view.zig` | Terminal HTML page generator (loads wterm from CDN) |
| `git.zig` | Git operations (status, diff, stage/unstage/restore, batch operations, commit, push) |
| `git_view.zig` | Git view HTML page with multi-select, diffs, commit/push UI |

### Data Flow

```
main.zig
    │
    ├── params.parseArgs() → Parse CLI arguments
    │
    ├── Io.net.IpAddress.listen() → Create server socket
    │
    └── Loop: server.accept()
            │
            └── handler.handleConnection()
                    │
                    ├── http.parseRequest() → Parse HTTP request
                    │
                    ├── url.decode() → Decode URL path
                    │
                    ├── url.hasTraversal() → Security check
                    │
                    ├── /__terminal__/ws → WebSocket upgrade → terminal.handleTerminalSession()
                    │       │
                    │       └── pty.spawn(cwd) → Fork shell with PTY
                    │
                    ├── /__terminal__ → terminal_view.serveTerminalPage()
                    │
                    ├── /__git__ → git_view.serveGitView() (status, diffs, multi-select batch ops)
                    │       │
                    │       └── git.getGitStatus() / git.stageFiles() / git.unstageFiles() / etc.
                    │
                    ├── /__edit__ → editor_view.serveEditorPage() (CodeMirror 6 editor)
                    │
                    ├── /__edit__/save → Write file content (POST body)
                    │
                    ├── root_dir.openDir() → Try as directory
                    │       │
                    │       └── directory.listDirectory() → HTML listing
                    │
                    └── root_dir.openFile() → Try as file
                            │
                            └── file_server.serveFile() → Send file
```

## Zig 0.16 API Notes

This project uses the new Zig 0.16 I/O API. Key differences from earlier versions:

### I/O Types
- `std.fs` → `std.Io` for file operations
- `std.net` → `std.Io.net` for networking
- `std.Thread.Mutex` → `std.Io.Mutex`

### File Operations
- `File.getEndPos()` → `File.length(io)`
- `File.seekTo()` → Use positional reads: `File.readPositional(io, buffer, offset)`
- `Dir.openDir()` requires `io` parameter: `dir.openDir(io, path, options)`

### Networking
- `net.Address` → `Io.net.IpAddress`
- `address.listen()` → `address.listen(io, options)`
- `server.accept()` → `server.accept(io)`
- Stream I/O uses Reader/Writer with buffers:
  ```zig
  var buf: [4096]u8 = undefined;
  var stream_reader = stream.reader(io, &buf);
  var stream_writer = stream.writer(io, &buf);
  ```

### Memory Management
- `ArrayList.init(allocator)` → `ArrayList.initCapacity(allocator, n)`
- `ArrayList.append(item)` → `ArrayList.append(allocator, item)`
- `ArrayList.appendSlice(items)` → `ArrayList.appendSlice(allocator, items)`
- `ArrayList.deinit()` → `ArrayList.deinit(allocator)`

### Main Function
```zig
pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;
    // ...
}
```

## Common Tasks

### Adding a New MIME Type

Edit `src/mime_types.zig`:

```zig
if (std.mem.eql(u8, ext, ".xyz")) return "application/x-xyz";
```

### Adding a New HTTP Status Code

Edit `src/http.zig`, add to `StatusCode` enum:

```zig
pub const StatusCode = enum(u16) {
    ok = 200,
    // ... existing codes
    new_status = 999,
    
    pub fn toText(self: StatusCode) []const u8 {
        return switch (self) {
            // ... existing cases
            .new_status => "New Status",
        };
    }
};
```

### Adding a New CLI Option

1. Edit `src/params.zig`:
   - Add field to `Args` struct
   - Add parsing logic in `parseArgs()`
   - Update `printHelp()` function

2. Use the new option in `src/main.zig`

### Web Terminal (wterm Integration)

The web terminal feature provides an interactive shell accessible via the browser using [wterm](https://wterm.dev/) — a Zig/WASM terminal emulator.

**Enabling**: Use the `--terminal` CLI flag. Disabled by default for security.

```
zig build run -- --root . --port 8080 --terminal
```

**Architecture**:

```
Browser (wterm DOM)  ←──WebSocket──→  ZServe  ←──PTY──→  user shell ($SHELL)
```

- `/__terminal__` — Serves the terminal HTML page (loads wterm JS from CDN)
- `/__terminal__/ws` — WebSocket upgrade endpoint, spawns PTY and relays data

**Key modules**:

- `websocket.zig` — RFC 6455 WebSocket handshake (SHA-1 + base64 accept), frame parser (opcode, mask, payload length), frame encoder
- `pty.zig` — PTY allocation via `posix_openpt` → `grantpt` → `unlockpt` → `ptsname` → `fork` → `login_tty`
- `terminal.zig` — Bidirectional relay loop using `poll()`, handles resize messages (JSON `{"cols":N,"rows":N}`)
- `terminal_view.zig` — HTML page with wterm vanilla JS, WebSocketTransport, auto-resize

**Features**:

- **CWD initialization** — Terminal opens in the currently browsed directory (via `?path=` query param)
- **Shell detection** — Uses `$SHELL` env var; falls back to `/bin/zsh` (macOS) or `/bin/sh` (Linux)
- **Login shell** — Launches with `-l` flag for full user environment
- **Auto-scroll** — Automatically scrolls to bottom on new output; scroll-to-bottom button when scrolled up
- **Close/Reopen** — Close button sends WebSocket close frame → server kills PTY child + closes master fd; reopen starts fresh session
- **Auto-resize** — Terminal adapts to browser window; resize events sent to PTY as JSON messages
- **Solarized Dark** — Themed color palette with proper ANSI color support
- **Reconnect** — Auto-reconnect with exponential backoff on disconnect; manual reconnect button

**Security**: Terminal grants full shell access. Only enable on trusted networks. The server defaults to `127.0.0.1` binding.

### Git View (Git Integration)

The Git view provides a web-based Git status interface accessible at `/__git__` from any directory within a Git repository.

**Accessing**: Navigate to `/__git__?path=project` or click the 🌿 Git button in directory listings.

**Architecture**:

```
Browser (Git View HTML)  ←──HTTP/AJAX──→  ZServe  ←──git CLI──→  Git repository
```

**Key modules**:

- `git.zig` — Git command execution (`runGit`), status parsing, single-file and batch stage/unstage/restore, commit, push, remotes
- `git_view.zig` — Full HTML page with CSS/JS, file listings, diff rendering, multi-select batch operations

**Endpoints**:

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/__git__` | GET | Git view HTML page |
| `/__git__/diff` | GET | File diff (plain text) |
| `/__git__/commit-diff` | GET | Commit diff (plain text) |
| `/__git__/stage` | POST | Stage single file (`?file=path`) |
| `/__git__/unstage` | POST | Unstage single file (`?file=path`) |
| `/__git__/restore` | POST | Discard single file changes (`?file=path`) |
| `/__git__/stage-batch` | POST | Stage multiple files (JSON `{"files":[...]}`) |
| `/__git__/unstage-batch` | POST | Unstage multiple files (JSON `{"files":[...]}`) |
| `/__git__/restore-batch` | POST | Discard multiple file changes (JSON `{"files":[...]}`) |
| `/__git__/commit` | POST | Commit staged changes (JSON `{"message":"..."}`) |
| `/__git__/remotes` | GET | List remotes (JSON) |
| `/__git__/push` | POST | Push to remote (JSON `{"remote":"...","branch":"..."}`) |

**Features**:

- **Multi-select** — Checkboxes on each file; "Select All" per section; bulk stage/unstage/discard
- **Batch efficiency** — Batch endpoints use a single `git add`/`git reset`/`git restore` command for all selected files
- **Subdirectory support** — Auto-detects Git root by walking up parent directories (`findGitRoot`)
- **Git root above root_dir** — Supports repositories where `.git` is above the served root via `git_root_abs` parameter
- **Path traversal protection** — All file paths validated with `url.hasTraversal()`

### Web Editor (CodeMirror Integration)

The web editor provides a browser-based code editor accessible at `/__edit__` for text files within the served root directory.

**Accessing**: Click the ✏️ Edit button next to any text file in directory listings, or navigate to `/__edit__?file=path` directly.

**Architecture**:

```
Browser (CodeMirror 6)  ←──HTTP──→  ZServe  ←──File I/O──→  Filesystem
```

**Key modules**:

- `editor_view.zig` — HTML page generator with CodeMirror 6 loaded from CDN (esm.sh), Solarized Dark theme, inline file content embedding
- `handler.zig` — Request routing for `GET /__edit__` and `POST /__edit__/save`

**Endpoints**:

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/__edit__` | GET | Editor HTML page with file content embedded inline (`?file=path`) |
| `/__edit__/save` | POST | Save file content (raw body, `?file=path`) |

**Features**:

- **CodeMirror 6** — Full code editor with syntax highlighting, bracket matching, code folding, search, auto-indent, and multiple cursors
- **Language support** — JavaScript/TypeScript, JSON, HTML, CSS, Python, Markdown, SQL, XML, Go, Rust, Java, PHP, YAML, C/C++ (auto-detected from file extension)
- **Solarized Dark theme** — Consistent with the web terminal's color palette
- **Inline content** — File content embedded in the HTML page; no separate API call needed to load
- **Save** — `Ctrl+S` / `Cmd+S` or Save button sends raw body to `/__edit__/save`; toast notifications for success/error
- **Dirty state tracking** — Status indicator shows Ready/Modified/Saving/Saved/Error states
- **File size limit** — Maximum 2 MB for editing
- **Path traversal protection** — All file paths validated with `url.hasTraversal()`

## Testing

Tests are located in `src/tests/`. Each module has a corresponding test file:

- `test_url.zig` - URL encoding/decoding tests
- `test_http.zig` - HTTP parsing tests
- `test_mime_types.zig` - MIME type detection tests

Inline tests are also defined directly in source files:

- `handler.zig` - JSON array parsing (`extractJsonStringArray`) for batch Git operations

Run all tests:
```bash
zig build test
```

## Error Handling

The server handles errors gracefully:
- File not found → 404 response
- Invalid requests → 400 response
- Internal errors → 500 response
- Connection errors → Logged and connection closed

## Security Considerations

1. **Path Traversal**: The `url.hasTraversal()` function blocks requests containing `..`
2. **URL Encoding**: All URLs are decoded before use
3. **Path Normalization**: Leading slashes are stripped from paths

## Performance Notes

- Uses arena allocators for per-request allocations
- Buffers I/O operations (64KB buffer for file transfers)
- Supports Range requests for efficient media streaming
- Single-threaded by default (can be extended with thread pool)
