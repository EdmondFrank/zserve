const std = @import("std");
const Io = std.Io;
const http = @import("http.zig");

/// Maximum file size for editing (2MB)
const MAX_EDIT_FILE_SIZE = 2 * 1024 * 1024;

/// Serve the editor HTML page with CodeMirror loaded from CDN.
/// File content is embedded inline so no separate API call is needed to load.
pub fn serveEditorPage(
    io: Io,
    stream: Io.net.Stream,
    file_path: []const u8,
    file_content: []const u8,
) !void {
    // Determine language extension for CodeMirror
    const lang_ext = getLangExtension(file_path);

    // Build the HTML page
    var write_buf: [65536]u8 = undefined;
    var stream_writer = stream.writer(io, &write_buf);

    // HTTP headers
    try stream_writer.interface.writeAll("HTTP/1.1 200 OK\r\n");
    try stream_writer.interface.writeAll("Content-Type: text/html; charset=utf-8\r\n");
    try stream_writer.interface.writeAll("\r\n");

    // HTML head with Solarized Dark theme
    try stream_writer.interface.writeAll(
        \\<!DOCTYPE html>
        \\<html lang="en">
        \\<head>
        \\  <meta charset="utf-8">
        \\  <meta name="viewport" content="width=device-width, initial-scale=1.0">
        \\  <title>Editor — ZServe</title>
        \\  <style>
        \\    :root {
        \\      --base03: #002b36;
        \\      --base02: #073642;
        \\      --base01: #586e75;
        \\      --base00: #657b83;
        \\      --base0:  #839496;
        \\      --base1:  #93a1a1;
        \\      --base2:  #eee8d5;
        \\      --base3:  #fdf6e3;
        \\      --yellow: #b58900;
        \\      --orange: #cb4b16;
        \\      --red:    #dc322f;
        \\      --magenta:#d33682;
        \\      --violet: #6c71c4;
        \\      --blue:   #268bd2;
        \\      --cyan:   #2aa198;
        \\      --green:  #859900;
        \\      --mono: "SF Mono", "JetBrains Mono", "Fira Code", Menlo, Consolas, "DejaVu Sans Mono", monospace;
        \\      --sans: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", sans-serif;
        \\    }
        \\    * { margin: 0; padding: 0; box-sizing: border-box; }
        \\    html, body { height: 100%; overflow: hidden; }
        \\    body {
        \\      background: var(--base03);
        \\      display: flex;
        \\      flex-direction: column;
        \\      font-family: var(--sans);
        \\    }
        \\    .topbar {
        \\      background: var(--base02);
        \\      border-bottom: 1px solid var(--base01);
        \\      padding: 0 1rem;
        \\      height: 44px;
        \\      display: flex;
        \\      align-items: center;
        \\      justify-content: space-between;
        \\      flex-shrink: 0;
        \\      font-size: 13px;
        \\      color: var(--base1);
        \\      user-select: none;
        \\    }
        \\    .topbar-left { display: flex; align-items: center; gap: 0.75rem; }
        \\    .topbar-right { display: flex; align-items: center; gap: 0.5rem; }
        \\    .topbar .icon { font-size: 16px; line-height: 1; }
        \\    .topbar .title { font-weight: 600; color: var(--base2); letter-spacing: 0.02em; }
        \\    .topbar .divider { width: 1px; height: 16px; background: var(--base01); }
        \\    .back-btn {
        \\      display: inline-flex; align-items: center; gap: 6px;
        \\      padding: 6px 12px; border-radius: 6px;
        \\      background: var(--base03); border: 1px solid var(--base01);
        \\      color: var(--base1); text-decoration: none; font-size: 13px;
        \\      transition: all 0.2s; cursor: pointer;
        \\    }
        \\    .back-btn:hover { border-color: var(--blue); color: var(--blue); }
        \\    .save-btn {
        \\      display: inline-flex; align-items: center; gap: 6px;
        \\      padding: 6px 16px; border-radius: 6px; border: none;
        \\      background: linear-gradient(135deg, var(--green) 0%, #6ba800 100%);
        \\      color: var(--base03); font-size: 13px; font-weight: 600;
        \\      cursor: pointer; transition: all 0.2s;
        \\    }
        \\    .save-btn:hover { transform: translateY(-1px); box-shadow: 0 2px 8px rgba(133, 153, 0, 0.3); }
        \\    .save-btn:active { transform: translateY(0); }
        \\    .save-btn:disabled { opacity: 0.5; cursor: not-allowed; transform: none; }
        \\    .status-indicator {
        \\      display: inline-flex; align-items: center; gap: 0.4em;
        \\      padding: 0.15em 0.6em; border-radius: 20px;
        \\      font-size: 11px; font-weight: 500; letter-spacing: 0.03em;
        \\      background: var(--base03); border: 1px solid var(--base01);
        \\      color: var(--base0); transition: all 0.3s ease;
        \\    }
        \\    .status-indicator .dot {
        \\      width: 7px; height: 7px; border-radius: 50%;
        \\      background: var(--green); animation: pulse 2.5s ease-in-out infinite;
        \\    }
        \\    .status-indicator.saving { border-color: var(--yellow); color: var(--yellow); }
        \\    .status-indicator.saving .dot { background: var(--yellow); animation: none; }
        \\    .status-indicator.saved { border-color: var(--green); color: var(--green); }
        \\    .status-indicator.error { border-color: var(--red); color: var(--red); }
        \\    .status-indicator.error .dot { background: var(--red); animation: none; }
        \\    .status-indicator.dirty .dot { background: var(--orange); animation: none; }
        \\    @keyframes pulse { 0%, 100% { opacity: 1; } 50% { opacity: 0.35; } }
        \\    .editor-container { flex: 1; overflow: hidden; position: relative; }
        \\    .editor-container .cm-editor { height: 100%; background: #002b36; color: #93a1a1; }
        \\    .editor-container .cm-editor.cm-focused { outline: none; }
        \\    .editor-container .cm-scroller { overflow: auto; font-family: var(--mono); }
        \\    .editor-container .cm-content { color: #93a1a1; caret-color: #93a1a1; font-size: 14px; }
        \\    .editor-container .cm-gutters { background: #073642; color: #586e75; border: none; }
        \\    .editor-container .cm-activeLine { background: rgba(7,54,66,0.5); }
        \\    .editor-container .cm-activeLineGutter { background: #073642; }
        \\    .editor-container .cm-selectionBackground,
        \\    .editor-container .cm-editor.cm-focused .cm-selectionBackground { background: #073642; }
        \\    .editor-container .cm-cursor { border-left-color: #93a1a1; }
        \\    .editor-container .cm-panels { background: #073642; color: #93a1a1; }
        \\    .editor-container .cm-foldPlaceholder { background: #586e75; color: #93a1a1; }
        \\    .editor-container .cm-tooltip { background: #073642; color: #93a1a1; border: 1px solid #586e75; }
        \\    .toast {
        \\      position: fixed; top: 60px; right: 20px; z-index: 1000;
        \\      padding: 12px 20px; border-radius: 8px;
        \\      box-shadow: 0 4px 12px rgba(0,0,0,0.3);
        \\      display: flex; align-items: center; gap: 10px;
        \\      min-width: 250px; max-width: 400px;
        \\      animation: slideIn 0.3s ease;
        \\    }
        \\    .toast.success { background: linear-gradient(135deg, var(--green) 0%, #6ba800 100%); color: var(--base03); }
        \\    .toast.error { background: linear-gradient(135deg, var(--red) 0%, #c0392b 100%); color: white; }
        \\    .toast.hiding { animation: slideOut 0.3s ease forwards; }
        \\    @keyframes slideIn { from { transform: translateX(100%); opacity: 0; } to { transform: translateX(0); opacity: 1; } }
        \\    @keyframes slideOut { from { transform: translateX(0); opacity: 1; } to { transform: translateX(100%); opacity: 0; } }
        \\  </style>
        \\</head>
        \\<body>
        \\  <div class="topbar">
        \\    <div class="topbar-left">
        \\      <a href="
    );

    // Write back link (parent directory of the file)
    // Compute parent directory path
    const last_slash = std.mem.lastIndexOfScalar(u8, file_path, '/');
    const parent_path = if (last_slash) |idx| file_path[0..idx] else ".";
    try stream_writer.interface.writeAll("/");
    try stream_writer.interface.writeAll(parent_path);
    try stream_writer.interface.writeAll(
        \\" class="back-btn">← Back</a>
        \\      <span class="divider"></span>
        \\      <span class="icon">✏️</span>
        \\      <span class="title">Editing: 
    );

    // Write the file path (HTML-escaped)
    for (file_path) |c| {
        switch (c) {
            '&' => try stream_writer.interface.writeAll("&amp;"),
            '<' => try stream_writer.interface.writeAll("&lt;"),
            '>' => try stream_writer.interface.writeAll("&gt;"),
            '"' => try stream_writer.interface.writeAll("&quot;"),
            else => try stream_writer.interface.writeByte(c),
        }
    }

    try stream_writer.interface.writeAll(
        \\</span>
        \\    </div>
        \\    <div class="topbar-right">
        \\      <span id="statusIndicator" class="status-indicator">
        \\        <span class="dot"></span>
        \\        <span id="statusText">Ready</span>
        \\      </span>
        \\      <button id="saveBtn" class="save-btn" onclick="saveFile()">💾 Save (Ctrl+S)</button>
        \\    </div>
        \\  </div>
        \\  <div class="editor-container" id="editorContainer"></div>
        \\  <script type="application/json" id="file-content">
    );

    // Write file content JSON-escaped (for embedding in script tag)
    // We need to escape </script> sequences and HTML special chars
    for (file_content) |c| {
        switch (c) {
            '<' => try stream_writer.interface.writeAll("&lt;"),
            '>' => try stream_writer.interface.writeAll("&gt;"),
            '&' => try stream_writer.interface.writeAll("&amp;"),
            else => try stream_writer.interface.writeByte(c),
        }
    }

    try stream_writer.interface.writeAll(
        \\</script>
        \\  <script>
        \\    // File path for save endpoint
        \\    const filePath = 
    );

    // Write the file path as a JSON string
    try stream_writer.interface.writeByte('"');
    for (file_path) |c| {
        switch (c) {
            '"' => try stream_writer.interface.writeAll("\\\""),
            '\\' => try stream_writer.interface.writeAll("\\\\"),
            '\n' => try stream_writer.interface.writeAll("\\n"),
            '\r' => try stream_writer.interface.writeAll("\\r"),
            '\t' => try stream_writer.interface.writeAll("\\t"),
            else => try stream_writer.interface.writeByte(c),
        }
    }
    try stream_writer.interface.writeAll("\";\n");

    // Write the language extension for CDN import
    try stream_writer.interface.writeAll("    const langExt = \"");
    try stream_writer.interface.writeAll(lang_ext);
    try stream_writer.interface.writeAll("\";\n");

    try stream_writer.interface.writeAll(
        \\    // Get file content from embedded script tag
        \\    const contentEl = document.getElementById('file-content');
        \\    // Decode HTML entities back to raw text
        \\    function decodeHtml(s) {
        \\      return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
        \\    }
        \\    const fileContent = decodeHtml(contentEl.textContent);
        \\
        \\    // Status management
        \\    const statusEl = document.getElementById('statusIndicator');
        \\    const statusTextEl = document.getElementById('statusText');
        \\    let isDirty = false;
        \\
        \\    function setStatus(state, text) {
        \\      statusEl.className = 'status-indicator ' + state;
        \\      statusTextEl.textContent = text;
        \\    }
        \\
        \\    function showToast(type, message) {
        \\      const toast = document.createElement('div');
        \\      toast.className = 'toast ' + type;
        \\      toast.innerHTML = '<span>' + (type === 'success' ? '✓' : '✕') + '</span><span>' + message + '</span>';
        \\      document.body.appendChild(toast);
        \\      setTimeout(() => {
        \\        toast.classList.add('hiding');
        \\        setTimeout(() => toast.remove(), 300);
        \\      }, 3000);
        \\    }
        \\
        \\    // Load CodeMirror from CDN and initialize editor
        \\    let editor;
        \\
        \\    (async function() {
        \\      try {
        \\        // Import from individual @codemirror/* packages (the codemirror meta-package
        \\        // on esm.sh resolves to CodeMirror 5 UMD, not CodeMirror 6 ESM)
        \\        const { EditorView, keymap, highlightActiveLine, drawSelection,
        \\                highlightSpecialChars, rectangularSelection, crosshairCursor,
        \\                highlightActiveLineGutter, placeholder } = await import('https://esm.sh/@codemirror/view@6');
        \\        const { EditorState, Compartment } = await import('https://esm.sh/@codemirror/state@6');
        \\        const { defaultKeymap, history, historyKeymap, indentWithTab } = await import('https://esm.sh/@codemirror/commands@6');
        \\        const { bracketMatching, foldGutter, foldKeymap, indentOnInput,
        \\                syntaxHighlighting, HighlightStyle } = await import('https://esm.sh/@codemirror/language@6');
        \\        const { tags } = await import('https://esm.sh/@lezer/highlight@1');
        \\        const { closeBrackets, closeBracketsKeymap } = await import('https://esm.sh/@codemirror/autocomplete@6');
        \\        const { searchKeymap, highlightSelectionMatches } = await import('https://esm.sh/@codemirror/search@6');
        \\
        \\        // Solarized Dark theme for CodeMirror editor chrome
        \\        const solarizedDarkTheme = EditorView.theme({
        \\          "&": { backgroundColor: "#002b36", color: "#93a1a1" },
        \\          ".cm-content": { caretColor: "#93a1a1", fontFamily: "var(--mono)", fontSize: "14px" },
        \\          ".cm-gutters": { backgroundColor: "#073642", color: "#586e75", border: "none" },
        \\          ".cm-activeLine": { backgroundColor: "#07364280" },
        \\          ".cm-activeLineGutter": { backgroundColor: "#073642" },
        \\          "&.cm-focused .cm-selectionBackground, .cm-selectionBackground": { backgroundColor: "#073642" },
        \\          ".cm-cursor": { borderLeftColor: "#93a1a1" },
        \\          "&.cm-focused": { outline: "none" },
        \\        }, { dark: true });
        \\
        \\        // Solarized Dark syntax highlighting
        \\        const solarizedDarkHighlight = HighlightStyle.define([
        \\          { tag: tags.comment, color: "#586e75", fontStyle: "italic" },
        \\          { tag: tags.variableName, color: "#839496" },
        \\          { tag: tags.propertyName, color: "#93a1a1" },
        \\          { tag: [tags.function(tags.variableName), tags.function(tags.propertyName)], color: "#268bd2" },
        \\          { tag: [tags.definition(tags.variableName), tags.definition(tags.propertyName)], color: "#cb4b16" },
        \\          { tag: tags.keyword, color: "#859900" },
        \\          { tag: [tags.string, tags.special(tags.string)], color: "#2aa198" },
        \\          { tag: tags.number, color: "#d33682" },
        \\          { tag: tags.bool, color: "#d33682" },
        \\          { tag: tags.null, color: "#d33682" },
        \\          { tag: tags.typeName, color: "#b58900" },
        \\          { tag: tags.tagName, color: "#268bd2" },
        \\          { tag: tags.attributeName, color: "#93a1a1" },
        \\          { tag: tags.namespace, color: "#b58900" },
        \\          { tag: tags.meta, color: "#586e75" },
        \\          { tag: tags.invalid, color: "#dc322f" },
        \\        ]);
        \\
        \\        // Build basicSetup manually (replicate codemirror@6 basicSetup)
        \\        const extensions = [
        \\          highlightActiveLineGutter(),
        \\          highlightSpecialChars(),
        \\          history(),
        \\          foldGutter(),
        \\          drawSelection(),
        \\          EditorState.allowMultipleSelections.of(true),
        \\          indentOnInput(),
        \\          syntaxHighlighting(solarizedDarkHighlight),
        \\          solarizedDarkTheme,
        \\          bracketMatching(),
        \\          closeBrackets(),
        \\          rectangularSelection(),
        \\          crosshairCursor(),
        \\          highlightActiveLine(),
        \\          highlightSelectionMatches(),
        \\          keymap.of([...closeBracketsKeymap, ...defaultKeymap, ...searchKeymap, ...historyKeymap, ...foldKeymap, indentWithTab]),
        \\        ];
        \\
        \\        // Load language extension based on file type
        \\        if (langExt) {
        \\          try {
        \\            const langModule = await import('https://esm.sh/' + langExt);
        \\            // The module exports a function named after the language
        \\            const langKeys = Object.keys(langModule);
        \\            if (langKeys.length > 0) {
        \\              const langFn = langModule[langKeys[0]];
        \\              if (typeof langFn === 'function') {
        \\                extensions.push(langFn());
        \\              }
        \\          }
        \\        } catch (e) {
        \\            console.log('Language package not loaded:', e);
        \\          }
        \\        }
        \\
        \\        // Add save keybinding
        \\        extensions.push(keymap.of([{
        \\          key: 'Ctrl-S',
        \\          mac: 'Cmd-S',
        \\          run: () => { saveFile(); return true; }
        \\        }]));
        \\
        \\        // Track document changes
        \\        extensions.push(EditorView.updateListener.of((update) => {
        \\          if (update.docChanged) {
        \\            isDirty = true;
        \\            setStatus('dirty', 'Modified');
        \\          }
        \\        }));
        \\
        \\        // Create editor
        \\        editor = new EditorView({
        \\          state: EditorState.create({
        \\            doc: fileContent,
        \\            extensions: extensions,
        \\          }),
        \\          parent: document.getElementById('editorContainer'),
        \\        });
        \\
        \\        setStatus('', 'Ready');
        \\      } catch (e) {
        \\        document.getElementById('editorContainer').innerHTML =
        \\          '<div style="padding:2rem;color:var(--red);font-family:var(--mono);">Failed to load CodeMirror: ' + e.message + '</div>';
        \\      }
        \\    })();
        \\
        \\    // Save function
        \\    async function saveFile() {
        \\      if (!editor) return;
        \\      const saveBtn = document.getElementById('saveBtn');
        \\      saveBtn.disabled = true;
        \\      setStatus('saving', 'Saving...');
        \\
        \\      const content = editor.state.doc.toString();
        \\      const saveUrl = '/__edit__/save?file=' + encodeURIComponent(filePath);
        \\
        \\      try {
        \\        const response = await fetch(saveUrl, {
        \\          method: 'POST',
        \\          headers: { 'Content-Type': 'application/octet-stream' },
        \\          body: content,
        \\        });
        \\
        \\        if (response.ok) {
        \\          const result = await response.json();
        \\          if (result.success) {
        \\            isDirty = false;
        \\            setStatus('saved', 'Saved');
        \\            showToast('success', 'File saved successfully');
        \\          } else {
        \\            setStatus('error', 'Error: ' + (result.error || 'Unknown'));
        \\            showToast('error', result.error || 'Failed to save file');
        \\          }
        \\        } else {
        \\          const errText = await response.text();
        \\          setStatus('error', 'HTTP ' + response.status);
        \\          showToast('error', 'Failed to save: ' + response.status);
        \\        }
        \\      } catch (e) {
        \\        setStatus('error', 'Network error');
        \\        showToast('error', 'Network error: ' + e.message);
        \\      } finally {
        \\        saveBtn.disabled = false;
        \\      }
        \\    }
        \\  </script>
        \\</body>
        \\<
    );

    // Need to close the html tag
    try stream_writer.interface.writeAll("/html>\n");
    try stream_writer.interface.flush();
}

/// Get the CodeMirror language package import path based on file extension.
/// Returns an empty string if no language package is available.
fn getLangExtension(file_path: []const u8) []const u8 {
    const ext = std.fs.path.extension(file_path);

    // Convert to lowercase for comparison
    var lower_buf: [16]u8 = undefined;
    if (ext.len > lower_buf.len) return "";
    const lower = std.ascii.lowerString(&lower_buf, ext);

    if (std.mem.eql(u8, lower, ".js") or
        std.mem.eql(u8, lower, ".mjs") or
        std.mem.eql(u8, lower, ".jsx"))
    {
        return "@codemirror/lang-javascript@6?exports=javascript";
    }
    if (std.mem.eql(u8, lower, ".ts") or std.mem.eql(u8, lower, ".tsx")) {
        return "@codemirror/lang-javascript@6?exports=typescript";
    }
    if (std.mem.eql(u8, lower, ".json")) {
        return "@codemirror/lang-json@6?exports=json";
    }
    if (std.mem.eql(u8, lower, ".html") or std.mem.eql(u8, lower, ".htm")) {
        return "@codemirror/lang-html@6?exports=html";
    }
    if (std.mem.eql(u8, lower, ".css") or
        std.mem.eql(u8, lower, ".scss") or
        std.mem.eql(u8, lower, ".less"))
    {
        return "@codemirror/lang-css@6?exports=css";
    }
    if (std.mem.eql(u8, lower, ".py")) {
        return "@codemirror/lang-python@6?exports=python";
    }
    if (std.mem.eql(u8, lower, ".md") or
        std.mem.eql(u8, lower, ".markdown"))
    {
        return "@codemirror/lang-markdown@6?exports=markdown";
    }
    if (std.mem.eql(u8, lower, ".sql")) {
        return "@codemirror/lang-sql@6?exports=sql";
    }
    if (std.mem.eql(u8, lower, ".xml") or
        std.mem.eql(u8, lower, ".svg") or
        std.mem.eql(u8, lower, ".xsl") or
        std.mem.eql(u8, lower, ".xsd"))
    {
        return "@codemirror/lang-xml@6?exports=xml";
    }
    if (std.mem.eql(u8, lower, ".go")) {
        return "@codemirror/lang-go@6?exports=go";
    }
    if (std.mem.eql(u8, lower, ".rs")) {
        return "@codemirror/lang-rust@6?exports=rust";
    }
    if (std.mem.eql(u8, lower, ".java")) {
        return "@codemirror/lang-java@6?exports=java";
    }
    if (std.mem.eql(u8, lower, ".php")) {
        return "@codemirror/lang-php@6?exports=php";
    }
    if (std.mem.eql(u8, lower, ".yaml") or std.mem.eql(u8, lower, ".yml")) {
        return "@codemirror/lang-yaml@6?exports=yaml";
    }
    if (std.mem.eql(u8, lower, ".c") or
        std.mem.eql(u8, lower, ".h") or
        std.mem.eql(u8, lower, ".cpp") or
        std.mem.eql(u8, lower, ".cc") or
        std.mem.eql(u8, lower, ".cxx") or
        std.mem.eql(u8, lower, ".hpp"))
    {
        return "@codemirror/lang-cpp@6?exports=cpp";
    }

    // No language package — plain text editing
    return "";
}
