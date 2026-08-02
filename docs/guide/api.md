# HTTP API

## Endpoints

The server provides a simple file-based API. All endpoints are file or directory paths relative to the root directory.

## Request Format

```http
METHOD /path/to/resource HTTP/1.1
Host: localhost:8080
[Range: bytes=start-end]
```

## Response Format

### Success (200 OK)

```http
HTTP/1.1 200 OK
Content-Type: [mime-type]
Content-Length: [size]
Accept-Ranges: bytes
Content-Disposition: [inline|attachment]; filename="[name]"

[body]
```

### Partial Content (206 Partial Content)

```http
HTTP/1.1 206 Partial Content
Content-Type: [mime-type]
Content-Length: [size]
Content-Range: bytes [start]-[end]/[total]
Accept-Ranges: bytes

[body]
```

### Error Responses

#### 400 Bad Request

```http
HTTP/1.1 400 Bad Request
Content-Type: text/html; charset=utf-8

<html><body>
<h1>400 Bad Request</h1>
<p>[error message]</p>
</body></html>
```

#### 404 Not Found

```http
HTTP/1.1 404 Not Found
Content-Type: text/html; charset=utf-8

<html><body>
<h1>404 Not Found</h1>
<p>The requested resource was not found.</p>
</body></html>
```

#### 500 Internal Server Error

```http
HTTP/1.1 500 Internal Server Error
Content-Type: text/html; charset=utf-8

<html><body>
<h1>500 Internal Server Error</h1>
<p>An internal server error occurred.</p>
</body></html>
```

## Examples

### GET File

```bash
curl http://localhost:8080/style.css
```

Response:
```http
HTTP/1.1 200 OK
Content-Type: text/css
Content-Length: 1234

body { margin: 0; }
```

### GET Directory

```bash
curl http://localhost:8080/src/
```

Response:
```http
HTTP/1.1 200 OK
Content-Type: text/html; charset=utf-8

<!DOCTYPE html>
<html>
<head><meta charset="utf-8">...</head>
<body>
<h1>Directory listing: /src</h1>
<ul>...</ul>
</body>
</html>
```

### Range Request

```bash
curl -H "Range: bytes=0-99" http://localhost:8080/video.mp4
```

Response:
```http
HTTP/1.1 206 Partial Content
Content-Type: video/mp4
Content-Length: 100
Content-Range: bytes 0-99/10485760

[100 bytes of video data]
```

### HEAD Request

```bash
curl -I http://localhost:8080/document.pdf
```

Response:
```http
HTTP/1.1 200 OK
Content-Type: application/pdf
Content-Length: 524288
Accept-Ranges: bytes
```

## Status Codes

| Code | Status | Description |
|------|--------|-------------|
| 200 | OK | Request successful |
| 206 | Partial Content | Range request successful |
| 400 | Bad Request | Invalid request format |
| 404 | Not Found | File or directory not found |
| 500 | Internal Server Error | Server-side error |

## Headers

### Request Headers

| Header | Support | Description |
|--------|---------|-------------|
| `Host` | ✅ | Required by HTTP/1.1 |
| `Range` | ✅ | Request partial content |
| `User-Agent` | Ignored | Client identification |
| `Accept` | Ignored | Content negotiation |

### Response Headers

| Header | Always Present | Description |
|--------|----------------|-------------|
| `Content-Type` | ✅ | MIME type of response |
| `Content-Length` | ✅ | Size in bytes |
| `Accept-Ranges` | ✅ | Indicates range support |
| `Content-Disposition` | ✅ | Filename for downloads |
| `Content-Range` | 206 only | Range being returned |

## Git API

The server provides Git integration endpoints under `/__git__/`. All endpoints accept `root` or `path` query parameters to specify the Git repository directory (relative to the server root), or `git_root_abs` for repositories above the root.

### Git View

```bash
curl http://localhost:8080/__git__?path=my-project
```

Returns the Git status HTML page with file listings, diffs, commit/push UI, and multi-select batch operations.

### Single-File Operations

#### Stage a File

```bash
curl -X POST "http://localhost:8080/__git__/stage?file=src/main.zig&root=my-project"
```

Response: `{"success":true}`

#### Unstage a File

```bash
curl -X POST "http://localhost:8080/__git__/unstage?file=src/main.zig&root=my-project"
```

#### Discard Changes

```bash
curl -X POST "http://localhost:8080/__git__/restore?file=src/main.zig&root=my-project"
```

### Batch Operations

Batch operations accept a JSON body with a `files` array and execute a single Git command for all files.

#### Stage Multiple Files

```bash
curl -X POST "http://localhost:8080/__git__/stage-batch?root=my-project" \
  -H "Content-Type: application/json" \
  -d '{"files":["src/main.zig","src/handler.zig"]}'
```

Response: `{"success":true}`

#### Unstage Multiple Files

```bash
curl -X POST "http://localhost:8080/__git__/unstage-batch?root=my-project" \
  -H "Content-Type: application/json" \
  -d '{"files":["src/main.zig","src/handler.zig"]}'
```

#### Discard Changes to Multiple Files

```bash
curl -X POST "http://localhost:8080/__git__/restore-batch?root=my-project" \
  -H "Content-Type: application/json" \
  -d '{"files":["src/main.zig","src/handler.zig"]}'
```

### Commit

```bash
curl -X POST "http://localhost:8080/__git__/commit?root=my-project" \
  -H "Content-Type: application/json" \
  -d '{"message":"Fix bug in handler"}'
```

Response: `{"success":true,"output":"[main abc1234] Fix bug in handler\n 1 file changed, 1 insertion(+)"}`

### Push

```bash
curl -X POST "http://localhost:8080/__git__/push?root=my-project" \
  -H "Content-Type: application/json" \
  -d '{"remote":"origin","branch":"main"}'
```

### List Remotes

```bash
curl "http://localhost:8080/__git__/remotes?root=my-project"
```

Response: `{"remotes":["origin","upstream"]}`

### File Diff

```bash
curl "http://localhost:8080/__git__/diff?file=src/main.zig&untracked=0&root=my-project"
```

Returns plain-text diff output.

### Commit Diff

```bash
curl "http://localhost:8080/__git__/commit-diff?hash=abc1234&root=my-project"
```

Returns plain-text `git show` output for the specified commit.

## Editor API

The server provides a web-based code editor under `/__edit__/`. The editor page embeds file content inline and uses CodeMirror 6 from CDN for syntax highlighting.

### Open Editor

```bash
curl "http://localhost:8080/__edit__?file=src/main.zig"
```

Returns the editor HTML page with file content embedded inline. The page loads CodeMirror 6 from CDN and initializes syntax highlighting based on the file extension.

### Save File

```bash
curl -X POST "http://localhost:8080/__edit__/save?file=src/main.zig" \
  -H "Content-Type: application/octet-stream" \
  -d 'updated file content here'
```

Response: `{"success":true}`

The save endpoint overwrites the file with the raw POST body. File paths are validated against path traversal (`..`), and the maximum file size for editing is 2 MB.
